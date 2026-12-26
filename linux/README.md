# Fleety, the Linux app

Qt 6 and QML, with KDE Frameworks for the tray icon, colours and single instance. It is made for Plasma 6 on Wayland. [docs/UI.md](../docs/UI.md) says how it looks and reads, for all apps.

## Install

The [releases](https://github.com/sidlakkoju/fleet-monitor/releases/latest) have packages with everything inside. To build it yourself, on Arch and CachyOS:

```sh
sudo pacman -S --needed base-devel cmake ninja go qt6-base qt6-declarative qt6-websockets qtkeychain-qt6 kirigami \
  qqc2-desktop-style kcolorscheme kdbusaddons kstatusnotifieritem kwindowsystem layer-shell-qt
deploy/install-linux-app.sh
```

Other distributions have the same packages under other names; that has not been tried. It needs GCC 13 or later.

The script builds in `build/linux-app` and installs to `~/.local`: `bin/fleety`, `lib/fleety/fleety-local`, a menu entry and icons. It also makes Fleety open `fleety://` links. It does not touch an installed `fleet-agent`. Run it again to upgrade. `deploy/uninstall-linux-app.sh` removes the app, and with `--purge` its settings too.

## Make a release

```sh
deploy/release-linux.sh 0.2.0
```

It needs only Docker, and writes an AppImage and packages for Debian, Fedora and Arch to `build/release`. They hold the same folder: the app, `fleety-local`, and Qt, KDE Frameworks and the Breeze icons and style from Debian 13. The packages put it in `/opt/fleety`. Libraries that must match the computer's drivers, such as OpenGL and Wayland, are listed in `deploy/linux-bundle/system-libraries` and are not included.

## Add a machine

```sh
fleety 'fleety://pair?host=…&port=…&code=…&name=…'
```

Keep the quotes, because the link has `&` in it. This works from a terminal without a display as well, such as over SSH, as long as you are logged in to the desktop. If Fleety is already running, that window shows the question. Nothing is sent until someone clicks "Add machine" there.

A link given as an argument can be seen by other users of the computer for a moment. It works once, for 10 minutes. Pasting it into the app avoids that.

## How it is put together

- `src/fleetmodel` holds the devices, the open place and the open dialog, and decides what may run: polling every 3 seconds while the window or the tray panel can be seen, one stream for the open device, and nothing while they are hidden or minimised or the screen is locked.
- `src/agentclient` talks to other machines: only tailnet addresses, no proxy, no redirects.
- `src/localagent` reads this computer. It starts `fleety-local`, a copy of the agent, with `-local` and talks to it over a pipe, as described in [docs/PROTOCOL.md](../docs/PROTOCOL.md#local-mode). It runs with the user's rights and ends with the app.
- If this computer is also paired, only the paired entry is shown. It is still read through `fleety-local`, so it does not go offline with its agent.
- `src/setup` is the **Set up this computer** dialog. It runs `fleety-local -setup` as described in [docs/PROTOCOL.md](../docs/PROTOCOL.md#setup-mode), which copies the agent to `~/.local/bin` and starts it as a systemd user service. At start it replaces an older agent that the app installed.
- `src/appimage` puts the AppImage in the applications menu.
- `src/pairing` sends the setup code once, over a plain socket, so that no library can repeat the request.
- `src/vault` keeps addresses and tokens in the wallet (KWallet or another Secret Service). Without one it uses `~/.config/fleety/machines.json`, readable only by the user.
- `src/historystore`, `src/aiusage` and `src/tokenusage` turn the agents' answers into what the pages show.
- `src/tray` places the panel next to the tray icon with layer-shell. On X11 it is an ordinary window.
- `qml/` has the pages. `Theme.qml` has the colours and sizes.

## Tests

```sh
cmake -S linux -B build/linux-debug -G Ninja -DCMAKE_BUILD_TYPE=Debug -DFLEETY_DEBUG=ON -DBUILD_TESTING=ON
cmake --build build/linux-debug
ctest --test-dir build/linux-debug --output-on-failure
```

To try the app without other machines, run `node ios/tools/mock-agent.mjs` and start `build/linux-debug/fleety` with these variables. Release builds do not read them, and refuse 127.0.0.1.

| Name | Value |
|---|---|
| `FLEET_DEBUG_MACHINES` | JSON, `[{"name":"desktop","host":"127.0.0.1","port":19977,"token":".."}]`. Held in memory; the wallet is not touched. |
| `FLEETY_LOCAL_AGENT` | The program that reads this computer: `cd agent && go build -o fleety-local .` |
| `FLEET_DEBUG_NO_LOCAL` | Set it to hide this computer |
| `FLEET_DEBUG_ROUTE` | `detail:<name>`, `energy:all`, `energy:<name>`, `ai`, `settings`, `panel`, `add`, `paste`, `setup`, `edit:<name>` or `link:<url>` |
| `FLEET_DEBUG_SHOT` | Saves the open windows to this path plus `.png`, then quits |
| `FLEET_DEBUG_SHOT_AFTER`, `FLEET_DEBUG_SCROLL`, `FLEET_DEBUG_SIZE` | Seconds, pixels, and a window size such as `1120x780` |
