# Fleet Monitor

btop for a Tailscale fleet, on an iPhone. A small read-only agent runs on each machine and the iOS app talks to it directly over the tailnet.

- `agent/`: Go service for Linux and macOS. Idle until a client connects.
- `ios/`: SwiftUI app.
- `deploy/`: install scripts and service definitions.
- [`docs/PROTOCOL.md`](docs/PROTOCOL.md): the wire format.
