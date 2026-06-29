#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR="$HOME/hermes-backups"
BACKUP_FILE="$BACKUP_DIR/hermes-mission-control-$TIMESTAMP.tar.gz"

mkdir -p "$BACKUP_DIR"

echo "=== Hermes · Mission Control — Backup ==="
echo "Backing up to: $BACKUP_FILE"
echo ""

cd "$ROOT"

# NOTE: .env files are intentionally excluded — never put secrets in a backup tarball.
tar czf "$BACKUP_FILE" \
  --exclude='.git' \
  --exclude='node_modules' \
  --exclude='*.log' \
  --exclude='openclaw-official/config/logs/*' \
  --exclude='openclaw-official/.env*' \
  openclaw-official/ \
  scripts/ \
  tools/ \
  security/ \
  research/ \
  AGENTS.md \
  README.md \
  PROJECT_STATE.md \
  CLAUDE.md \
  .gitignore \
  2>/dev/null || true

SIZE=$(du -h "$BACKUP_FILE" | cut -f1)
echo "Backup complete: $BACKUP_FILE ($SIZE)"

# Keep only the 5 most recent backups
BACKUP_COUNT=$(ls -1 "$BACKUP_DIR"/hermes-mission-control-*.tar.gz 2>/dev/null | wc -l)
if [ "$BACKUP_COUNT" -gt 5 ]; then
  ls -1t "$BACKUP_DIR"/hermes-mission-control-*.tar.gz | tail -n +6 | xargs rm -f
  echo "Pruned old backups (kept 5 most recent)"
fi

echo ""
echo "To restore:  cd ~/Desktop && tar xzf $BACKUP_FILE"
echo ""
echo "=== Done ==="
