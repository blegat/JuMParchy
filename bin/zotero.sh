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

doing "Install or upgrade Zotero MCP with PDF support"
uv tool install --upgrade 'zotero-mcp-server[pdf]'
zotero_mcp="$(uv tool dir --bin)/zotero-mcp"

if command -v codex >/dev/null; then
  desc="Register Zotero MCP in Codex"
  if codex mcp get zotero >/dev/null 2>&1; then
    ok "$desc"
  else
    doing "$desc"
    codex mcp add zotero --env ZOTERO_LOCAL=true -- "$zotero_mcp" serve
  fi
fi

if command -v claude >/dev/null; then
  desc="Register Zotero MCP in Claude Code"
  if claude mcp get zotero >/dev/null 2>&1; then
    ok "$desc"
  else
    doing "$desc"
    claude mcp add --scope user zotero --env ZOTERO_LOCAL=true -- "$zotero_mcp" serve
  fi

  # The skill ships with the package upgraded above: --force keeps the copy in
  # ~/.claude/skills in step with it.
  doing "Install the zotero-cli skill in Claude Code"
  "$zotero_mcp" install-skill --target claude-user --force
fi

printf '%s\n' \
  'In Zotero, open Settings → Advanced and enable “Allow other applications on this computer to communicate with Zotero”.' \
  'Keep Zotero open and restart your assistant to connect.'
