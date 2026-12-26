# How the apps look and read

The iPhone, Mac and Linux apps show the same things in the same words. Change this page first, then all of them.

## Getting around

- The Mac and Linux sidebar has **All devices**, **AI usage** and one entry for each device. A device's second line reads `cpu 21% · mem 38% · 84 W`, without the watts if the device reports none.
- **All devices** and every device page have a switch at the top right: **Performance | Energy**. It keeps the device that is open. There is no "Live" or "History".
- On the iPhone the overview and each device page link to **Energy**.

## Setting up this computer

The Mac and Linux downloads bring the agent with them. Nobody needs a terminal.

A dialog titled **Set up this computer** opens by itself the first time, unless an agent already runs here. It is also in the settings, under **This computer**. It has two switches, both off at first:

- **Background monitoring**: `Keeps the energy history and lets your other devices see this computer.`
- **AI usage**: `Shows what is left of your Claude, Codex and Grok plans.` Below it, the tools it found: `Found Claude, Codex`, or `No Claude Code, Codex or Grok Build login found`. Turning this on turns background monitoring on too, because the agent does the reading. Turning background monitoring off turns this off too.

A switch acts at once and shows a spinner until it is done. It shows what is really running, so a failed change flips it back and says why below it.

Steps that need the person appear below the switches, one row each, only while they are needed. A row has a short reason and one button, and goes away by itself once it is done:

| When | Row | Button |
|---|---|---|
| The Mac app was opened from the DMG or Downloads | `Move Fleety to the Applications folder first, so it can stay in the background.` | **Move to Applications** |
| The AppImage is not in the menu (Linux) | `Add Fleety to your applications menu.` | **Add** |
| Tailscale is missing | `Install Tailscale to reach this computer from your other devices.` | **Get Tailscale** |
| Tailscale is not connected | `Connect Tailscale to reach this computer from your other devices.` | **Open Tailscale** (Mac), none on Linux |
| macOS wants approval | `Allow Fleety in the background: turn on Fleety in Login Items.` | **Open System Settings** |
| Linux keeps power readings from the user | `Allow Fleety to read the power sensors. Asks for your password once.` | **Allow** |

The first two can show before anything is on. On the Mac nothing can be switched on until the app is moved. The others show only while background monitoring is on.

When the agent answers, a last row says `See this computer on your iPhone.` with the button **Show code**. It shows a QR code and `Scan this in Fleety. It works once, for 10 minutes.`

The button at the bottom reads **Done**, or **Not now** while both switches are off. Closing it never undoes anything.

An app that brings a newer agent than the one it installed replaces it without asking. It leaves an agent alone that came from the install script, until background monitoring is switched off and on.

## Device card

The rows are cpu, mem, disk, batt, net and power. The power row is the live reading and the energy since midnight on that device, with its cost at the price in the settings:

    power  84.2 W   today 1.24 kWh · $0.37

It comes from `energy` in the sample. Without it there is no power row.

The computer an app runs on is never shown as offline. If its agent is slow or stopped, the app reads the computer itself.

## Device page, Performance

The panels are as before, plus:

- **energy**: `now`, `today` and `cost today`, with a live graph of the watts and a button "Open Energy".
- **load over time**: CPU, GPU and memory with a Day, Week, Month, Year switch. It used to be under History.

## Energy

For all devices or one: the total and its cost, energy per hour, day or month, and power. For one device also its battery and where the numbers come from. CPU, GPU and memory are not here.

Tapping or clicking the values below the energy or power chart switches them between amounts, `2.81 kWh · $0.84`, and shares of the total of the rows, `84%`. Each chart remembers its own choice. A picked time shows the shares at that time. With a single row there is nothing to switch. A share too small to round to 1% reads `<1%`.

## AI usage

Limits show what is **left**, never what is used.

- The number reads `62% left`, and the bar is as long as what is left. All its lit blocks have one colour, `ramp(used)`: green when full, red when nearly empty.
- A limit that has reached 0 reads `used up`.
- Compact rows, on the overview card, the menu bar panel and the tray, read `claude weekly ▮▮▮▮▯▯ 62% 22h 49m` under the note `left · resets in`.

The page has a Day, Week, Month switch, and then from the top:

1. **tokens used** for all providers together. On the left the total in large type, `last 7 days`, and a row for each provider with its colour, name, tokens and share. On the right stacked bars per hour or day, in the provider's colour. Below, the four kinds: `cached input`, `new input`, `cache writes`, `output`.
2. One panel for each provider, titled with its name and plan, bordered in its colour. Everything about a provider is inside its panel:
   - **Limits left**: a row and bar for each limit, with when it resets.
   - **Limit left over time**: a line for each limit, 0 to 100%. A reset jumps back up. The time axis starts where the log starts if that is later than the range. The values below it are the current ones until a time is picked.
   - **Tokens per hour / per day**: bars in the provider's colour, with the total and the three models that used most.

A heading above every chart says what it shows. Pointing at a chart, or dragging on the iPhone, shows the values at that time.

| Provider | Colour |
|---|---|
| Claude | `#D97757` |
| Codex | `#19B38A` |
| Grok | `#8F85F5` |
| Another | `#9CA6B3` |

The first limit's line has the provider's colour, the second is `#E6EBF0`, and others are `#9CA6B3` and dashed.

Token counts are `950`, `12.3K`, `4.56M`, `1.24B`: three digits, with no zeros added.
