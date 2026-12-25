# Fleety

btop for a Tailscale fleet, on an iPhone. The App Store Connect name is "Fleety: Device Monitor"; the repo, bundle ID and agent keep their original Fleet Monitor names. A small read-only agent runs on each machine, and the iOS app talks to it directly over the tailnet.

- `agent/`: Go service for Linux and macOS
- `ios/`: SwiftUI app ([how it works](ios/README.md))
- `deploy/`: install, uninstall and TestFlight scripts
- [`docs/PROTOCOL.md`](docs/PROTOCOL.md): the wire format

## Live metrics on demand

Live sampling runs only while the app is on screen and connected. It stops when the last client leaves. A phone that vanishes without closing its connection is dropped within 9 seconds. GPU, temperatures, fans and processes are read only while a machine's detail screen is open. The app disconnects when it goes to the background or the phone locks, and has no background refresh.

## Energy and usage history

One thing always runs: every 15 seconds the agent logs power, CPU, GPU and memory use, so the app can show the past day, week, month and year. The log is in `~/.local/share/fleet-monitor`, at most about 2 MB: minutes for 9 days and hours for 800 days, 64 bytes each. New minutes go to disk every 5 minutes; a crash or power cut loses at most those.

| | Measured | Estimated |
|---|---|---|
| Linux | CPU package (RAPL counter), NVIDIA GPU (NVML counter) | The rest: 30 W for board, memory, drives and fans, plus 10% power supply loss on everything |
| Mac | Whole system (SMC sensor `PSTR`), on battery or not | 10% charger loss |

The estimates are the constants at the top of `agent/meter_linux.go` and `agent/meter_darwin.go`. Set them from a plug-in power meter for better totals. Time asleep or switched off is a gap, not zero watts measured. A Mac's energy should count when it is used, not when the battery is charged. Whether `PSTR` leaves out the charging power has not been checked yet; if it does not, energy that went through the battery counts twice.

On Linux only root can read the CPU counter, so allow the agent's user once:

```bash
sudo deploy/install-linux-power.sh $USER
```

It installs a udev rule that lets that user's group read the counter, also after a reboot. Other users still cannot, because fast readings can leak what other programs do. Without it the agent logs usage but no power. The price per kWh is a setting in the app.

## Add a machine

The machine needs Tailscale, Git and Go. On a Mac it also needs the Command Line Tools.

```bash
git clone git@github.com:sidlakkoju/fleet-monitor.git && cd fleet-monitor
deploy/install-linux.sh      # systemd user service
deploy/install-macos.sh      # or: launchd agent
~/.local/bin/fleet-agent -pair-code
```

There are three ways to add the machine to the app:

- **Paste a setup code**, when you are not at the machine. `~/.local/bin/fleet-agent -pair-code` prints one `fleety://` link. Tap it, or copy it and use "Paste setup code" in the app.
- **Scan a QR code.** `~/.local/bin/fleet-agent -pair` prints a new setup code as a QR code.
- **By hand**, with the address and the token from `~/.config/fleet-monitor/token`.

A setup code works once, within 10 minutes, and does not contain the token, so it can go through a chat. A newer code replaces it. Your phone must be on the tailnet.

If a Linux machine runs `ufw`, allow the port on the Tailscale interface only:

```bash
sudo ufw allow in on tailscale0 to any port 9977 proto tcp comment 'Fleet Monitor'
```

On a Linux machine without a desktop login, run `loginctl enable-linger` once so the agent starts at boot.

Run the install script again to upgrade. It keeps the token and the log.

## Security

- The agent binds only the machine's Tailscale IPv4 address, port 9977. Tailscale encrypts the traffic.
- Every request needs the machine's own bearer token. The one exception trades a setup code for it: the code is single-use, expires after 10 minutes, is stored only as a hash, and five wrong tries within a minute block all tries. The agent refuses to start if the token file is readable by other users.
- The API can only read metrics. To replace a token, delete the token file, run the installer again and pair again.

## Operate

| | Linux | macOS |
|---|---|---|
| Logs | `journalctl --user -u fleet-agent` | `~/Library/Logs/fleet-agent.log` |
| Restart | `systemctl --user restart fleet-agent` | `launchctl kickstart -k gui/$UID/com.sidlakkoju.fleet-agent` |
| Remove | `deploy/uninstall-linux.sh` | `deploy/uninstall-macos.sh` |

Restart the agent if a machine's Tailscale IP ever changes.

`FLEET_TOKEN=$(cat <token file>) go run ./cmd/fleetcheck -host <ip> -detail`, run in `agent/`, streams from an agent and then checks that it went idle.

## Release to TestFlight

On the Mac with the signing identity: `deploy/testflight.sh <commit on main> --upload`.
