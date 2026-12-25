package main

import (
	"bytes"
	"cmp"
	"fmt"
	"maps"
	"os"
	"os/user"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

const (
	userHZ     = 100              // fixed by the kernel ABI on every Linux Go supports
	sectorSize = 512              // unit of /proc/diskstats
	fansEvery  = 10 * time.Second // reading fans through firmware can take 20 ms
)

type linuxCollector struct {
	host Host // everything except uptime

	at    time.Time
	cpu   []cpuTicks // total first, then each core
	disk  map[string][2]uint64
	net   map[string][2]uint64
	procs map[int]procTicks
	// procsAt differs from at when light samples come between detail ones.
	procsAt time.Time

	users   map[uint32]string
	nvml    *nvml
	nvmlBad bool // no NVIDIA driver here, stop trying
	fans    []Fan
	fansAt  time.Time
}

type cpuTicks struct{ busy, total uint64 }

type procTicks struct{ start, ticks uint64 }

func NewCollector() (Collector, error) {
	c := &linuxCollector{users: map[uint32]string{}}
	c.host = Host{OS: "linux", OSName: "Linux", Agent: version}
	c.host.Name, _ = os.Hostname()
	c.host.Kernel = readString("/proc/sys/kernel/osrelease")
	for line := range strings.Lines(readString("/etc/os-release")) {
		if v, ok := strings.CutPrefix(line, "PRETTY_NAME="); ok {
			c.host.OSName = strings.Trim(strings.TrimSpace(v), `"`)
		}
	}
	for line := range strings.Lines(readString("/proc/cpuinfo")) {
		if k, v, ok := strings.Cut(line, ":"); ok && strings.TrimSpace(k) == "model name" {
			c.host.CPUModel = strings.NewReplacer("(R)", "", "(TM)", "").Replace(strings.TrimSpace(v))
			break
		}
	}
	return c, nil
}

func (c *linuxCollector) Release() {
	c.at, c.cpu, c.disk, c.net = time.Time{}, nil, nil, nil
	c.procs, c.procsAt = nil, time.Time{}
	c.fans, c.fansAt = nil, time.Time{}
	if c.nvml != nil {
		c.nvml.close()
		c.nvml = nil
	}
}

func (c *linuxCollector) Collect(detail bool) (*Sample, error) {
	now := time.Now()
	secs := 0.0
	if !c.at.IsZero() {
		secs = now.Sub(c.at).Seconds()
	}
	c.at = now

	s := &Sample{V: 1, TS: now.UnixMilli(), Detail: detail, Host: c.host}
	if up, _, ok := strings.Cut(readString("/proc/uptime"), " "); ok {
		s.Host.Uptime = int64(atof(up))
	}
	if err := c.readCPU(s); err != nil {
		return nil, err
	}
	readMem(s)
	mounted := readDisks(s)
	c.readDiskIO(s, secs)
	c.readNet(s, secs)
	s.Batt = readBattery()
	if detail {
		s.CPU.FreqMHz = readFreq()
		c.readGPU(s)
		c.readSensors(s, mounted, now)
		c.readProcs(s, now)
	}
	return s, nil
}

func (c *linuxCollector) readCPU(s *Sample) error {
	b, err := os.ReadFile("/proc/stat")
	if err != nil {
		return err
	}
	var cur []cpuTicks
	for line := range strings.Lines(string(b)) {
		if !strings.HasPrefix(line, "cpu") {
			break
		}
		// user nice system idle iowait irq softirq steal; guest time is
		// already part of user.
		var t cpuTicks
		for i, f := range strings.Fields(line)[1:9] {
			v := atou(f)
			t.total += v
			if i != 3 && i != 4 {
				t.busy += v
			}
		}
		cur = append(cur, t)
	}
	pct := make([]float64, len(cur))
	if len(c.cpu) == len(cur) {
		for i := range cur {
			if dt := delta(cur[i].total, c.cpu[i].total); dt > 0 {
				pct[i] = round1(min(100, 100*delta(cur[i].busy, c.cpu[i].busy)/dt))
			}
		}
	}
	c.cpu = cur
	s.CPU.Total, s.CPU.Cores = pct[0], pct[1:]
	if f := strings.Fields(readString("/proc/loadavg")); len(f) >= 3 {
		s.CPU.Load = [3]float64{atof(f[0]), atof(f[1]), atof(f[2])}
	}
	return nil
}

func readFreq() float64 {
	files, _ := filepath.Glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")
	var sum, n float64
	for _, f := range files {
		if v := atof(readString(f)); v > 0 {
			sum, n = sum+v, n+1
		}
	}
	if n == 0 {
		return 0
	}
	return float64(int(sum / n / 1000))
}

func readMem(s *Sample) {
	m := map[string]uint64{}
	for line := range strings.Lines(readString("/proc/meminfo")) {
		if f := strings.Fields(line); len(f) >= 2 {
			m[strings.TrimSuffix(f[0], ":")] = atou(f[1]) * 1024
		}
	}
	s.Mem = Mem{
		Total:     m["MemTotal"],
		Available: m["MemAvailable"],
		Used:      m["MemTotal"] - m["MemAvailable"],
		Cached:    m["Cached"] + m["Buffers"] + m["SReclaimable"] - m["Shmem"],
		SwapTotal: m["SwapTotal"],
		SwapUsed:  m["SwapTotal"] - m["SwapFree"],
	}
}

// readDisks lists each mounted block device once, under its shortest mount
// point, so btrfs subvolumes and bind mounts do not repeat. It returns the
// device names, for readSensors.
func readDisks(s *Sample) (mounted []string) {
	s.Disks = []Disk{}
	byDev := map[string]Disk{}
	for line := range strings.Lines(readString("/proc/self/mounts")) {
		f := strings.Fields(line)
		if len(f) < 3 || !strings.HasPrefix(f[0], "/dev/") || strings.HasPrefix(f[0], "/dev/loop") {
			continue
		}
		mount := strings.NewReplacer(`\040`, " ", `\011`, "\t", `\012`, "\n", `\134`, `\`).Replace(f[1])
		if d, ok := byDev[f[0]]; !ok || len(mount) < len(d.Mount) {
			byDev[f[0]] = Disk{Mount: mount, Device: f[0], FS: f[2]}
		}
	}
	for dev, d := range byDev {
		mounted = append(mounted, filepath.Base(dev))
		var st unix.Statfs_t
		if unix.Statfs(d.Mount, &st) != nil || st.Blocks == 0 {
			continue
		}
		bs := uint64(st.Bsize)
		d.Total, d.Free, d.Used = st.Blocks*bs, st.Bavail*bs, (st.Blocks-st.Bfree)*bs
		s.Disks = append(s.Disks, d)
	}
	slices.SortFunc(s.Disks, func(a, b Disk) int { return cmp.Compare(a.Mount, b.Mount) })
	return mounted
}

func (c *linuxCollector) readDiskIO(s *Sample, secs float64) {
	s.DiskIO = []DiskIO{}
	cur := map[string][2]uint64{}
	for line := range strings.Lines(readString("/proc/diskstats")) {
		f := strings.Fields(line)
		if len(f) < 10 {
			continue
		}
		name := f[2]
		// Whole physical disks only: partitions have no entry in /sys/block,
		// and zram, loop, dm and md devices have no backing hardware.
		if _, err := os.Stat("/sys/block/" + name + "/device"); err != nil {
			continue
		}
		v := [2]uint64{atou(f[5]) * sectorSize, atou(f[9]) * sectorSize}
		cur[name] = v
		io := DiskIO{Device: name}
		if p, ok := c.disk[name]; ok && secs > 0 {
			io.Read, io.Write = rate(v[0], p[0], secs), rate(v[1], p[1], secs)
		}
		s.DiskIO = append(s.DiskIO, io)
	}
	c.disk = cur
}

func (c *linuxCollector) readNet(s *Sample, secs float64) {
	s.Net = []NetIf{}
	cur := map[string][2]uint64{}
	for line := range strings.Lines(readString("/proc/net/dev")) {
		name, rest, ok := strings.Cut(line, ":")
		name = strings.TrimSpace(name)
		f := strings.Fields(rest)
		if !ok || len(f) < 9 || name == "lo" || strings.HasPrefix(name, "veth") {
			continue
		}
		v := [2]uint64{atou(f[0]), atou(f[8])}
		cur[name] = v
		if v[0]+v[1] == 0 {
			continue
		}
		_, err := os.Stat("/sys/class/net/" + name + "/device")
		n := NetIf{Name: name, RXTotal: v[0], TXTotal: v[1], Virtual: err != nil}
		if p, ok := c.net[name]; ok && secs > 0 {
			n.RX, n.TX = rate(v[0], p[0], secs), rate(v[1], p[1], secs)
		}
		s.Net = append(s.Net, n)
	}
	c.net = cur
}

func readBattery() *Battery {
	dirs, _ := filepath.Glob("/sys/class/power_supply/*")
	for _, d := range dirs {
		// scope=Device marks mice and keyboards.
		if readString(d+"/type") != "Battery" || readString(d+"/scope") == "Device" {
			continue
		}
		b := &Battery{Percent: atof(readString(d + "/capacity")), State: "ac"}
		switch readString(d + "/status") {
		case "Charging":
			b.State = "charging"
		case "Discharging":
			b.State = "discharging"
		case "Full":
			b.State = "full"
		}
		return b
	}
	return nil
}

func (c *linuxCollector) readGPU(s *Sample) {
	if c.nvml == nil && !c.nvmlBad {
		n, err := openNVML()
		if err != nil {
			c.nvmlBad = true
			return
		}
		c.nvml = n
	}
	if c.nvml != nil {
		s.GPUs = c.nvml.read()
	}
}

func (c *linuxCollector) readSensors(s *Sample, mounted []string, now time.Time) {
	refreshFans := now.Sub(c.fansAt) > fansEvery
	if refreshFans {
		c.fans, c.fansAt = nil, now
	}
	dirs, _ := filepath.Glob("/sys/class/hwmon/hwmon*")
	slices.SortFunc(dirs, func(a, b string) int { return cmp.Or(cmp.Compare(len(a), len(b)), cmp.Compare(a, b)) })
	names := map[string]string{}
	for _, d := range dirs {
		names[d] = readString(d + "/name")
	}
	hasDDV := slices.Contains(slices.Collect(maps.Values(names)), "dell_ddv")
	ram := 0
	for _, d := range dirs {
		add := func(label, file string) {
			if v, err := strconv.ParseFloat(readString(d+"/"+file), 64); err == nil && v > 0 {
				s.Temps = append(s.Temps, Temp{label, round1(v / 1000)})
			}
		}
		switch name := names[d]; name {
		case "coretemp", "k10temp", "zenpower":
			add("CPU", "temp1_input")
		case "nvme":
			// Reading a sleeping drive's temperature wakes it up, so leave
			// drives with nothing mounted alone.
			ctrl, _ := os.Readlink(d + "/device")
			ctrl = filepath.Base(ctrl)
			if slices.ContainsFunc(mounted, func(m string) bool { return strings.HasPrefix(m, ctrl+"n") }) {
				add("SSD "+ctrl, "temp1_input")
			}
		case "spd5118", "jc42":
			ram++
			add(fmt.Sprintf("RAM %d", ram), "temp1_input")
		default:
			if strings.HasPrefix(name, "iwlwifi") {
				add("Wi-Fi", "temp1_input")
			}
		}
		if refreshFans && !(names[d] == "dell_smm" && hasDDV) { // the same fans twice
			c.readFans(d)
		}
	}
	s.Fans = c.fans
	slices.SortStableFunc(s.Temps, func(a, b Temp) int { return cmp.Compare(tempRank(a), tempRank(b)) })
}

// tempRank puts the CPU first.
func tempRank(t Temp) int {
	if t.Label == "CPU" {
		return 0
	}
	return 1
}

func (c *linuxCollector) readFans(dir string) {
	files, _ := filepath.Glob(dir + "/fan*_input")
	for _, f := range files {
		rpm, err := strconv.ParseFloat(readString(f), 64)
		if err != nil {
			continue
		}
		label := readString(strings.TrimSuffix(f, "_input") + "_label")
		if label == "" {
			label = "Fan"
		}
		label = strings.Replace(label, "Chassis Motherboard Fan", "Chassis fan", 1)
		c.fans = append(c.fans, Fan{label, rpm})
	}
	// Number fans that share a label.
	count, seen := map[string]int{}, map[string]int{}
	for _, f := range c.fans {
		count[f.Label]++
	}
	for i, f := range c.fans {
		if count[f.Label] > 1 {
			seen[f.Label]++
			c.fans[i].Label = fmt.Sprintf("%s %d", f.Label, seen[f.Label])
		}
	}
}

func (c *linuxCollector) readProcs(s *Sample, now time.Time) {
	secs := 0.0
	if !c.procsAt.IsZero() {
		secs = now.Sub(c.procsAt).Seconds()
	}
	dir, err := os.Open("/proc")
	if err != nil {
		return
	}
	names, _ := dir.Readdirnames(-1)
	dir.Close()

	page := uint64(os.Getpagesize())
	cur := make(map[int]procTicks, len(names))
	all := make([]Proc, 0, len(names))
	buf := make([]byte, 1024)
	for _, name := range names {
		pid, err := strconv.Atoi(name)
		if err != nil {
			continue
		}
		p, t, ok := parseStat(readInto("/proc/"+name+"/stat", buf), page)
		if !ok {
			continue // exited meanwhile
		}
		p.PID = pid
		if old, ok := c.procs[pid]; ok && old.start == t.start && secs > 0 {
			p.CPU = round1(100 * delta(t.ticks, old.ticks) / userHZ / secs)
		}
		cur[pid] = t
		all = append(all, p)
	}
	c.procs, c.procsAt = cur, now
	top := pickTop(all)
	for i := range top {
		top[i].User = c.owner(top[i].PID)
	}
	s.Procs = &ProcList{Total: len(all), Top: top}
}

// parseStat reads the fields we need from /proc/PID/stat. The name is in
// parentheses and may itself contain spaces and parentheses.
func parseStat(b []byte, page uint64) (p Proc, t procTicks, ok bool) {
	open, shut := bytes.IndexByte(b, '('), bytes.LastIndexByte(b, ')')
	if open < 0 || shut < open {
		return p, t, false
	}
	f := bytes.Fields(b[shut+1:]) // f[0] is field 3, the state
	if len(f) < 22 {
		return p, t, false
	}
	p.Name = string(b[open+1 : shut])
	p.Mem = atou(string(f[21])) * page
	t.ticks = atou(string(f[11])) + atou(string(f[12]))
	t.start = atou(string(f[19]))
	return p, t, true
}

func (c *linuxCollector) owner(pid int) string {
	st, err := os.Stat("/proc/" + strconv.Itoa(pid))
	if err != nil {
		return ""
	}
	uid := st.Sys().(*syscall.Stat_t).Uid
	name, ok := c.users[uid]
	if !ok {
		name = strconv.Itoa(int(uid))
		if u, err := user.LookupId(name); err == nil {
			name = u.Username
		}
		c.users[uid] = name
	}
	return name
}

func readInto(path string, buf []byte) []byte {
	fd, err := unix.Open(path, unix.O_RDONLY|unix.O_CLOEXEC, 0)
	if err != nil {
		return nil
	}
	defer unix.Close(fd)
	n, err := unix.Read(fd, buf)
	if err != nil {
		return nil
	}
	return buf[:n]
}

func readString(path string) string {
	b, _ := os.ReadFile(path)
	return strings.TrimSpace(string(b))
}

func atou(s string) uint64  { v, _ := strconv.ParseUint(s, 10, 64); return v }
func atof(s string) float64 { v, _ := strconv.ParseFloat(s, 64); return v }
