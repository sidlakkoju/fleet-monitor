import http from 'node:http'
import crypto from 'node:crypto'

const TOKEN = process.env.MOCK_TOKEN ?? 'mock-token-not-secret-0123456789abcdef'
const BASE = Number(process.env.MOCK_PORT ?? 19977)
const CONTROL = Number(process.env.MOCK_CONTROL_PORT ?? 19970)
const GiB = 2 ** 30
const MiB = 2 ** 20
const started = Date.now()

const log = (name, text) => console.log(`${new Date().toISOString().slice(11, 23)} ${name.padEnd(8)} ${text}`)
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v))
const wave = (t, period, phase = 0) => (Math.sin((t / period) * 2 * Math.PI + phase) + 1) / 2
const jitter = amount => (Math.random() - 0.5) * 2 * amount
const round = (v, d = 1) => Number(v.toFixed(d))
const seconds = () => (Date.now() - started) / 1000

function cores(count, t, base) {
  return Array.from({ length: count }, (_, i) =>
    round(clamp(base * 100 * (0.35 + 1.3 * wave(t, 9 + (i % 5) * 4, i * 1.7)) + jitter(9), 0, 100)))
}

const mean = list => list.reduce((a, b) => a + b, 0) / list.length

const procNames = {
  linux: ['blender', 'firefox', 'node', 'plasmashell', 'kwin_wayland', 'mpd', 'pipewire', 'postgres', 'rustc', 'cargo',
    'sshd', 'tailscaled', 'systemd', 'Xwayland', 'fleet-agent', 'docker', 'containerd', 'python3', 'code', 'electron',
    'baloo_file', 'NetworkManager', 'dbus-broker', 'bluetoothd', 'cupsd', 'steam', 'steamwebhelper', 'gamescope', 'zsh',
    'nvidia-persistenced', 'kworker/12:1-events', 'journald', 'udevd', 'polkitd', 'wireplumber', 'krunner', 'konsole',
    'fish', 'btop', 'mpv'],
  mac: ['WindowServer', 'Xcode', 'Simulator', 'Preview', 'node', 'Google Chrome Helper (Renderer)', 'kernel_task', 'mds_stores',
    'Finder', 'Safari', 'com.apple.WebKit.WebContent', 'SourceKitService', 'swift-frontend', 'tailscaled', 'launchd',
    'coreaudiod', 'bluetoothd', 'Terminal', 'zsh', 'Dock', 'fleet-agent', 'Spotlight', 'photoanalysisd', 'cloudd',
    'Messages', 'Mail', 'Music', 'trustd', 'logd', 'fseventsd', 'corespotlightd', 'sharingd', 'rapportd', 'cfprefsd',
    'distnoted', 'SystemUIServer'],
}

const procs = (kind, t, total) => ({
  total: total + Math.round(jitter(4)),
  top: procNames[kind].map((name, i) => ({
    pid: 400 + i * 1373 % 98000,
    name,
    user: i % 6 === 0 ? 'root' : 'alex',
    cpu: round(clamp((i === 0 ? 143 : 64 / (i + 1)) * (0.6 + 0.8 * wave(t, 11 + i, i)) + jitter(1), 0, 2400)),
    mem: Math.round((i % 7 === 1 ? 2.6 : 5 / (i + 6)) * GiB * (0.97 + 0.06 * wave(t, 40, i))),
  })),
})

function linux(detail) {
  const t = seconds()
  const list = cores(24, t, 0.12 + 0.55 * wave(t, 70) ** 2)
  const sample = {
    v: 1, ts: Date.now(), detail,
    host: { name: 'desktop', os: 'linux', osName: 'Arch Linux', kernel: '7.3.8-arch1-1', cpuModel: 'Intel Core Ultra 9 285', uptime: 1123200 + Math.floor(t), agent: 'mock' },
    cpu: { total: round(mean(list)), cores: list, freqMHz: Math.round(2400 + 2600 * wave(t, 30)), load: [round(4 + 6 * wave(t, 70), 2), 5.31, 3.98] },
    mem: { total: 64 * GiB, used: Math.round((21 + 7 * wave(t, 90)) * GiB), available: Math.round((40 - 7 * wave(t, 90)) * GiB), cached: 14 * GiB, swapTotal: 16 * GiB, swapUsed: Math.round(0.4 * GiB) },
    disks: [
      { mount: '/', device: '/dev/nvme0n1p2', fs: 'btrfs', total: 931 * GiB, used: 402 * GiB, free: 529 * GiB },
      { mount: '/boot', device: '/dev/nvme0n1p1', fs: 'vfat', total: 2 * GiB, used: Math.round(0.31 * GiB), free: Math.round(1.69 * GiB) },
      { mount: '/mnt/media', device: '/dev/nvme1n1p3', fs: 'ext4', total: 1862 * GiB, used: 1794 * GiB, free: 68 * GiB },
    ],
    diskIO: [
      { device: 'nvme0n1', read: Math.round(180 * MiB * wave(t, 21) ** 4), write: Math.round(95 * MiB * wave(t, 14, 1) ** 4) },
      { device: 'nvme1n1', read: 0, write: Math.round(3 * MiB * wave(t, 33) ** 6) },
    ],
    net: [
      { name: 'eth0', rx: Math.round(42 * MiB * wave(t, 26) ** 3 + 9000), tx: Math.round(6 * MiB * wave(t, 17, 2) ** 3 + 4000), rxTotal: 812 * GiB, txTotal: 96 * GiB, virtual: false },
      { name: 'wlan0', rx: 0, tx: 0, rxTotal: 0, txTotal: 0, virtual: false },
      { name: 'tailscale0', rx: Math.round(400 * 1024 * wave(t, 12)), tx: Math.round(900 * 1024 * wave(t, 9)), rxTotal: 9 * GiB, txTotal: 21 * GiB, virtual: true },
      { name: 'docker0', rx: 0, tx: 0, rxTotal: 120 * MiB, txTotal: 88 * MiB, virtual: true },
    ],
    energy: energy('linux'),
    somethingNew: { ignored: true },
  }
  if (detail) {
    sample.gpus = [{ name: 'NVIDIA GeForce RTX 5080', util: round(clamp(100 * wave(t, 45) ** 2 + jitter(6), 0, 100)), memUsed: Math.round((3 + 6 * wave(t, 80)) * GiB), memTotal: 16 * GiB, unified: false, tempC: Math.round(38 + 30 * wave(t, 90)), watts: round(40 + 250 * wave(t, 45) ** 2), wattsLimit: 360, fanPc: Math.round(45 * wave(t, 90)), clockMHz: Math.round(600 + 2000 * wave(t, 45)) }]
    sample.temps = [{ label: 'CPU package', c: round(46 + 38 * wave(t, 70)) }, { label: 'NVMe drive 1', c: 47.9 }, { label: 'NVMe drive 2', c: 41.2 }, { label: 'Wi-Fi', c: 39 }, { label: 'DIMM 1', c: 44.5 }, { label: 'DIMM 2', c: 45.3 }]
    sample.fans = [{ label: 'CPU fan', rpm: Math.round(900 + 900 * wave(t, 70)) }, { label: 'Chassis fan', rpm: 742 }, { label: 'Pump', rpm: 2810 }]
    sample.procs = procs('linux', t, 612)
  }
  return sample
}

function mac(detail) {
  const t = seconds()
  const list = cores(10, t, 0.1 + 0.4 * wave(t, 50) ** 2)
  const sample = {
    v: 1, ts: Date.now(), detail,
    host: { name: 'laptop', os: 'darwin', osName: 'macOS 27.2', kernel: '27.2.0', cpuModel: 'Apple M1 Pro', uptime: 187000 + Math.floor(t), agent: 'mock' },
    cpu: { total: round(mean(list)), cores: list, load: [round(3 + 2 * wave(t, 60), 2), 3.41, 2.87] },
    mem: { total: 16 * GiB, used: Math.round((9.6 + 0.8 * wave(t, 35)) * GiB), available: Math.round((6.2 - 0.8 * wave(t, 35)) * GiB), cached: Math.round(3.4 * GiB), swapTotal: 4 * GiB, swapUsed: Math.round((0.6 + 0.2 * wave(t, 100)) * GiB) },
    disks: [{ mount: '/', device: '/dev/disk3s1', fs: 'apfs', total: Math.round(460.4 * GiB), used: Math.round(287.2 * GiB), free: Math.round(173.2 * GiB) }],
    diskIO: [{ device: 'disk0', read: Math.round(60 * MiB * wave(t, 19) ** 5), write: Math.round(110 * MiB * wave(t, 23, 2) ** 5) }],
    net: [
      { name: 'en0', rx: Math.round(4 * MiB * wave(t, 22) ** 3 + 2000), tx: Math.round(900 * 1024 * wave(t, 15) ** 3 + 1200), rxTotal: 44 * GiB, txTotal: 12 * GiB, virtual: false },
      { name: 'utun4', rx: 82000, tx: 41000, rxTotal: 2 * GiB, txTotal: GiB, virtual: true },
    ],
    energy: energy('mac'),
    battery: { percent: Math.max(5, 64 - Math.floor(t / 300)), state: 'discharging', minutes: 212, watts: round(10 + 5 * wave(t, 30)), cycles: 312, healthPc: 86 },
  }
  if (detail) {
    sample.gpus = [{ name: 'Apple M1 Pro', util: round(100 * wave(t, 33) ** 3), memUsed: Math.round((0.9 + 0.7 * wave(t, 60)) * GiB), unified: true, watts: round(1 + 11 * wave(t, 33) ** 3) }]
    sample.temps = [{ label: 'CPU', c: round(52 + 30 * wave(t, 50)) }, { label: 'GPU', c: round(48 + 20 * wave(t, 33)) }, { label: 'Battery', c: 33.4 }]
    sample.fans = [{ label: 'Left', rpm: Math.round(1300 + 2000 * wave(t, 50)) }, { label: 'Right', rpm: Math.round(1400 + 2000 * wave(t, 50)) }]
    sample.procs = procs('mac', t, 803)
  }
  return sample
}

// A made-up year. The same time always gives the same value, so ranges agree.
const noise = n => { const x = Math.sin(n * 12.9898) * 43758.5453; return x - Math.floor(x) }

function hour(kind, h) {
  const date = new Date(h * 3600e3)
  const clock = date.getHours()
  const weekend = date.getDay() % 6 === 0
  const busy = clamp(Math.exp(-(((clock - 15) / 5) ** 2)) * (weekend ? 0.45 : 1) * (0.5 + noise(h + (kind === 'mac' ? 9e5 : 0))), 0, 1)
  if (kind === 'mac') {
    const asleep = clock < 8 || (weekend && noise(Math.floor(h / 24)) > 0.5)
    const system = 7 + 48 * busy
    return { secs: asleep ? 0 : 3600, cpu: 5 + 45 * busy, gpu: 2 + 30 * busy, mem: 58 + 20 * busy, wh: { system, rest: system / 9 }, battery: clock > 18 }
  }
  const gaming = clock >= 19 && noise(Math.floor(h / 24) + 77) > 0.55
  const cpu = 38 + 110 * busy
  const gpu = gaming ? 210 + 60 * noise(h) : 22 + 30 * busy * noise(h + 5)
  return { secs: 3600, cpu: 4 + 55 * busy + (gaming ? 15 : 0), gpu: gaming ? 88 : 6 * busy, mem: 30 + 35 * busy, wh: { cpu, gpu, rest: (cpu + gpu + 30) / 0.9 - cpu - gpu } }
}

function bucket(kind, t, end) {
  const now = Date.now() / 1000
  const sum = { secs: 0, cpu: 0, cpuMax: 0, mem: 0, gpu: 0, wh: {}, peak: 0, battery: 0, batteryWh: 0 }
  for (let at = t; at < Math.min(end, now); at += 600) {
    const h = hour(kind, Math.floor(at / 3600))
    if (!h.secs) continue
    const wiggle = 0.8 + 0.4 * noise(at / 600)
    let watts = 0
    for (const [k, v] of Object.entries(h.wh)) {
      sum.wh[k] = (sum.wh[k] ?? 0) + v * wiggle / 6
      watts += v * wiggle
    }
    sum.secs += 600
    for (const k of ['cpu', 'mem', 'gpu']) sum[k] += clamp(h[k] * wiggle, 0, 100) * 600
    sum.cpuMax = Math.max(sum.cpuMax, clamp(h.cpu * wiggle * 1.4, 0, 100))
    sum.peak = Math.max(sum.peak, watts * 1.3)
    if (h.battery) {
      sum.battery += 600
      sum.batteryWh += watts / 6
    }
  }
  if (!sum.secs) return null
  const wh = Object.values(sum.wh).reduce((a, b) => a + b, 0)
  return {
    t, end, secs: sum.secs, cpu: round(sum.cpu / sum.secs), cpuMax: round(sum.cpuMax), mem: round(sum.mem / sum.secs), gpu: round(sum.gpu / sum.secs),
    power: { secs: sum.secs, watts: round(wh / sum.secs * 3600), peak: round(sum.peak), wh: Object.fromEntries(Object.entries(sum.wh).map(([k, v]) => [k, round(v, 3)])) },
    ...(kind === 'mac' ? { battery: { secs: sum.battery, wh: round(sum.batteryWh, 3), chargeSecs: 1800 } } : {}),
  }
}

const historyParts = {
  linux: [{ id: 'cpu', name: 'CPU', source: 'Package energy counter (RAPL)', measured: true }, { id: 'gpu', name: 'GPU', source: 'Board energy counter (NVML)', measured: true },
    { id: 'rest', name: 'Rest of system', source: '30 W for board, memory, drives and fans, plus 10% power supply loss', measured: false }],
  mac: [{ id: 'system', name: 'Whole Mac', source: 'Total system power sensor (SMC)', measured: true },
    { id: 'rest', name: 'Charger loss', source: '10% lost in the power adapter, also for energy stored in the battery first', measured: false }],
}

function historyEdges(range) {
  const now = new Date()
  const day = (offset, clock = 0) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + offset, clock).getTime() / 1000
  const month = offset => new Date(now.getFullYear(), now.getMonth() + offset, 1).getTime() / 1000
  const steps = (from, to, step) => Array.from({ length: Math.round((to - from) / step) + 1 }, (_, i) => from + i * step)
  const days = (count, perDay) => [...Array.from({ length: count * perDay }, (_, i) => day(1 - count + Math.floor(i / perDay), (i % perDay) * 24 / perDay)), day(1)]
  const end = (Math.floor(Date.now() / 3600e3) + 1) * 3600
  let series, bars
  if (range === 'day') [series, bars] = [steps(end - 86400, end, 600), steps(end - 86400, end, 3600)]
  else if (range === 'week') [series, bars] = [steps(day(-6), day(1), 3600), days(7, 1)]
  else if (range === 'month') [series, bars] = [days(30, 1), days(30, 1)]
  else if (range === 'year') {
    bars = Array.from({ length: 13 }, (_, i) => month(i - 11))
    series = days(Math.round((day(0) - bars[0]) / 86400) + 1, 1)
  } else return {}
  return { series, bars, since: month(-11) }
}

function history(kind, range) {
  const { series, bars, since } = historyEdges(range)
  if (!bars) return null
  const build = edges => edges.slice(1).map((e, i) => bucket(kind, edges[i], e)).filter(Boolean)
  return {
    v: 1, range, start: bars[0], end: bars.at(-1), since, parts: historyParts[kind],
    now: kind === 'mac' ? { watts: 21.4, power: 'battery' } : { watts: 187.2 },
    total: bucket(kind, bars[0], bars.at(-1)), series: build(series), bars: build(bars),
  }
}

// Made-up AI plans. The Claude account is signed in on both machines.
function ai(kind, range) {
  const now = Date.now() / 1000
  const midnight = offset => { const d = new Date(); return new Date(d.getFullYear(), d.getMonth(), d.getDate() + offset).getTime() / 1000 }
  const step = { day: 600, week: 3600, month: 6 * 3600 }[range]
  if (range && !step) return null
  const end = range === 'day' ? (Math.floor(now / 3600) + 1) * 3600 : midnight(1)
  const start = range === 'day' ? end - 86400 : midnight(range === 'week' ? -6 : -29)
  // Use grows while people work and falls to zero at each reset.
  const used = (t, reset, secs, pace) => {
    const begin = reset - Math.ceil((reset - t) / secs) * secs
    let sum = 0
    for (let at = begin; at < t; at += 3600) sum += hour('linux', Math.floor(at / 3600)).cpu * Math.min(t - at, 3600) / 3600
    return round(clamp(sum * pace, 0, 100))
  }
  const limit = (id, name, secs, left, pace, extra = {}) => {
    const reset = Math.round(now + left)
    const points = []
    // A laptop is asleep at night.
    if (range) for (let t = start; t < now; t += step) if (kind !== 'mac' || hour('mac', Math.floor(t / 3600)).secs) points.push([t, used(Math.min(t + step, now), reset, secs, pace)])
    return { id, name, ...extra, used: used(now, reset, secs, pace), resetsAt: reset, secs, ...(range ? { points } : {}) }
  }
  const claude = {
    id: 'claude-mock', provider: 'claude', name: 'Claude', plan: 'Max 5x', readAt: Math.round(now - (kind === 'mac' ? 260 : 80)),
    windows: [limit('five_hour', '5-hour', 18000, 6900, 0.45), limit('seven_day', 'Weekly', 604800, 212000, 0.03), limit('seven_day_opus', 'Weekly Opus', 604800, 212000, 0.012, { partial: true })],
    spend: { used: 3.5, limit: 20, currency: 'USD' },
  }
  const others = [
    { id: 'codex-mock', provider: 'codex', name: 'Codex', plan: 'Plus', readAt: Math.round(now - 80), credits: 25.5,
      windows: [limit('five_hour', '5-hour', 18000, 11100, 0.2), limit('seven_day', 'Weekly', 604800, 395000, 0.045)] },
    { id: 'grok-mock', provider: 'grok', name: 'Grok Build', readAt: Math.round(now - 80), windows: [limit('plan', 'Monthly', 2592000, 1100000, 0.004)] },
  ]
  return { v: 1, enabled: true, accounts: kind === 'mac' ? [claude] : [claude, ...others], ...(range ? { start, end, step } : {}) }
}

function tokens(kind, range) {
  const step = { day: 3600, week: 86400, month: 86400 }[range]
  if (!step) return null
  const { bars: edges } = historyEdges(range)
  const now = Date.now() / 1000
  const plans = kind === 'mac'
    ? [['claude', 'Claude', 9e6, [['claude-opus-5-6', 0.8], ['claude-sonnet-5-6', 0.2]]]]
    : [['claude', 'Claude', 14e6, [['claude-opus-5-6', 0.7], ['claude-sonnet-5-6', 0.25], ['claude-haiku-5-5', 0.05]]],
      ['codex', 'Codex', 11e6, [['gpt-6.3-astra', 0.9], ['gpt-6.2-sol', 0.1]]],
      ['grok', 'Grok Build', 2e6, [['grok-build', 1]]]]
  const providers = plans.map(([id, name, pace, models]) => {
    const total = { input: 0, cacheRead: 0, cacheWrite: 0, output: 0 }
    const bars = []
    edges.slice(1).forEach((end, i) => {
      let sum = 0
      for (let at = edges[i]; at < Math.min(end, now); at += 3600) sum += Math.round(hour('linux', Math.floor(at / 3600) + (kind === 'mac' ? 2 : 0)).cpu / 60 * pace * (0.3 + noise(at / 3600 + pace)))
      if (!sum) return
      const bar = { t: edges[i], end, input: Math.round(sum * 0.03), cacheRead: Math.round(sum * 0.93), cacheWrite: Math.round(sum * 0.03), output: Math.round(sum * 0.01) }
      for (const k of Object.keys(total)) total[k] += bar[k]
      bars.push(bar)
    })
    const all = Object.values(total).reduce((a, b) => a + b, 0)
    return { id, name, total, models: models.map(([name, share]) => ({ name, tokens: Math.round(all * share) })), bars }
  })
  return { v: 1, enabled: true, scanning: false, start: edges[0], end: edges.at(-1), providers }
}

function energy(kind) {
  const midnight = new Date().setHours(0, 0, 0, 0) / 1000
  const today = bucket(kind, midnight, midnight + 86400)?.power.wh ?? {}
  return { watts: round((kind === 'mac' ? 21 : 160) + (kind === 'mac' ? 9 : 90) * wave(seconds(), 40)), todayWh: round(Object.values(today).reduce((a, b) => a + b, 0)) }
}

function frame(opcode, payload = Buffer.alloc(0)) {
  const n = payload.length
  const head = n < 126 ? Buffer.from([0x80 | opcode, n]) : n < 65536 ? Buffer.from([0x80 | opcode, 126, n >> 8, n & 255]) : Buffer.alloc(10)
  if (n >= 65536) {
    head[0] = 0x80 | opcode
    head[1] = 127
    head.writeBigUInt64BE(BigInt(n), 2)
  }
  return Buffer.concat([head, payload])
}

function readFrames(buffer, onFrame) {
  while (buffer.length >= 2) {
    const masked = (buffer[1] & 0x80) !== 0
    let length = buffer[1] & 0x7f
    let at = 2
    if (length === 126) {
      if (buffer.length < 4) break
      length = buffer.readUInt16BE(2)
      at = 4
    } else if (length === 127) {
      if (buffer.length < 10) break
      length = Number(buffer.readBigUInt64BE(2))
      at = 10
    }
    const end = at + (masked ? 4 : 0) + length
    if (buffer.length < end) break
    const mask = masked ? buffer.subarray(at, at + 4) : null
    const body = Buffer.from(buffer.subarray(end - length, end))
    if (mask) for (let i = 0; i < body.length; i++) body[i] ^= mask[i % 4]
    onFrame(buffer[0] & 0x0f, body)
    buffer = buffer.subarray(end)
  }
  return buffer
}

const pairFailures = {
  expired: [410, { error: 'expired' }],
  used: [410, { error: 'used' }],
  slow: [429, { error: 'slow_down' }, { 'retry-after': '20' }],
  old: [401, 'unauthorized\n'],
  broken: [500, { error: 'failed' }],
  redirect: [307, '', { location: 'http://127.0.0.1:1/' }],
  huge: [200, 'x'.repeat(5_000_000)],
}

class Machine {
  constructor(name, port, build) {
    Object.assign(this, { name, port, build, mode: 'up', streams: new Set(), snapshots: 0, streamSamples: 0, pairs: 0, spent: new Set(), sockets: new Set() })
    this.server = http.createServer((req, res) => this.request(req, res))
    this.server.on('upgrade', (req, socket) => this.upgrade(req, socket))
    this.server.on('connection', socket => {
      this.sockets.add(socket)
      socket.on('close', () => this.sockets.delete(socket))
    })
    this.listen()
  }

  listen() {
    this.server.listen(this.port, '127.0.0.1', () => log(this.name, `listening on 127.0.0.1:${this.port}`))
  }

  setMode(mode) {
    if (mode === this.mode) return
    const wasDown = this.mode === 'down'
    this.mode = mode
    log(this.name, `mode ${mode}`)
    if (mode === 'down') {
      this.server.close()
      for (const socket of this.sockets) socket.destroy()
    } else if (wasDown) this.listen()
  }

  allowed(req) {
    return req.headers.authorization === `Bearer ${TOKEN}`
  }

  request(req, res) {
    const url = new URL(req.url, 'http://mock')
    const reply = (code, body, headers = {}) => {
      res.writeHead(code, { 'content-type': typeof body === 'string' ? 'text/plain' : 'application/json', 'cache-control': 'no-store', ...headers })
      res.end(typeof body === 'string' ? body : JSON.stringify(body))
    }
    if (url.pathname === '/v1/pair' && req.method === 'POST') return this.pair(req, reply)
    if (!this.allowed(req)) {
      log(this.name, `401 ${url.pathname}`)
      return reply(401, 'unauthorized\n')
    }
    if (url.pathname === '/v1/status') return reply(200, { sampling: this.streams.size > 0, clients: this.streams.size, detail: [...this.streams].some(s => s.detail), samples: this.streamSamples + this.snapshots, agent: 'mock' })
    if (url.pathname === '/v1/history') {
      log(this.name, `history ${url.searchParams} (${this.mode})`)
      const body = history(this.name, url.searchParams.get('range'))
      return this.mode === 'up' && body ? reply(200, body) : reply(body ? 500 : 400, 'failed\n')
    }
    if (url.pathname === '/v1/ai') {
      log(this.name, `ai ${url.searchParams} (${this.mode})`)
      const body = ai(this.name, url.searchParams.get('range'))
      return this.mode === 'up' && body ? reply(200, body) : reply(body ? 500 : 400, 'failed\n')
    }
    if (url.pathname === '/v1/tokens') {
      log(this.name, `tokens ${url.searchParams} (${this.mode})`)
      const body = tokens(this.name, url.searchParams.get('range'))
      return this.mode === 'up' && body ? reply(200, body) : reply(body ? 500 : 400, 'failed\n')
    }
    if (url.pathname !== '/v1/snapshot') return reply(404, 'not found\n')
    this.snapshots++
    log(this.name, `snapshot #${this.snapshots} (${this.mode})`)
    if (this.mode === 'error') return reply(500, 'collect failed\n')
    if (this.mode === 'garbage') return reply(200, 'hello')
    if (this.mode === 'hang') return
    setTimeout(() => reply(200, this.build(false)), 60)
  }

  pair(req, reply) {
    let text = ''
    req.on('data', chunk => { text += chunk })
    req.on('end', () => {
      let code = ''
      try { code = JSON.parse(text).code } catch {}
      this.pairs++
      const answer = result => log(this.name, `pair #${this.pairs} ${result}${req.headers.authorization ? ' WITH AUTHORIZATION HEADER' : ''}`)
      if (req.headers['content-type'] !== 'application/json') return answer('415'), reply(415, { error: 'bad_request' })
      if (code === 'drop') return answer('dropped'), req.socket.destroy()
      if (code === 'hang') return answer('left hanging')
      if (pairFailures[code]) return answer(pairFailures[code][0]), reply(...pairFailures[code])
      if (!code.startsWith('mock')) return answer('403'), reply(403, { error: 'wrong' })
      if (this.spent.has(code)) return answer('410'), reply(410, { error: 'used' })
      this.spent.add(code)
      answer('200')
      setTimeout(() => reply(200, { v: 1, name: this.build(false).host.name, token: TOKEN }), 400)
    })
  }

  upgrade(req, socket) {
    const url = new URL(req.url, 'http://mock')
    if (!this.allowed(req) || url.pathname !== '/v1/stream' || this.mode === 'error') {
      const line = this.allowed(req) ? '500 Internal Server Error' : '401 Unauthorized'
      log(this.name, `stream refused: ${line}`)
      return socket.end(`HTTP/1.1 ${line}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n`)
    }
    const detail = url.searchParams.get('detail') === '1'
    const interval = clamp(Number(url.searchParams.get('interval')) || 2000, 1000, 10000)
    const accept = crypto.createHash('sha1').update(req.headers['sec-websocket-key'] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64')
    socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`)
    const stream = { detail, opened: Date.now(), sent: 0, how: 'socket dropped' }
    this.streams.add(stream)
    log(this.name, `stream OPEN detail=${detail} interval=${interval} (open: ${this.streams.size})`)
    const push = () => {
      if (this.mode === 'hang') return
      stream.sent++
      this.streamSamples++
      socket.write(frame(1, Buffer.from(JSON.stringify(this.build(detail)))))
    }
    push()
    const timer = setInterval(push, interval)
    let lastPong = Date.now()
    const ping = setInterval(() => {
      if (Date.now() - lastPong > 9500) {
        stream.how = 'no pong'
        return socket.destroy()
      }
      socket.write(frame(9))
    }, 5000)
    let pending = Buffer.alloc(0)
    socket.on('data', chunk => {
      pending = readFrames(Buffer.concat([pending, chunk]), (opcode, body) => {
        if (opcode === 10) lastPong = Date.now()
        if (opcode === 8) {
          stream.how = `close frame ${body.length >= 2 ? body.readUInt16BE(0) : 'without code'}`
          socket.end(frame(8, body.subarray(0, 2)))
        }
      })
    })
    socket.on('error', () => {})
    socket.on('close', () => {
      clearInterval(timer)
      clearInterval(ping)
      if (!this.streams.delete(stream)) return
      log(this.name, `stream CLOSED by ${stream.how} after ${((Date.now() - stream.opened) / 1000).toFixed(1)}s, ${stream.sent} samples (open: ${this.streams.size})`)
    })
  }
}

const machines = { linux: new Machine('linux', BASE, linux), mac: new Machine('mac', BASE + 1, mac) }

http.createServer((req, res) => {
  const url = new URL(req.url, 'http://mock')
  const machine = machines[url.searchParams.get('machine')]
  const mode = url.searchParams.get('mode')
  if (machine && ['up', 'down', 'error', 'garbage', 'hang'].includes(mode)) machine.setMode(mode)
  res.end(JSON.stringify(Object.fromEntries(Object.entries(machines).map(([k, m]) => [k, { mode: m.mode, streams: m.streams.size, snapshots: m.snapshots }]))) + '\n')
}).listen(CONTROL, '127.0.0.1', () => log('control', `http://127.0.0.1:${CONTROL}/?machine=linux|mac&mode=up|down|error|garbage|hang`))
