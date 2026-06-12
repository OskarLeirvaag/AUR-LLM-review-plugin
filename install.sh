#!/usr/bin/env bash
# Install aur-llm-review: symlink the script into ~/bin and wire it into yay's edit menu.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${AUR_LLM_REVIEW_BIN_DIR:-$HOME/.local/bin}"
TARGET="$BIN_DIR/aur-llm-review"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CONF_DIR="$CONFIG_HOME/aur-llm-review"

mkdir -p "$BIN_DIR" "$CONF_DIR"
chmod 700 "$CONF_DIR"

# Symlink so `git pull` updates the installed tool automatically.
ln -sfn "$REPO_DIR/aur-llm-review" "$TARGET"
chmod +x "$REPO_DIR/aur-llm-review"
echo "linked: $TARGET -> $REPO_DIR/aur-llm-review"

# Seed config if missing (never overwrite an existing one with a key in it).
if [ ! -f "$CONF_DIR/config" ]; then
  install -m 600 "$REPO_DIR/config.example" "$CONF_DIR/config"
  echo "created: $CONF_DIR/config  (edit it and paste your ANTHROPIC_API_KEY)"
else
  chmod 600 "$CONF_DIR/config"
  echo "kept existing: $CONF_DIR/config"
fi

# Wire into yay by editing its config directly. We deliberately do NOT run
# `yay ... --save`: bare yay (no -S/-Y operation) defaults to -Syu, so that form
# kicks off a full system upgrade as a side effect of saving config. Editing
# ~/.config/yay/config.json with jq is transaction-free and needs no password.
YAY_CFG="$CONFIG_HOME/yay/config.json"
if command -v yay >/dev/null 2>&1; then
  if ! command -v jq >/dev/null 2>&1; then
    echo "WARNING: jq not found; cannot edit $YAY_CFG. Set editmenu/editor/answeredit by hand."
  else
    mkdir -p "$(dirname "$YAY_CFG")"
    base='{}'; [ -f "$YAY_CFG" ] && base="$(cat "$YAY_CFG")"
    tmp="$(mktemp "$YAY_CFG.tmp.XXXXXX")"
    if printf '%s' "$base" | jq --arg ed "$TARGET" \
         '. + {editmenu: true, editor: $ed, answeredit: "All"}' >"$tmp" 2>/dev/null; then
      mv "$tmp" "$YAY_CFG"
      echo "yay configured in $YAY_CFG: editmenu on, editor=$TARGET, answeredit=All"
    else
      rm -f "$tmp"
      echo "WARNING: could not parse/update $YAY_CFG; set editmenu/editor/answeredit by hand."
    fi
  fi
else
  echo "WARNING: yay not found; skipped yay wiring."
fi

# Remind about PATH for manual use (the yay hook uses the absolute path regardless).
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "note: $BIN_DIR is not on PATH; add it to PATH for manual runs." ;;
esac

echo "done."
