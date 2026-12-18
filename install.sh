#!/usr/bin/env bash
# Install the small helpers the Oma_HUD plugin expects in ~/.local/bin and
# refresh any agent bridges that are already connected.
#
#   ./install.sh                          install/update helpers, refresh existing bridges
#   ./install.sh --opencode               also connect the OpenCode bridge
#   ./install.sh --agents all             connect Claude Code, Codex, Gemini CLI and OpenCode
#   ./install.sh --agents claude,codex    connect only the listed agents
#
# The plugin itself is installed with `omarchy plugin add <git-url>`.
# Agent hooks stay inside the plugin folder and point at bin/oma-hud-agent-hook,
# so later plugin updates apply automatically; re-running this script refreshes
# the helper CLIs in ~/.local/bin and any existing OpenCode symlink.
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BIN_DIR="$HOME/.local/bin"
SETUP="$HERE/bin/oma-hud-agent-setup"
OPENCODE=0
AGENTS=""

while [ $# -gt 0 ]; do
  case "$1" in
    --opencode) OPENCODE=1 ;;
    --agents)
      [ $# -ge 2 ] || { echo "install.sh: --agents needs a value (all or a comma-separated list)" >&2; exit 1; }
      AGENTS="$2"
      shift
      ;;
    --agents=*) AGENTS="${1#--agents=}" ;;
    -h|--help)
      cat <<'EOF'
Install the Oma_HUD helper CLIs and refresh connected agent bridges.

  ./install.sh                          install/update helpers, refresh existing bridges
  ./install.sh --opencode               also connect the OpenCode bridge
  ./install.sh --agents all             connect Claude Code, Codex, Gemini CLI and OpenCode
  ./install.sh --agents claude,codex    connect only the listed agents

The plugin itself is installed with `omarchy plugin add <git-url>`.
EOF
      exit 0
      ;;
    *)
      echo "install.sh: unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

mkdir -p "$BIN_DIR"
install -m 755 "$HERE/bin/oma-hud-settings" "$BIN_DIR/oma-hud-settings"
install -m 755 "$HERE/bin/oma-hud-agent" "$BIN_DIR/oma-hud-agent"
echo "Installed oma-hud-settings and oma-hud-agent into $BIN_DIR"

if [ ! -x "$SETUP" ]; then
  echo "install.sh: missing agent setup helper: $SETUP" >&2
  exit 1
fi

# Refresh bridges already connected by an earlier install (including migrating
# an old copied OpenCode bridge to the plugin symlink).
"$SETUP" --refresh

if (( OPENCODE )); then
  "$SETUP" opencode
fi

if [ -n "$AGENTS" ]; then
  IFS=',' read -r -a agent_list <<< "$AGENTS"
  cleaned=()
  for agent in "${agent_list[@]}"; do
    [ -n "$agent" ] && cleaned+=("$agent")
  done
  if [ "${#cleaned[@]}" -eq 0 ]; then
    echo "install.sh: --agents needs at least one agent" >&2
    exit 1
  fi
  "$SETUP" "${cleaned[@]}"
fi

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "Note: $BIN_DIR is not in PATH; the bar widget calls oma-hud-settings by name." ;;
esac
