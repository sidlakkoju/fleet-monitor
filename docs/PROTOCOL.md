# Agent protocol, version 1

Plain HTTP on the machine's Tailscale IPv4 address, TCP port **9977**. Tailscale (WireGuard) encrypts the traffic. Every request except `POST /v1/pair`, the WebSocket upgrade included, needs `Authorization: Bearer <token>`; anything else gets `401`. The API only reads metrics, apart from the three `POST` routes for pairing and sharing.

| Route | Purpose |
|---|---|
| `GET /v1/snapshot` | One light sample as JSON, for the overview. Takes about 250 ms when the agent was idle. |
| `GET /v1/stream?detail=0\|1&interval=<ms>` | WebSocket. The server sends one JSON sample per text message. `interval` is 1000 to 10000, default 2000. The client sends nothing. |
| `GET /v1/history?range=day\|week\|month\|year&tz=<IANA name>` | Logged power and usage. See below. `404` from an agent that is too old. |
| `GET /v1/ai?range=day\|week\|month&tz=<IANA name>` | Limits of the user's AI plans. See below. `404` from an agent that is too old. |
| `GET /v1/tokens?range=day\|week\|month&tz=<IANA name>` | Tokens used by Claude Code, Codex and Grok Build. See below. `404` from an agent that is too old. |
| `GET /v1/status` | `{sampling, clients, detail, samples, agent}`. Never triggers sampling; used to check that the agent went idle. |
| `POST /v1/pair` | Trades a one-time setup code for the token. See below. |
| `POST /v1/pair-code` | Makes a setup code for this machine. See Sharing. `404` from an agent that is too old. |
| `POST /v1/offers` | Leaves a setup code of another machine for the app on this one. See Sharing. `404` from an agent that is too old. |

## Pairing with a setup code

`fleet-agent -pair-code` prints one line and exits. `fleet-agent -pair` prints the same kind of link with a QR code of it:

```
fleety://pair?host=100.101.102.103&port=9977&code=<16 characters>&name=desktop
```

It holds a random one-time secret, never the token. The secret works once, for 10 minutes, and only the newest printed one counts. Unknown query items must be ignored and `name` may be missing. `code` is lowercase letters and digits; treat it as opaque (1 to 64 characters of `a-z0-9`).

The app shows the name and host, and after the user confirms it sends, without an `Authorization` header:

```
POST /v1/pair
Content-Type: application/json

{"code": "<code>"}
```

| Status | Body | Meaning |
|---|---|---|
| 200 | `{"v": 1, "name": "desktop", "token": "..."}` | Paired. The code is spent, even if the reply gets lost. |
| 403 | `{"error": "wrong"}` | Unknown code, or a newer one replaced it. |
| 410 | `{"error": "expired"}` or `{"error": "used"}` | The code was right once. |
| 429 | `{"error": "slow_down"}` | Five failed tries within a minute. All tries are refused until `Retry-After` seconds have passed. |
| 400, 415, 500 | `{"error": "..."}` | Malformed request, or the agent could not record the use. |
| 401 | plain text | An older agent without this route. Update it. |

## Sharing

A device that knows machines A and B can pass A on to the app on B:

1. `POST /v1/pair-code` to A, with A's token. The reply is `{"v": 1, "name": "desktop", "code": "...", "secs": 600}`. The code works once at `POST /v1/pair`, like a printed one. The agent keeps the hashes of the last 16 in memory, so several can be open at once, they do not replace a printed code, and a restart forgets them.
2. `POST /v1/offers` to B, with B's token and `{"link": "fleety://pair?..."}`, the link to A with that code.

| Status | Body | Meaning |
|---|---|---|
| 200 | `{"v": 1}` | The offer waits for the app. A newer one for the same address replaces it. |
| 409 | `{"error": "no_app"}` | No app on this machine takes offers. |
| 429 | `{"error": "full"}` | Eight offers for other machines wait already. |
| 400, 500 | `{"error": "..."}` | Not a setup link, or the agent could not save it. |

The agent writes `{"link": "...", "expires": <Unix seconds>}` to a file in `~/.config/fleet-monitor/inbox/`, mode 600. The app makes that folder to say that it takes offers. It deletes each file as it reads it, drops expired ones, and asks the user before it pairs. No route returns offers, so B's token does not give access to A.

## Lifecycle

- The first subscriber starts the sampling loop. When the last one leaves, the loop ends at once and GPU and sensor handles close.
- The server pings every 5 seconds and drops a client that does not answer within 4. `URLSessionWebSocketTask` answers pings by itself while the app runs.
- `gpus`, `temps`, `fans` and `procs` are collected only while a `detail=1` client is connected, and sent only to such clients.
- Snapshots reuse counters for 15 seconds, so an overview refreshing every few seconds costs one read each time. Apart from the history log and AI usage, nothing runs between requests.

## History

The agent logs one reading every 15 seconds, connected or not. `tz` decides where days and months begin; without it the machine's own zone counts.

| `range` | Covers | `series` step | `bars` step |
|---|---|---|---|
| `day` | the last 24 clock hours, this one included | 10 minutes | hour |
| `week` | 7 days, today included | hour | day |
| `month` | 30 days, today included | day | day |
| `year` | 12 months, this one included | day | month |

```jsonc
{
  "v": 1, "range": "day", "start": 1798142400, "end": 1798228800,  // Unix seconds
  "since": 1798225200,        // when the log begins, to the hour; absent while it is empty
  "parts": [{"id": "cpu", "name": "CPU", "source": "Package energy counter (RAPL)", "measured": true},
            {"id": "rest", "name": "Rest of system", "source": "...", "measured": false}],  // false: an estimate
  "now": {"watts": 187.2, "power": "battery"},   // optional; power is battery, charging or ac, absent without a battery
  "total": { /* one bucket for the whole range; absent if nothing was logged */ },
  "series": [], "bars": [{
    "t": 1798225200, "end": 1798228800,
    "secs": 3600,             // time covered by readings; less than the bucket after sleep or a restart
    "cpu": 20.3, "cpuMax": 35.4, "mem": 39.3, "gpu": 10.2,   // average percent; gpu optional
    "power": {"secs": 3600, "watts": 210.2, "peak": 310.2,   // optional; average, and highest 15-second reading
              "wh": {"cpu": 75.6, "gpu": 83.6, "rest": 51.0}},  // by part, estimates included
    "battery": {"secs": 600, "wh": 4.2, "chargeSecs": 0}     // optional; time and energy on battery, time charging
  }]
}
```

- Buckets without readings are left out. Do not draw them as zero.
- `part.id` is `cpu`, `gpu`, `system` or `rest`. Energy is what the machine draws from the outlet, or would without its battery.

## AI usage

Off until the user runs `fleet-agent -ai-usage on`. The agent then asks each provider every 5 minutes, connected or not, with the login it finds on the machine. This route answers from memory and never causes a request to a provider. It holds no login, name or email address. Both query items are optional; without `range` there are no points.

```jsonc
{
  "v": 1, "enabled": true,
  "start": 1797624000, "end": 1798228800, "step": 3600,   // only with range; days follow tz
  "accounts": [{
    "id": "claude-0123456789ab",    // a hash; the same on every machine with this login
    "provider": "claude",           // claude, codex or grok
    "name": "Claude", "plan": "Max 5x",   // plan is optional
    "readAt": 1798225200,           // when the values were read; absent if it never worked
    "problem": "login_expired",     // optional; why the newest try failed. The values are from readAt
    "windows": [{
      "id": "five_hour", "name": "5-hour",
      "used": 42,                   // percent
      "partial": true,              // optional; covers only the models in its name
      "resetsAt": 1798236000,       // optional
      "secs": 18000,                // optional; length of the window
      "points": [[1798221600, 40]]  // start of a step, highest percent in it
    }],
    "credits": 25.5,                // optional; prepaid credits left
    "spend": {"used": 3.5, "limit": 20, "currency": "USD"}   // optional; paid on top of the plan this month
  }]
}
```

- `problem` is `login_expired`, `refused`, `rate_limited`, `unreachable`, `keychain` or `unreadable`.
- After `resetsAt`, `used` is out of date until the next reading.
- For the same `id` from two machines, take the newer `readAt` and merge the points.
- Range is `day` (10-minute steps), `week` (1 hour) or `month` (6 hours). Steps without readings are left out.

## Tokens

Counted from the logs that Claude Code, Codex and Grok Build keep on the machine. It is on when AI usage is on, and makes no request to a provider. The agent reads what is new in the logs once an hour, and when this route is asked, at most once a minute. The first time can take a while: the answer comes at once with `"scanning": true` and what is known so far. Ask again after a few seconds.

```jsonc
{
  "v": 1, "enabled": true, "scanning": false,
  "start": 1797624000, "end": 1798228800,   // days follow tz
  "providers": [{
    "id": "claude", "name": "Claude",       // claude, codex or grok
    "total": {"input": 0, "cacheRead": 0, "cacheWrite": 0, "output": 0},   // input is what was neither read from nor written to the cache
    "models": [{"name": "claude-opus-5-6", "tokens": 0}],   // all four added up, most first
    "bars": [{"t": 1797624000, "end": 1797710400, "input": 0, "cacheRead": 0, "cacheWrite": 0, "output": 0}]
  }]
}
```

- Bars are hours for `day`, and days otherwise. Bars without tokens are left out.
- Each machine counts its own logs, so add the machines up, for the same `id` and `t`.

## Sample

[`agent/model.go`](../agent/model.go) is the reference. Sizes are bytes, throughput is bytes per second, percentages are 0 to 100 unless noted, and `ts` is Unix milliseconds. Fields marked optional are absent, not null.

```jsonc
{
  "v": 1, "ts": 1798163172000, "detail": true,
  "host": {"name": "desktop", "os": "linux", "osName": "Arch Linux", "kernel": "7.3.8-arch1-1",
           "cpuModel": "Intel Core Ultra 9 285", "uptime": 86400, "agent": "0.1.0"},
  "cpu": {"total": 12.5, "cores": [10.0, 15.0], "freqMHz": 4200, "load": [1.2, 1.0, 0.9]},  // freqMHz optional
  "mem": {"total": 0, "used": 0, "available": 0, "cached": 0, "swapTotal": 0, "swapUsed": 0},
  "disks": [{"mount": "/", "device": "/dev/nvme0n1p2", "fs": "btrfs", "total": 0, "used": 0, "free": 0}],
  "diskIO": [{"device": "nvme0n1", "read": 0, "write": 0}],
  "net": [{"name": "eth0", "rx": 0, "tx": 0, "rxTotal": 0, "txTotal": 0, "virtual": false}],
  // optional; minutes, watts, cycles and healthPc are optional inside it
  "battery": {"percent": 80, "state": "discharging", "minutes": 240, "watts": 9.5, "cycles": 120, "healthPc": 91},
  // optional; watts is the newest reading, up to 15 seconds old, todayWh since midnight on the machine. Both include estimates
  "energy": {"watts": 84.2, "todayWh": 1240.5},

  // only when detail is true, and each is still optional
  "gpus": [{"name": "NVIDIA GeForce RTX 5080", "util": 13, "memUsed": 0, "memTotal": 0, "unified": false,
            "tempC": 30, "watts": 86, "wattsLimit": 360, "fanPc": 0, "clockMHz": 2600}],  // all but name and util optional
  "temps": [{"label": "CPU package", "c": 64}],
  "fans": [{"label": "Fan 1", "rpm": 1987}],
  "procs": {"total": 812, "top": [{"pid": 1, "name": "blender", "user": "alex", "cpu": 143.2, "mem": 0}]}
}
```

- `battery.state` is `charging`, `discharging`, `full` or `ac` (plugged in, not charging). `watts` is positive while discharging.
- Leave interfaces with `virtual: true` (tunnels, bridges) out of machine totals. Their traffic is already counted on the physical interface.
- `procs.top` is the union of the top 30 by CPU and the top 30 by memory, so the client can sort by either without asking again. `cpu` is percent of one core and can exceed 100.
- Unknown fields must be ignored. Arrays may be empty but are never null for `cores`, `disks`, `diskIO` and `net`.

## Local mode

`fleet-agent -local` serves the machine it runs on to the desktop app that started it, over stdin and stdout. It opens no port and needs no token, and it ends when stdin closes. The Linux app uses its own copy of the agent this way.

Each line is one JSON object. The app sends a path and picks the id; answers carry the same id and may come in any order.

```jsonc
{"id": 1, "path": "/v1/snapshot"}
{"id": 1, "status": 200, "body": {"v": 1}}                // body is absent unless status is 200

{"id": 2, "path": "/v1/stream?detail=1&interval=1000"}    // one answer per sample, until
{"id": 2, "cancel": true}
```

- Snapshots and streams are read by the process itself.
- `/v1/history`, `/v1/ai`, `/v1/tokens` and the sample's `energy` come from the agent installed on the same machine, if it answers on the machine's own Tailscale address. It never writes to that agent's files.
- Without that agent, the history is read from its log on disk, `energy` from the power sensors and that log, and tokens are counted into `~/.local/share/fleety`. AI limits are then missing.

## Setup mode

`fleet-agent -setup <action>` is how the desktop apps set up the computer they run on. It does one thing, prints one JSON object and exits. The exit status is 0 even if the action failed; `error` then says why, and the rest is the state after it.

| Action | |
|---|---|
| `status` | Changes nothing |
| `monitoring-on` | Linux: copies itself to `~/.local/bin/fleet-agent`, makes a token if there is none, and starts the systemd user service. Mac: makes the token, and removes an agent from the install script. The Mac app starts its own copy with `SMAppService`. |
| `monitoring-off` | Stops and removes that agent. The token and history stay. |
| `ai-on`, `ai-off` | Same as `-ai-usage` |
| `access` | Linux only: asks for an administrator with `pkexec`, then lets the user's group read the CPU's energy counter, and allows port 9977 from the tailnet in ufw or firewalld if one is on. `error` is `cancelled` if the person declined. |
| `pair` | Makes a setup code like `-pair-code` |

```jsonc
{
  "v": 1,
  "version": "0.2.0",             // of this program
  "tailscale": "connected",       // or disconnected, missing
  "monitoring": {
    "supported": true,            // false without a systemd user session
    "on": true,                   // on a Mac: an agent from the install script
    "answers": true,              // on its Tailscale address
    "version": "0.2.0",           // of the installed agent
    "byApp": true                 // false: it came from the install script
  },
  "ai": {"on": false, "tools": ["Claude", "Codex"]},
  "access": "needed",             // granted, not_needed
  "pairing": {"link": "fleety://pair?…", "qr": ["1111111…"], "secs": 600},  // pair only; 1 is black
  "error": "…"
}
```
