#!/usr/bin/env bash
# Installs lightweight local Git pre-commit and commit-msg hooks for iDuanJu.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOOKS_DIR="$ROOT/.git/hooks"
mkdir -p "$HOOKS_DIR"

chmod +x "$ROOT/scripts/lint-changed.sh"

cat > "$HOOKS_DIR/pre-commit" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"
"$ROOT/scripts/lint-changed.sh" --staged
EOF
chmod +x "$HOOKS_DIR/pre-commit"

cat > "$HOOKS_DIR/commit-msg" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
MSG_FILE="$1"
FIRST_LINE="$(head -n 1 "$MSG_FILE")"
if [[ "$FIRST_LINE" =~ ^Merge\  || "$FIRST_LINE" =~ ^Revert\  ]]; then
  exit 0
fi
PATTERN='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|release)(\([a-zA-Z0-9_,./-]+\))?!?: .+'
if ! [[ "$FIRST_LINE" =~ $PATTERN ]]; then
  echo "[commit-msg] Commit 标题需符合 Conventional Commits 规范：" >&2
  echo "  示例: feat(sync): 支持分片增量同步 (#81)" >&2
  echo "  当前: $FIRST_LINE" >&2
  exit 1
fi
EOF
chmod +x "$HOOKS_DIR/commit-msg"

echo "Installed pre-commit and commit-msg hooks in $HOOKS_DIR"
