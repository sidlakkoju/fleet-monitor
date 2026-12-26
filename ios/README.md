# Fleety, the iPhone and Mac apps

SwiftUI, iOS 18 and macOS 15 or later, no third-party packages. The Xcode project is generated:

```sh
cd ios
xcodegen generate
open FleetMonitor.xcodeproj
```

## How it is put together

- `Net/Activity.swift` decides what may run: polling on the overview, one stream on a machine's screen, and nothing anywhere else or while the app is not active. `FleetModel` feeds it the scene state, the navigation path and the open sheet, and does what it says.
- `Net/SnapshotPoller.swift` polls one machine about every 3 seconds, one request at a time, and slows to 30 seconds while the machine is offline.
- `Net/LiveStream.swift` holds the WebSocket. It reconnects after 1 to 30 seconds and gives up on a silent connection after 8. The interval is 1 second, or 2 in Low Power Mode.
- `Views/HistoryView.swift` is the Energy page of one machine or of all. It neither polls nor streams: it fetches `/v1/history` when it opens and once a minute while it is on screen. `Views/HistoryCharts.swift` has the charts and `Model/EnergyHistory.swift` the data. The electricity price is in the app's settings, 0.30 $/kWh at first.
- `Views/AIUsageView.swift` shows the limits of AI plans, on their own screen and on the overview. It asks `/v1/ai` once a minute while it can be seen. `Model/AIUsage.swift` counts an account once when several machines are signed in to it.
- `Store/MachineVault.swift` keeps the machine list, tokens included, in one Keychain item for this device only.
- `Model/Warnings.swift` has the warning limits.

## The Mac app

`FleetMonitorMac` is a native macOS target, not Catalyst or the iPhone app in a window. It compiles the shared code in `FleetMonitor/` (model, network, Keychain, panels, charts), and `FleetMonitorMac/` adds the window, sidebar, menu bar item and settings. `project.yml` lists the iPhone-only files it leaves out, and `Views/PlatformViews.swift` has the small differences in shared views. Both apps have the same bundle ID, so they share one App Store Connect record. The same tests run for both: schemes `FleetMonitor` and `FleetMonitorMac`.

- The sidebar shows every machine, so the Mac polls them all and streams the one that is open. `VisibilityReader` stops both when no part of the window can be seen. The menu bar panel polls only while it is open.
- The Mac app is sandboxed and uses the data protection keychain, which needs a signed build: pick your team in Xcode first.
- The Mac it runs on needs no agent and no pairing. `LocalMac.swift` and `LocalReadings.c` read it inside the app, with the same calls as the agent, and it is never saved. The sandbox blocks processes, fans, power and most temperatures, so those and Energy still need the agent. If the agent on the same Mac is paired, its entry takes the place of the built-in one, and the app reads the Mac itself while that agent does not answer.
- There is no camera scanning. Paste the setup code, or open its link.

## The Mac app for direct download

`FleetMonitorDirect` is the same Mac app with the agent inside, for the DMG. It is not sandboxed, because a sandboxed app may not start an agent that reads the whole Mac. The TestFlight target `FleetMonitorMac` has no agent and does not offer the setup dialog.

- `FleetMonitorDirect/build-agent.sh` runs in the build and puts a universal `fleet-agent` in `Contents/MacOS`. It needs Go. The launch agent's plist is in `Contents/Library/LaunchAgents`, and `SMAppService` registers it as `com.sidlakkoju.fleetmonitor.agent`. The install script's agent is `com.sidlakkoju.fleet-agent`. The log of both is `~/Library/Logs/fleet-agent.log`.
- `ComputerSetup` holds the state of the setup dialog, `SetupState` decides which rows show, and `SetupView` draws it. They are compiled into both Mac targets so that the same tests cover them. `FleetMonitorDirect/DirectSetup.swift` runs the bundled agent with `-setup`, off the main thread, and talks to `SMAppService`. The agent gets the arguments from the launch agent's plist, so both always use the same port and files.
- Once its agent answers, the app pairs with it by itself. This Mac then has history and AI usage like any other machine.
- At launch the app compares a hash of the bundled agent and its plist with the one it registered last. If they differ, it registers the new one, which restarts it. It never does that to an agent from the install script.
- macOS remembers an ad-hoc signed agent by its exact hash. After a rebuild without a certificate, launchd refuses the new one with `OS_REASON_CODESIGNING`. Builds signed with a team do not have this problem.
- Without a provisioning profile there is no data protection keychain, so this version keeps the machines in the login keychain. It does not see the machines saved by the TestFlight version.
- Nothing can be switched on until the app is in an Applications folder. `AppMover` moves it there and opens it again.

`deploy/release-mac.sh <commit> <version>` builds, signs, notarizes and staples `build/Fleety-macOS.dmg`. It needs a Developer ID Application certificate and, once, credentials for Apple's notary service:

```sh
xcrun notarytool store-credentials fleety-notary --apple-id <Apple ID> --team-id <team ID>
```

It asks for an [app-specific password](https://support.apple.com/102654). `--skip-notarize` makes a DMG for a test on the same Mac.

## Plain HTTP

Agents speak plain HTTP inside the tailnet, where WireGuard encrypts it. App Transport Security stays on, with two exceptions in `project.yml`: `100.64.0.0/10` and `ts.net` with its subdomains. Address ranges work there from iOS 17. Single-label MagicDNS names and loopback need no exception. `TransportSecurityTests` checks that these are allowed and that other addresses are blocked. The app also refuses to save an address outside this set, and never follows redirects, so a token goes only to the machine it belongs to.

## Pairing

`fleet-agent -pair-code` prints a setup code, `fleety://pair?host=..&port=..&code=..&name=..`, and `fleet-agent -pair` shows the same as a QR code. It works once, for 10 minutes, and holds no token. Pasting, scanning and tapping it all go the same way:

1. `Model/PairingLink.swift` finds the link in the text and checks it. Pasted text may be a whole chat message: quotes, brackets and line breaks inside the link are fine, but two different links are refused. The host must be a tailnet address.
2. A sheet shows the name and the address. Nothing is sent before the tap.
3. `Net/PairingClient.swift` sends one `POST /v1/pair`, with no token, no redirects, an 8 second limit and at most 16 KB of reply. It never repeats the request by itself, because the first one may have used up the code.
4. The token goes to the Keychain. A machine already saved at the same address gets the new token and keeps its name.

`Store/Pairing.swift` holds the state of one try. Closing the sheet cancels it, and nothing is saved afterwards. The code is never stored or logged, and the clipboard is read only through the system Paste button.

Links of the form `fleetmonitor://add?name=..&host=..&port=..&token=..` still work.

## Sharing

`Views/ShareView.swift` passes a saved machine on to another one, or makes a link. `Net/ShareClient.swift` makes the two requests, described in [PROTOCOL.md](../docs/PROTOCOL.md#sharing). `FleetMonitorMac/ShareInbox.swift` looks for offers every 2 seconds while the window can be seen, and opens the pairing sheet. Only the direct download can receive them, because the sandbox keeps the TestFlight version out of that folder.

## Trying it without an agent

```sh
node tools/mock-agent.mjs
```

It serves a Linux-like machine on 127.0.0.1:19977 and a Mac-like one on 19978, and logs every request, stream and close. The token is `MOCK_TOKEN`, or the placeholder at the top of the script. `POST /v1/pair` accepts any code that starts with `mock`, once per machine. The codes `expired`, `used`, `slow`, `old`, `broken`, `redirect`, `huge`, `drop` and `hang` fail in that way, and any other code is wrong. To make a machine fail, call `http://127.0.0.1:19970/?machine=linux|mac&mode=up|down|error|garbage|hang`.

Debug builds read these, as environment variables or launch arguments (`-NAME value`). Release builds do not contain them.

| Name | Value |
|---|---|
| `FLEET_DEBUG_MACHINES` | JSON, `[{"name":"mac","host":"127.0.0.1","port":19978,"token":".."}]`. Held in memory; the Keychain is not touched. |
| `FLEET_DEBUG_ROUTE` | `overview`, `detail:<name>`, `energy`, `energy:<name>`, `ai`, `settings`, `add`, `paste`, `scan`, `edit:<name>`, `share:<name>` or `link:<url>` |
| `FLEET_DEBUG_INBOX` | Mac only: the folder to look for shared machines in |
| `FLEET_DEBUG_SETUP` | Mac only: a made-up state for the setup dialog, in which nothing is started. `fresh`, or a list such as `on`, `on,missing`, `on,disconnected`, `approval`, `fresh,elsewhere`, `fresh,notools`. Add `-showsSetup YES` to open the dialog when it would not open by itself. |
| `FLEET_DEBUG_SECTION` | On a machine's screen, scroll to `CPU`, `GPU`, `Memory`, `Disk`, `Network`, `Sensors`, `Battery` or `Processes`. Under Energy, `Summary`, `Energy`, `Power` or `Sources`. Under AI usage, `Tokens`, `claude`, `codex` or `grok` |

`-historyRange day`, `week`, `month` or `year` picks the range of Energy in any build, `-loadRange` and `-aiUsageRange` those of the other charts. The mock agent's numbers are made up.

`tools/make-icon.swift <output.png>` draws the iPhone icon, and `--mac <folder>` the Mac ones.
