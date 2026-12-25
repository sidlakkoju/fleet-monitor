# Fleety, the iOS app

SwiftUI, iOS 18 and later, iPhone only, no third-party packages. The Xcode project is generated:

```sh
cd ios
xcodegen generate
open FleetMonitor.xcodeproj
```

## How it is put together

- `Net/Activity.swift` decides what may run: polling on the overview, one stream on a machine's screen, and nothing anywhere else or while the app is not active. `FleetModel` feeds it the scene state, the navigation path and the open sheet, and does what it says.
- `Net/SnapshotPoller.swift` polls one machine about every 3 seconds, one request at a time, and slows to 30 seconds while the machine is offline.
- `Net/LiveStream.swift` holds the WebSocket. It reconnects after 1 to 30 seconds and gives up on a silent connection after 8. The interval is 1 second, or 2 in Low Power Mode.
- `Store/MachineVault.swift` keeps the machine list, tokens included, in one Keychain item for this device only.
- `Model/Warnings.swift` has the warning limits.

## Plain HTTP

Agents speak plain HTTP inside the tailnet, where WireGuard encrypts it. App Transport Security stays on, with two exceptions in `project.yml`: `100.64.0.0/10` and `ts.net` with its subdomains. Address ranges work there from iOS 17. Single-label MagicDNS names and loopback need no exception. `TransportSecurityTests` checks that these are allowed and that other addresses are blocked. The app also refuses to save an address outside this set, and never follows redirects, so a token goes only to the machine it belongs to.

## Setup links

`fleetmonitor://add?name=..&host=..&port=..&token=..`, opened or scanned as a QR code. `name` and `port` are optional. The app always asks before it saves.

## Trying it without an agent

```sh
node tools/mock-agent.mjs
```

It serves a Linux-like machine on 127.0.0.1:19977 and a Mac-like one on 19978, and logs every request, stream and close. The token is `MOCK_TOKEN`, or the placeholder at the top of the script. To make a machine fail, call `http://127.0.0.1:19970/?machine=linux|mac&mode=up|down|error|garbage|hang`.

Debug builds read these, as environment variables or launch arguments (`-NAME value`). Release builds do not contain them.

| Name | Value |
|---|---|
| `FLEET_DEBUG_MACHINES` | JSON, `[{"name":"mac","host":"127.0.0.1","port":19978,"token":".."}]`. Held in memory; the Keychain is not touched. |
| `FLEET_DEBUG_ROUTE` | `overview`, `detail:<name>`, `settings`, `add`, `scan`, `edit:<name>` or `link:<url>` |
| `FLEET_DEBUG_SECTION` | On a machine's screen, scroll to `CPU`, `GPU`, `Memory`, `Disk`, `Network`, `Sensors`, `Battery` or `Processes` |

`tools/make-icon.swift <output.png>` draws the app icon.
