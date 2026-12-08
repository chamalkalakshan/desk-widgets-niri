# desk-widgets-niri

Glass desktop widgets and an interactive desktop buddy for [Quickshell](https://quickshell.org) on
[niri](https://github.com/YaLTeR/niri) with the [Noctalia](https://github.com/noctalia-dev/noctalia)
shell. Everything sits on the desktop layer behind your windows, takes its colours from the current
wallpaper, and the compositor blurs the wallpaper behind each card so it stays readable on busy
wallpapers.

This is the niri build of [desk-widgets](https://github.com/chamalkalakshan/desk-widgets). It still
runs on Hyprland with Caelestia as before; niri is detected at start.

| | |
|---|---|
| ![Weather and system cards](docs/cards-right.png) | ![Network and homelab cards](docs/cards-left.png) |

*Weather and system cards (right column) and network and homelab cards (left column) on niri, with
the wallpaper blurred behind each card. The town name is blurred in this screenshot.*

## What you get

### Widgets (`shell.qml`)

| Card | Shows |
|---|---|
| **Battery** | charge, time left, power draw in watts, battery health (hidden on a PC without a battery) |
| **Network** | connection name, Wi-Fi signal, live download and upload speed with a graph |
| **Homelab** | online state, uptime, load / RAM / disk tiles and a chip per Docker container (only if `~/.ssh/config` has a `Host homelab`) |
| **Weather** | current conditions, high and low, humidity, wind, and the next six hours |
| **System** | CPU graph, then tiles for CPU, CPU temperature, Nvidia GPU power, RAM and each disk |

- The cards pause all refreshing while windows cover them or the screen is locked.
- The wallpaper behind each card is blurred by niri (`ext-background-effect`), rounded like the card.
- Weather comes from [Open-Meteo](https://open-meteo.com) (no API key). The location is found
  automatically (GeoClue, then your IP address), or put fixed `lat,lon` in a `location.txt` file next
  to `shell.qml` (not tracked by git).

### The buddy (`Pet.qml`)

| | |
|---|---|
| ![The buddy saying a line in its dialog box](docs/buddy-talking.png) | ![The buddy waving hello](docs/buddy-hello.png) |

A small creature that lives on an empty workspace, or beside a lone floating window.

- **It talks** in a little game-style dialog box that types each line out. It never repeats a line
  soon, even after a restart (it remembers the last 70 lines it said).
- **It reacts.** Hover and it perks up with hearts, click and it hops and says something, rub the
  mouse over it to pet it, hold the button to squish it, scroll to spin it, right-click and it gets
  shy, click it too often and it gets dizzy.
- **It has poses.** It tilts its head when curious, gets a laptop out while the CPU is busy, peeks
  over the screen edge before climbing out, waves hello, and walks to its corner to sleep.
- **It has moods.** It sweats when the CPU is hot, looks sad on low battery, and sleeps late at night
  or when left alone for a while.
- **It stays out of the way.** It pops up about 2.5 seconds after you reach an empty workspace and
  leaves when a window opens. Beside a lone floating window it parks next to it and stays calm. When
  the CPU, memory, GPU or temperature run high it steps aside until things calm down.
- **It saves power.** It only breathes while something is going on. On a laptop its energy follows
  the power profile: power saver = asleep, balanced = calm, performance = lively.
- **It matches your wallpaper** and celebrates when the wallpaper changes.

## Requirements

- [niri](https://github.com/YaLTeR/niri) (blur needs a version with `ext-background-effect`, e.g. 26.04)
- [Noctalia](https://github.com/noctalia-dev/noctalia) for the colour scheme and lock hooks
- [Quickshell](https://quickshell.org), built against your current Qt version
- Fonts: Material Symbols Rounded and Rubik
- NetworkManager (`nmcli`) for the network card
- Optional: GeoClue (weather location), `nvidia-smi` (GPU power), power-profiles-daemon (laptop pacing)
- On Hyprland instead: [Caelestia shell](https://github.com/caelestia-dots/shell), plus `gcc`,
  `wayland-scanner` and the Wayland client headers to build the lock helper (`helpers/build.sh`)

## Install (niri + Noctalia)

```sh
git clone https://github.com/chamalkalakshan/desk-widgets-niri ~/.config/quickshell/desk-widgets
```

In `~/.config/niri/config.kdl`:

```kdl
spawn-sh-at-startup "echo unlocked > ~/.local/state/desk-widgets/lock-state; qs -c desk-widgets"
spawn-sh-at-startup "sleep 3; ~/.config/quickshell/desk-widgets/helpers/noctalia-colors"
```

In Noctalia's settings (`~/.local/state/noctalia/settings.toml`), so the colours follow the wallpaper
and the buddy knows when the screen locks:

```toml
[hooks]
colors_changed = [ "~/.config/quickshell/desk-widgets/helpers/noctalia-colors" ]
session_locked = [ "echo locked > ~/.local/state/desk-widgets/lock-state" ]
session_unlocked = [ "echo unlocked > ~/.local/state/desk-widgets/lock-state" ]
```

Restart the widgets by stopping the `qs -c desk-widgets` process and starting it again. Quickshell
reloads on file changes by itself, but a newly added QML component needs a real restart.

## Settings

Settings are the `readonly property` lines at the top of each file.

| File | Setting | Default | Meaning |
|---|---|---|---|
| `shell.qml` | `cardOpacity` | `0.5` | how see-through the cards are |
| `shell.qml` | `cardWidth` | `360` | card width in pixels |
| `Pet.qml` | `enabled` | `true` | turn the buddy off without removing it |
| `Pet.qml` | `size` | `1.45` | buddy size; `1` is the original size |
| `Pet.qml` | `onlyOnEmptyWorkspace` | `true` | `false` keeps the buddy on the desktop all the time |
| `Pet.qml` | `trickEverySec` | `5` | seconds between tricks (plus up to 4) |
| `Pet.qml` | `trickEverySecEmpty` | `2` | the same on an empty workspace |
| `Pet.qml` | `trickEverySecBeside` | `12` | the same beside a lone window |
| `Pet.qml` | `sleepAfterIdleMin` | `10` | idle minutes before it sleeps |
| `Pet.qml` | `paceByPowerProfile` | `true` | laptops: energy follows the power profile |
| `Pet.qml` | `stepAsideWhenBusy` | `true` | leave while the computer is working hard |
| `Pet.qml` | `nightFrom`, `nightTo` | `1`, `6` | hours between which it sleeps |

The System card's disk tiles are for `/` and `/data` (a missing `/data` is skipped); change the `df`
command in `shell.qml` to match your own mount points.

## Files

| Path | Purpose |
|---|---|
| `shell.qml` | the widget cards; loads the buddy |
| `Pet.qml` | the buddy |
| `helpers/noctalia-colors` | writes Noctalia's wallpaper palette for the widgets (niri) |
| `helpers/lock-notify.c` | small Wayland client that tells the buddy when the screen locks (Hyprland) |
| `helpers/build.sh` | builds `helpers/lock-notify` (Hyprland) |
