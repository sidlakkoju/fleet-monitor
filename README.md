# Fleety

Fleety shows what your computers are doing, on your iPhone. It looks a lot like btop: CPU, memory, disks, network, GPU, temperatures and processes, live. It shows how much power each machine draws now, how much energy it used and what that cost. It can also show what is left of your AI plans and how many tokens you used.

It works with Linux machines and Macs (tested on Apple silicon), over [Tailscale](https://tailscale.com). There is no account and no server in between.

[See Fleety in action on its website](https://sidlakkoju.github.io/fleety/).

<p>
  <img src="docs/screenshots/devices.png" width="30%" alt="List of two machines with CPU, memory, disk and network">
  <img src="docs/screenshots/detail.png" width="30%" alt="Live CPU cores and GPU of one machine">
  <img src="docs/screenshots/detail-processes.png" width="30%" alt="Fans and running processes of one machine">
</p>
<p>
  <img src="docs/screenshots/history-day.png" width="30%" alt="Energy and power of one machine over a day">
  <img src="docs/screenshots/history-month.png" width="30%" alt="Energy of all machines over a month">
</p>

The data in these screenshots is made up.

## Get the app

[Join the TestFlight beta](https://testflight.apple.com/join/97t2N8fF). You need an iPhone with iOS 18 or later. You can also [build it yourself](#build-the-app).

### Mac app

There is also a native Mac app, for macOS 15 or later: the same live view and energy, with your machines in a sidebar and their CPU and memory in the menu bar. The Mac it runs on shows up by itself.

Download `Fleety-macOS.dmg` from the [latest release](https://github.com/sidlakkoju/fleet-monitor/releases/latest), open it and drag Fleety to Applications. The agent is inside the app, so there is nothing else to install. A dialog offers **Background monitoring**, which records the energy history and lets your iPhone see this Mac, and **AI usage**. It leads you through anything macOS or Tailscale needs, and shows a code to scan with the iPhone. You find it again in the settings, under Devices.

To add other machines: the Mac app has no camera scanning, so copy the `fleety://` link from step 2 below and choose File > Paste Setup Code, or just open the link.

<img src="docs/screenshots/mac.png" width="92%" alt="The Mac app with two machines in the sidebar and the live view of one">

The Mac app also comes through the TestFlight link above, once Apple has approved the Mac beta. That version may not start an agent itself, so [install it](#set-up-a-machine) if you want the processes, fans, power and history of that Mac. To build it yourself, choose the FleetMonitorMac scheme [in Xcode](#build-the-app) and pick your team, which the Keychain needs.

### Linux app

There is a native Linux app too, made with Qt for KDE Plasma 6. It shows the same things as the Mac app, with a system tray icon in place of the menu bar item. The computer it runs on shows up by itself, with everything the agent can read, and needs no setup code.

<img src="docs/screenshots/linux.png" width="92%" alt="The Linux app with two machines in the sidebar and the live view of one">

Download it from the [latest release](https://github.com/sidlakkoju/fleet-monitor/releases/latest). Everything it needs is inside, the agent too:

| | |
|---|---|
| Ubuntu 26.04, Debian 13 or later | `Fleety-x86_64.deb` |
| Fedora 42 or later | `Fleety-x86_64.rpm` |
| Arch, CachyOS, Manjaro | `Fleety-x86_64.pkg.tar.zst` |
| Others with glibc 2.41 or later | `Fleety-x86_64.AppImage` |

The first time, it offers to set up this computer: a switch for background monitoring, which records the energy history and lets your other devices see it, and one for AI usage. No terminal needed. Turn both switches off before you remove the app, or the agent keeps running. The packages are not signed, so your software centre may say that the source is unknown.

You can also build it from a clone of this repository, without root:

```bash
deploy/install-linux-app.sh
```

[linux/README.md](linux/README.md) lists the packages that needs. To add another machine, get its `fleety://` link as in step 2 below, then open the link, choose Add device > Paste Setup Code, or run `fleety 'fleety://pair?…'`. The app asks before it adds anything. Energy history and AI plan limits are recorded by the agent, which the switches in the settings under **This computer** turn on.

## Set up a machine

On a computer with the Linux app or the downloaded Mac app, use its **Set up this computer** dialog instead. These steps are for servers and other machines without the app.

You need Tailscale on the machine and on your phone, signed in to the same tailnet, and [Go](https://go.dev/dl/) 1.21 or later and Git on the machine. A Mac also needs the Command Line Tools (`xcode-select --install`).

1. Install the agent. The same command works on Linux and macOS:

   ```bash
   git clone https://github.com/sidlakkoju/fleet-monitor.git && ./fleet-monitor/install.sh
   ```

2. Get a setup code:

   ```bash
   ~/.local/bin/fleet-agent -pair
   ```

3. In the app, open Settings and tap "Scan setup code". If you are not in front of the machine, copy the `fleety://` link printed under the QR code and use "Paste setup code".

<p>
  <img src="docs/screenshots/settings.png" width="30%" alt="Settings with the machine list and the ways to add a machine">
  <img src="docs/screenshots/pair.png" width="30%" alt="Confirming a new machine">
</p>

The agent runs as a systemd user service or a launchd agent, without root. To upgrade, run `git pull` and `./install.sh` again. Your pairing and history are kept.

### Share a machine with another device

Once one device knows a machine, it can pass it on. On the iPhone, hold the machine's card and choose Share; on the Mac, right-click it in the sidebar. Send it to another of your computers, and Fleety there asks before it adds it. That needs the downloaded Mac app on the receiving side. For other devices, make a link and open it there. The agent on the shared machine has to be up to date.

### Extra steps on some Linux machines

- **No desktop login**, such as a server: run `loginctl enable-linger` once, so the agent starts at boot.
- **Firewall**: allow TCP port 9977 on the Tailscale interface. With ufw: `sudo ufw allow in on tailscale0 to any port 9977 proto tcp`
- **Power history**: Linux lets only root read the CPU's energy counter. `sudo deploy/install-linux-power.sh $USER` adds a udev rule that lets your user's group read it too. Without it you get CPU, GPU and memory over time but no power.

## AI usage

Fleety can show the limits of your Claude, Codex and Grok Build plans: how much is left, when it resets, and how that went over the last day, week or month. It also shows how many tokens you used, per provider and model.

<img src="docs/screenshots/ai-usage.png" width="30%" alt="What is left of a Claude and a Codex plan">

It is off at first. In the downloaded Mac app, turn it on in the settings under Devices, This computer. On other machines where you use these tools:

```bash
~/.local/bin/fleet-agent -ai-usage on
```

The agent then uses the logins that are already on that machine to ask each provider for your usage every 5 minutes. It asks the same addresses the tools themselves use. These are not documented for other programs, so they may stop working one day.

| | Login it reads |
|---|---|
| Claude | Claude Code, from `~/.claude` or the Mac's Keychain |
| Codex | A ChatGPT login in `~/.codex/auth.json`. API keys have no plan limits. |
| Grok Build | A Cursor login in `~/.grok/auth.json` |

It never changes or renews a login. If one has expired, the app shows the last values until you use the tool again. An account you use on several machines shows up once.

## How it works

Each machine runs a small agent written in Go. The app connects straight to it over your tailnet.

Live readings are taken only while the app is open. When you close it, the agent goes idle, and GPU, sensors and processes are read only while you look at that machine's screen.

The history always runs. Every 15 seconds the agent logs power and usage to `~/.local/share/fleet-monitor` on that machine. The file stays under about 2 MB. AI usage, if it is on, adds about 1 MB per account and is kept for 35 days. The app charts the last day, week, month or year from it. With AI usage on, the agent also reads the logs that Claude Code, Codex and Grok Build keep on that machine once an hour, and counts their tokens. It keeps the counts, not the text, and they do not leave the machine except to your app.

## How accurate is the power?

Part of it is measured and part is a guess. The app marks which is which.

| | Measured | Estimated |
|---|---|---|
| Linux | CPU, and NVIDIA GPUs | Everything else: 30 W, plus 10% lost in the power supply |
| Mac | The whole computer | 10% lost in the charger |

The 30 W stands for the board, memory, drives and fans, and can be well off for your machine. AMD and Intel graphics cards are not measured. If you own a plug-in power meter, correct the constants at the top of [`agent/meter_linux.go`](agent/meter_linux.go) or [`agent/meter_darwin.go`](agent/meter_darwin.go) and install again.

On a MacBook, we have not checked whether the sensor includes the power that charges the battery. If it does, energy that went through the battery is counted twice.

## Security

- The agent listens only on the machine's Tailscale address, never on your local network or the internet. The connection is plain HTTP inside Tailscale's encryption.
- It reports the numbers you see in the app and the names of running processes. Nothing can be run through it. A device with the token can also make setup codes for that machine, and leave one for the Fleety app there, which asks before it uses it.
- Your AI logins never leave the machine, except to the provider they belong to. The app gets only the numbers, the plan's name and a hash that tells accounts apart.
- Every request needs a token that is unique to the machine. The app keeps it in the iPhone's or Mac's Keychain, or in the Linux wallet.
- The setup code is not the token. It works once and expires after 10 minutes.

To replace a machine's token, delete `~/.config/fleet-monitor/token`, run `./install.sh` and pair again.

## If something is wrong

| | Linux | macOS |
|---|---|---|
| Logs | `journalctl --user -u fleet-agent` | `~/Library/Logs/fleet-agent.log` |
| Restart | `systemctl --user restart fleet-agent` | `launchctl kickstart -k gui/$UID/com.sidlakkoju.fleet-agent` |
| Uninstall | `deploy/uninstall-linux.sh` | `deploy/uninstall-macos.sh` |

If the Mac app brought the agent, the log is in the same place. Switch background monitoring off and on in Fleety to restart it. To uninstall, switch it off, then move Fleety to the Trash.

Restart the agent if the machine's Tailscale address changes. Uninstalling keeps the token and history unless you add `--purge`.

## Build the app

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
cd ios
xcodegen generate
open FleetMonitor.xcodeproj
```

The simulator works right away. For your own iPhone, pick your team under Signing & Capabilities and change the bundle identifier to one of your own. To try the app without an agent, use the mock agent described in [ios/README.md](ios/README.md).

## Run the tests

```bash
cd agent && go test ./...
```

For the iPhone and Mac apps, press Cmd-U in Xcode. For the Linux app, see [linux/README.md](linux/README.md#tests).

## Code

- [`agent/`](agent): the agent
- [`ios/`](ios): the app, with [notes on how it is built](ios/README.md)
- [`linux/`](linux): the Linux app, with [notes on how it is built](linux/README.md)
- [`docs/PROTOCOL.md`](docs/PROTOCOL.md): how the two talk
- [`deploy/`](deploy): install, uninstall and TestFlight scripts

The project started as "Fleet Monitor", so the code still uses that name.

[MIT license](LICENSE)
