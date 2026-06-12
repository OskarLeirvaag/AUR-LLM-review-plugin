#!/usr/bin/env bash
# Install aur-llm-review: symlink the script into ~/bin and wire it into yay's edit menu.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/bin"
TARGET="$BIN_DIR/aur-llm-review"
CONF_DIR="$HOME/.config/aur-llm-review"

mkdir -p "$BIN_DIR" "$CONF_DIR"

# Symlink so `git pull` updates the installed tool automatically.
ln -sfn "$REPO_DIR/aur-llm-review" "$TARGET"
chmod +x "$REPO_DIR/aur-llm-review"
echo "linked: $TARGET -> $REPO_DIR/aur-llm-review"

# Seed config if missing (never overwrite an existing one with a key in it).
if [ ! -f "$CONF_DIR/config" ]; then
  install -m 600 "$REPO_DIR/config.example" "$CONF_DIR/config"
  chmod 700 "$CONF_DIR"
  echo "created: $CONF_DIR/config  (edit it and paste your ANTHROPIC_API_KEY)"
else
  echo "kept existing: $CONF_DIR/config"
fi

# Wire into yay (idempotent; --save persists to ~/.config/yay/config.json).
if command -v yay >/dev/null 2>&1; then
  yay --editmenu --editor "$TARGET" --answeredit All --save >/dev/null
  echo "yay configured: editmenu on, editor=$TARGET, answeredit=All"
else
  echo "WARNING: yay not found; skipped yay wiring."
fi

# Remind about PATH for manual use (the yay hook uses the absolute path regardless).
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "note: $BIN_DIR is not on PATH; add  export PATH=\"\$HOME/bin:\$PATH\"  to ~/.zshrc for manual runs." ;;
esac

echo "done."
