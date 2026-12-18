# Oma_HUD — floating HUD companion for Omarchy

Oma_HUD is a floating, animated HUD companion for **Omarchy** (Hyprland + Quickshell),
ported from a 3D HUD concept into a native Quickshell layer-shell overlay.

It is click-through until you hover (on the `top` layer), click to
assemble/disassemble, drag to move, and remembers its spot per monitor. It
follows the active Omarchy theme and reacts to workspaces, system events,
audio, media playback, battery, and AI agent activity.

## Screenshots

| Assembled | Disassembled |
|---|---|
| ![Oma_HUD assembled](docs/hud-assembled.png) | ![Oma_HUD disassembled](docs/hud-disassembled.png) |

## Features

- **Assembled / disassembled HUD** with smoothly animated 3D ring morph and
  click toggle; five-dot disassembled mode.
- **Workspace-aware**: on an empty workspace it centers and switches to the
  disassembled 500 px layout; returning to a filled workspace restores the
  remembered position and assembled mode. Mode changes are applied at the new
  spot, with a clean disappear/reappear transition.
- **Drag & snap**: drag anywhere to move; positions are saved per monitor and
  snap to screen edges/corners.
- **Theme-aware**: follows `Commons.Color.accent` / `foreground` live when the
  Omarchy theme changes.
- **System stats**: CPU, RAM and temperature in the bottom-left, plus
  load-driven rings. The text+icon readout can be toggled separately
  (`showStatText`) while the rings keep following system load.
- **Audio-reactive ring**: live waveform from the default audio sink (`cava`).
- **Agent effects**: busy glow, run timer, sessions, tasks, tokens, approval
  and error lines for any agent: optional hooks for Claude Code, Codex,
  Gemini CLI and OpenCode, or any tool that calls `oma-hud-agent`.
- **Media toast**: top-center now-playing card on track changes with adaptive
  title wrapping/shrinking so the card size never changes.
- **Battery & power**: top-right battery + mic/cam badges, low-battery reminder
  card (below 20 %, repeats every 5 minutes), and a bottom-right power-profile
  icon (power-saver / balanced / performance; assembled mode).
- **Connectivity, system events & opening greeting**: online/offline notice
  (local route state by default; external reachability probes are opt-in),
  volume/brightness/mic/cam/notification/screenshot pulses, boot/welcome
  overlay with battery and agent summary (weather lookup is opt-in), and
  update badge.
- **Profiles & accessibility**: bar presets (Compact / Normal / Show-off),
  glow intensity, sound effects with volume, and reduce motion (also follows
  Omarchy's own reduce-motion setting).

## Requirements

- Omarchy with Hyprland and Quickshell (Omarchy shell).
- Python 3 with `dbus` and `gi` (`python-dbus`, `python-gobject`).
- `cava` for the audio waveform ring.
- `playerctl` for MPRIS media metadata.
- PipeWire / WirePlumber / PulseAudio tools: `pw-play`, `wpctl`, `pactl`.
- `brightnessctl`, `dbus-monitor` (package `dbus`), `gdbus` (package `glib2`),
  `curl`, `jq`.
- Optional: `checkupdates` (`pacman-contrib`), `yay` or `paru` for the update
  badge; `power-profiles-daemon` for the power-profile indicator; Claude Code,
  Codex, Gemini CLI or OpenCode for the agent hooks; a battery is optional.

On Arch Linux / Omarchy:

```bash
sudo pacman -S --needed python python-dbus python-gobject cava playerctl \
  pipewire wireplumber libpulse brightnessctl dbus glib2 curl jq pacman-contrib
```

## Install

Add the plugin through Omarchy, then install its helper CLIs
(`oma-hud-settings` and `oma-hud-agent`) into `~/.local/bin`:

```bash
omarchy plugin add https://github.com/bjorksander-netizen/Oma_HUD.git
~/.config/omarchy/plugins/bjorn.oma-hud/install.sh
omarchy plugin enable bjorn.oma-hud
```

Optional agent activity bridges (hooks for Claude Code, Codex, Gemini CLI and
OpenCode; re-run any time to refresh or connect more):

```bash
# connect every supported agent
~/.config/omarchy/plugins/bjorn.oma-hud/install.sh --agents all
# or only some, e.g.
~/.config/omarchy/plugins/bjorn.oma-hud/install.sh --agents claude,codex
# OpenCode-only shortcut from earlier versions still works
~/.config/omarchy/plugins/bjorn.oma-hud/install.sh --opencode
```

Hooks point at the plugin's `bin/oma-hud-agent-hook` and the OpenCode bridge
is symlinked into `~/.config/opencode/plugins/oma-hud-agent.js`, so later
plugin updates apply automatically. Each provider config is backed up before a
real change, and only handlers pointing at this plugin's own hook path are
added or removed — unrelated hooks in the same matcher group, even ones with
the same script name elsewhere, are preserved. Config updates use atomic file
exchange so a concurrent agent or user save is restored and folded into the
final result instead of being overwritten; backups are written before the
displaced copy is removed. Check or disconnect with:

```bash
~/.config/omarchy/plugins/bjorn.oma-hud/bin/oma-hud-agent-setup --status
~/.config/omarchy/plugins/bjorn.oma-hud/bin/oma-hud-agent-setup --remove all
```

The bar control panel is a separate plugin:
[Oma_HUD-control](https://github.com/bjorksander-netizen/Oma_HUD-control).

### Updating

```bash
omarchy plugin update bjorn.oma-hud
~/.config/omarchy/plugins/bjorn.oma-hud/install.sh
omarchy restart shell
```

Re-running `install.sh` updates the helper CLIs in `~/.local/bin` and
automatically refreshes any agent bridge already connected (migrating an old
copied OpenCode bridge to the plugin symlink). Do not skip it: `omarchy plugin
update` alone only updates files inside the plugin directory, so helper copies
in `~/.local/bin` (and old copied bridges) would otherwise stay on the old
version.

## Usage

- **Click** the HUD to toggle assembled/disassembled.
- **Drag** it to move; release near an edge/corner to snap.
- On the `top` layer the HUD is click-through until the pointer rests on it for
  `hoverDelayMs` (default 3000 ms); `normal` and `bottom` layers take input
  immediately.
- Manage settings from the Oma_HUD Control bar widget or with `oma-hud-settings`:

```bash
oma-hud-settings get <key>
oma-hud-settings set <key> <value>
oma-hud-settings json
oma-hud-settings preset compact|normal|showoff
oma-hud-settings reset
```

Settings are stored in `~/.config/omarchy/oma-hud/settings.json`; the companion
only writes through `oma-hud-settings` so updates stay atomic.

Key settings: `visible`, `layer`, `hudName`, `x`, `y`, `size`, `opacity`,
`allWorkspaces`, `agentEffects`, `showStats`, `showStatText`, `centerOnEmpty`, `autoAssemble`,
`themeAware`, `soundEnabled`, `soundVolume`, `hoverDelayMs`, `assembled`,
`profile`, `glowIntensity`, `reduceMotion`, `onlineCheck`, `weatherLookup`,
`positions`. `hudName` is the
center name shown in assembled mode (default `Oma_HUD`, max 16 characters);
set it from the bar popup or with `oma-hud-settings set hudName "MY HUD"`.

### Privacy & network access

- By default the connectivity watcher only reads the local default-route state
  from `/proc/net/route` and sends no network traffic. Set `onlineCheck` to
  `true` (or enable **External internet check** in the bar panel) to opt in to
  periodic TCP probes to Cloudflare/Google endpoints.
- Weather in the opening greeting is off by default. Set `weatherLookup` to
  `true` (or enable **Weather lookup** in the bar panel) if you want the
  configured weather location sent to `wttr.in`.
- Agent and session state live in `~/.local/state/omarchy/oma-hud/`, created
  as a private `0700` directory owned by you; state/source/lock/temp files are
  written exclusively with mode `0600`. Agent hooks store only
  busy/approval/error markers and hashed session keys, never prompts, tool
  arguments, file paths, messages or raw error text. The aggregate
  `agent.json` `error` field stores only a fixed failure marker.

## Removal

```bash
~/.config/omarchy/plugins/bjorn.oma-hud/bin/oma-hud-agent-setup --remove all
omarchy plugin remove bjorn.oma-hud
rm -f ~/.local/bin/oma-hud-settings ~/.local/bin/oma-hud-agent
# fallback if the plugin folder was removed while OpenCode was still connected
rm -f ~/.config/opencode/plugins/oma-hud-agent.js
```

Your settings in `~/.config/omarchy/oma-hud/` and agent state in
`~/.local/state/omarchy/oma-hud/` are left in place; delete those folders too if
you want a completely clean uninstall. If you also use the bar panel, remove
[Oma_HUD-control](https://github.com/bjorksander-netizen/Oma_HUD-control).

## Agent integration

The HUD reads `~/.local/state/omarchy/oma-hud/agent.json`; a missing file means
idle. The CLI is provider-agnostic, so any agent or tool can drive it:

```bash
oma-hud-agent busy
oma-hud-agent idle
oma-hud-agent status
oma-hud-agent tasks 2
oma-hud-agent approval on
oma-hud-agent error "build failed"
oma-hud-agent token 1234
```

`oma-hud-agent error [message]` records only a fixed failure marker; the
message text itself is never written to disk. Manual CLI calls, the OpenCode
plugin and the Claude Code/Codex/Gemini CLI hooks all write private per-source
records under `~/.local/state/omarchy/oma-hud/` and are merged, so multiple
providers can be busy at once and the session count adds up.

Install the automatic hooks with `install.sh --agents all` (or a subset such as
`--agents claude,codex`; see [Install](#install)). They listen for
prompt/tool/stop/permission events and store only busy, approval and failure
markers plus a hashed session key. Other agent providers can call
`oma-hud-agent` from their own hooks, or pipe their hook JSON to
`~/.config/omarchy/plugins/bjorn.oma-hud/bin/oma-hud-agent-hook` (`--agent
claude`/`codex` use the Claude Code/Codex hook schema, `--agent gemini` maps
Gemini CLI events).

## Credits

- Inter font by The Inter Project Authors, licensed under the SIL Open Font
  License 1.1 (`fonts/OFL.txt`).
- Built for the [Omarchy](https://omarchy.org) desktop.

## License

MIT — see [LICENSE](LICENSE). The Inter font is licensed under the SIL Open
Font License 1.1 (`fonts/OFL.txt`).
