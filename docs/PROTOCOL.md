# Agent protocol, version 1

Plain HTTP on the machine's Tailscale IPv4 address, TCP port **9977**. Tailscale (WireGuard) encrypts the traffic. Every request except `POST /v1/pair`, the WebSocket upgrade included, needs `Authorization: Bearer <token>`; anything else gets `401`. The API only reads metrics.

| Route | Purpose |
|---|---|
| `GET /v1/snapshot` | One light sample as JSON, for the overview. Takes about 250 ms when the agent was idle. |
| `GET /v1/stream?detail=0\|1&interval=<ms>` | WebSocket. The server sends one JSON sample per text message. `interval` is 1000 to 10000, default 2000. The client sends nothing. |
| `GET /v1/status` | `{sampling, clients, detail, samples, agent}`. Never triggers sampling; used to check that the agent went idle. |
| `POST /v1/pair` | Trades a one-time setup code for the token. See below. |

## Pairing with a setup code

`fleet-agent -pair-code` prints one line and exits:

```
fleety://pair?host=100.118.120.62&port=9977&code=<16 characters>&name=cachypc
```

It holds a random one-time secret, never the token. The secret works once, for 10 minutes, and only the newest one counts. Unknown query items must be ignored and `name` may be missing. `code` is lowercase letters and digits; treat it as opaque (1 to 64 characters of `a-z0-9`).

The app shows the name and host, and after the user confirms it sends, without an `Authorization` header:

```
POST /v1/pair
Content-Type: application/json

{"code": "<code>"}
```

| Status | Body | Meaning |
|---|---|---|
| 200 | `{"v": 1, "name": "cachypc", "token": "..."}` | Paired. The code is spent, even if the reply gets lost. |
| 403 | `{"error": "wrong"}` | Unknown code, or a newer one replaced it. |
| 410 | `{"error": "expired"}` or `{"error": "used"}` | The code was right once. |
| 429 | `{"error": "slow_down"}` | Five failed tries within a minute. All tries are refused until `Retry-After` seconds have passed. |
| 400, 415, 500 | `{"error": "..."}` | Malformed request, or the agent could not record the use. |
| 401 | plain text | An older agent without this route. Update it. |

The QR code of `fleet-agent -pair` is a different link, `fleetmonitor://add?host=..&port=..&name=..&token=..`, which holds the token itself.

## Lifecycle

- The first subscriber starts the sampling loop. When the last one leaves, the loop ends at once and GPU and sensor handles close.
- The server pings every 5 seconds and drops a client that does not answer within 4. `URLSessionWebSocketTask` answers pings by itself while the app runs.
- `gpus`, `temps`, `fans` and `procs` are collected only while a `detail=1` client is connected, and sent only to such clients.
- Snapshots reuse counters for 15 seconds, so an overview refreshing every few seconds costs one read each time. Nothing runs between requests.

## Sample

[`agent/model.go`](../agent/model.go) is the reference. Sizes are bytes, throughput is bytes per second, percentages are 0 to 100 unless noted, and `ts` is Unix milliseconds. Fields marked optional are absent, not null.

```jsonc
{
  "v": 1, "ts": 1798163172000, "detail": true,
  "host": {"name": "cachypc", "os": "linux", "osName": "CachyOS", "kernel": "7.3.8-1-cachyos",
           "cpuModel": "Intel Core Ultra 9 285", "uptime": 86400, "agent": "0.1.0"},
  "cpu": {"total": 12.5, "cores": [10.0, 15.0], "freqMHz": 4200, "load": [1.2, 1.0, 0.9]},  // freqMHz optional
  "mem": {"total": 0, "used": 0, "available": 0, "cached": 0, "swapTotal": 0, "swapUsed": 0},
  "disks": [{"mount": "/", "device": "/dev/nvme0n1p2", "fs": "btrfs", "total": 0, "used": 0, "free": 0}],
  "diskIO": [{"device": "nvme0n1", "read": 0, "write": 0}],
  "net": [{"name": "eth0", "rx": 0, "tx": 0, "rxTotal": 0, "txTotal": 0, "virtual": false}],
  // optional; minutes, watts, cycles and healthPc are optional inside it
  "battery": {"percent": 80, "state": "discharging", "minutes": 240, "watts": 9.5, "cycles": 120, "healthPc": 91},

  // only when detail is true, and each is still optional
  "gpus": [{"name": "NVIDIA GeForce RTX 5080", "util": 13, "memUsed": 0, "memTotal": 0, "unified": false,
            "tempC": 30, "watts": 86, "wattsLimit": 360, "fanPc": 0, "clockMHz": 2600}],  // all but name and util optional
  "temps": [{"label": "CPU package", "c": 64}],
  "fans": [{"label": "Fan 1", "rpm": 1987}],
  "procs": {"total": 812, "top": [{"pid": 1, "name": "godot", "user": "sid", "cpu": 143.2, "mem": 0}]}
}
```

- `battery.state` is `charging`, `discharging`, `full` or `ac` (plugged in, not charging). `watts` is positive while discharging.
- Leave interfaces with `virtual: true` (tunnels, bridges) out of machine totals. Their traffic is already counted on the physical interface.
- `procs.top` is the union of the top 30 by CPU and the top 30 by memory, so the client can sort by either without asking again. `cpu` is percent of one core and can exceed 100.
- Unknown fields must be ignored. Arrays may be empty but are never null for `cores`, `disks`, `diskIO` and `net`.
