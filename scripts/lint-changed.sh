#!/usr/bin/env bash
# Incremental quality check for staged or modified files across iOS / Android / Rust / Flutter.
# Usage:
#   scripts/lint-changed.sh            # check git staged files (for pre-commit)
#   scripts/lint-changed.sh --working  # check unstaged + staged modified files
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="/opt/homebrew/share/flutter/bin/cache/dart-sdk/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin:$PATH"

MODE="${1:---staged}"
if [[ "$MODE" == "--working" ]]; then
  DIFF_CMD=(git diff --name-only --diff-filter=ACMR HEAD)
else
  DIFF_CMD=(git diff --cached --name-only --diff-filter=ACMR)
fi

FILES=()
while IFS= read -r line; do
  [[ -n "$line" && -f "$line" ]] && FILES+=("$line")
done < <("${DIFF_CMD[@]}")

if (( ${#FILES[@]} == 0 )); then
  echo "[lint-changed] No changed files to inspect."
  exit 0
fi

# 1. Conflict markers & accidental secrets guard
for f in "${FILES[@]}"; do
  if grep -nE '^(<<<<<<< |=======$|>>>>>>> )' "$f" >/dev/null 2>&1; then
    echo "[lint-changed] ERROR: Merge conflict marker found in $f" >&2
    exit 1
  fi
done

if command -v gitleaks >/dev/null 2>&1 && [[ "$MODE" == "--staged" ]]; then
  gitleaks protect --staged --redact --config .gitleaks.toml
fi

# Bucket files by language
SWIFT_FILES=()
KT_FILES=()
RS_FILES=()
DART_FILES=()
for f in "${FILES[@]}"; do
  case "$f" in
    STV/*.swift|STVTests/*.swift|STVUITests/*.swift) SWIFT_FILES+=("$f") ;;
    android/*.kt) KT_FILES+=("$f") ;;
    desktop/rust/*.rs) RS_FILES+=("$f") ;;
    desktop/lib/*.dart|desktop/test/*.dart) DART_FILES+=("$f") ;;
  esac
done

# 2. Swift checks
if (( ${#SWIFT_FILES[@]} > 0 )); then
  echo "[lint-changed] Checking ${#SWIFT_FILES[@]} Swift file(s)..."
  if command -v swiftlint >/dev/null 2>&1; then
    swiftlint lint --config .swiftlint.yml "${SWIFT_FILES[@]}"
  elif command -v swiftc >/dev/null 2>&1; then
    for sf in "${SWIFT_FILES[@]}"; do
      swiftc -parse "$sf" >/dev/null
    done
  fi
fi

# 3. Kotlin checks
if (( ${#KT_FILES[@]} > 0 )); then
  echo "[lint-changed] Checking ${#KT_FILES[@]} Kotlin file(s)..."
  if command -v detekt >/dev/null 2>&1; then
    INPUT=$(IFS=,; echo "${KT_FILES[*]}")
    detekt --config android/detekt.yml --build-upon-default-config --input "$INPUT"
  fi
fi

# 4. Rust checks
if (( ${#RS_FILES[@]} > 0 )); then
  echo "[lint-changed] Checking ${#RS_FILES[@]} Rust file(s)..."
  if command -v rustfmt >/dev/null 2>&1; then
    rustfmt --edition 2021 --config-path desktop/rust/rustfmt.toml --check "${RS_FILES[@]}"
  fi
fi

# 5. Dart / Flutter syntax & formatting check
if (( ${#DART_FILES[@]} > 0 )); then
  echo "[lint-changed] Checking ${#DART_FILES[@]} Dart file(s)..."
  if command -v dart >/dev/null 2>&1; then
    dart format --output=none "${DART_FILES[@]}" >/dev/null
  fi
fi

echo "[lint-changed] All checks passed."
