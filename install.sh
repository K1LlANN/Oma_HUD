#!/usr/bin/env bash
# Install the small helpers the Oma_HUD plugin expects in ~/.local/bin.
#
#   ./install.sh             install oma-hud-settings and oma-hud-agent
#   ./install.sh --opencode  also install the OpenCode agent-state bridge
#
# The plugin itself is installed with `omarchy plugin add <git-url>`.
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BIN_DIR="$HOME/.local/bin"
OPENCODE=0

for arg in "$@"; do
  case "$arg" in
    --opencode) OPENCODE=1 ;;
    -h|--help)
      sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "install.sh: unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

mkdir -p "$BIN_DIR"
install -m 755 "$HERE/bin/oma-hud-settings" "$BIN_DIR/oma-hud-settings"
install -m 755 "$HERE/bin/oma-hud-agent" "$BIN_DIR/oma-hud-agent"
echo "Installed oma-hud-settings and oma-hud-agent into $BIN_DIR"

if (( OPENCODE )); then
  PLUGIN_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode/plugins"
  mkdir -p "$PLUGIN_DIR"
  install -m 644 "$HERE/opencode/oma-hud-agent.js" "$PLUGIN_DIR/oma-hud-agent.js"
  echo "Installed OpenCode bridge into $PLUGIN_DIR/oma-hud-agent.js"
fi

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "Note: $BIN_DIR is not in PATH; the bar widget calls oma-hud-settings by name." ;;
esac
