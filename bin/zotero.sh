#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib.sh"

desc="Install Zotero via flatpak"
if flatpak list --app --columns=application 2>/dev/null | grep -qx org.zotero.Zotero; then
  ok "$desc"
else
  doing "$desc"
  omarchy-pkg-add flatpak
  flatpak install flathub org.zotero.Zotero
fi

# Flatpak overrides are idempotent and also apply to existing installations.
flatpak override --user --talk-name=org.freedesktop.secrets org.zotero.Zotero
ok "Allow Zotero to access the keyring"

link "Add Zotero desktop entry" \
  /var/lib/flatpak/exports/share/applications/org.zotero.Zotero.desktop \
  "$HOME/.local/share/applications"

if ! command -v uv >/dev/null; then
  omarchy-pkg-add uv
fi

zotero_mcp="$(uv tool dir --bin)/zotero-mcp"
desc="Install Zotero MCP with PDF support"
if [[ -x "$zotero_mcp" ]] && uv tool list --show-extras --color never |
  grep -Ex 'zotero-mcp-server [^ ]+ \[extras: ([^]]*, )?pdf(, [^]]*)?\]' >/dev/null; then
  ok "$desc"
else
  doing "$desc"
  uv tool install 'zotero-mcp-server[pdf]'
fi

claude_zotero_skill_is_current() {
  local tool_dir packaged_skill
  tool_dir="$(uv tool dir)/zotero-mcp-server"
  for packaged_skill in "$tool_dir"/lib/python*/site-packages/zotero_mcp/skills/zotero-cli; do
    if diff -qr -- "$packaged_skill" "$HOME/.claude/skills/zotero-cli" >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

if command -v codex >/dev/null; then
  desc="Register Zotero MCP in Codex"
  if codex mcp get zotero >/dev/null 2>&1; then
    ok "$desc"
  else
    doing "$desc"
    codex mcp add zotero --env ZOTERO_LOCAL=true -- "$zotero_mcp" serve
  fi
fi

if claude_bin="$(command -v claude)"; then
  # Match the config used by Omarchy's account dispatcher, if it is in use.
  claude_home="${CLAUDE_CONFIG_DIR:-}"
  if [[ -z "$claude_home" && "$claude_bin" == */omarchy/agent-accounts/bin/claude ]]; then
    claude_home="$(omarchy-agent-account-home claude)"
  fi

  desc="Register Zotero MCP in Claude Code"
  # `claude mcp get` health-checks the server. Setup only needs the saved entry.
  if jq -e '.mcpServers | objects | has("zotero")' "${claude_home:-$HOME}/.claude.json" >/dev/null 2>&1; then
    ok "$desc"
  else
    doing "$desc"
    claude mcp add --scope user zotero --env ZOTERO_LOCAL=true -- "$zotero_mcp" serve
  fi

  desc="Install the zotero-cli skill in Claude Code"
  if claude_zotero_skill_is_current; then
    ok "$desc"
  else
    doing "$desc"
    "$zotero_mcp" install-skill --target claude-user --force
  fi
fi

printf '%s\n' \
  'In Zotero, open Settings → Advanced and enable “Allow other applications on this computer to communicate with Zotero”.' \
  'Keep Zotero open and restart your assistant to connect.'
