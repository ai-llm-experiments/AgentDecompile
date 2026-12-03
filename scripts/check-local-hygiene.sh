#!/usr/bin/env bash
# Local repository hygiene gate (tracked files + outgoing commits).
# Blocks accidental pushes containing local machine paths, personal emails,
# internal/Tailscale IPs, or local agent state artifacts.
#
# Usage:
#   scripts/check-local-hygiene.sh                  # Scan tracked files + HEAD
#   scripts/check-local-hygiene.sh --pre-push       # Pre-push hook (reads stdin refs)
#   scripts/check-local-hygiene.sh --install-hook   # Install .git/hooks/pre-push
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ "${1:-}" = "--install-hook" ]; then
  GIT_COMMON_DIR="$(git rev-parse --git-common-dir)"
  HOOK_PATH="$GIT_COMMON_DIR/hooks/pre-push"
  if [ -e "$HOOK_PATH" ]; then
    echo "Pre-push hook already exists at $HOOK_PATH; leaving untouched."
    exit 0
  fi
  mkdir -p "$(dirname "$HOOK_PATH")"
  cat > "$HOOK_PATH" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"
if [ -x "$ROOT/scripts/check-local-hygiene.sh" ]; then
  exec "$ROOT/scripts/check-local-hygiene.sh" --pre-push
fi
HOOK
  chmod +x "$HOOK_PATH"
  echo "Installed pre-push hygiene hook at $HOOK_PATH"
  exit 0
fi

MODE="tree"
if [ "${1:-}" = "--pre-push" ]; then
  MODE="pre-push"
fi

# Build sensitive patterns dynamically so this file stays safe to scan.
P_USER="brunner""56"
P_DRIVE1="My""Book"
P_DRIVE2="NVMe""1TB"
P_PC="Wizard""-PC"
P_CHAT="boden""_wizard""_chat_context"
P_WIN="C:[\\\\/]Users[\\\\/]bo""den"
P_HOME="/home/${P_USER}|/run/media/${P_USER}|/Users/""boden"
P_GMAIL="(halomastar|boden\\.crouch)@gmail\\.com"
P_HOST="biodecompwarehouse\\.beataposta""pita\\.bolabaden\\.org"
P_IPS="\\b(170\\.9\\.241\\.140|149\\.130\\.219\\.117|100\\.111\\.132\\.16|100\\.94\\.174\\.206)\\b"

CONTENT_REGEX="(${P_HOME}|${P_USER}|${P_DRIVE1}|${P_DRIVE2}|${P_PC}|${P_CHAT}|${P_WIN}|${P_GMAIL}|${P_HOST}|${P_IPS})"
FORBIDDEN_PATHS_REGEX='^(\.cursor/hooks/state/|\.tmp-debug-resource/|\.tmp-get-function-verify/|ralphy-spec/state\.db$|memory/HANDOFF\.md$|\.github/FUNDING\.yml$|\.codex/config\.toml$)'

FAIL=0

# 1. Check tracked paths
while IFS= read -r path; do
  if [[ "$path" =~ $FORBIDDEN_PATHS_REGEX ]]; then
    echo "HYGIENE ERROR: forbidden local/state path tracked: $path" >&2
    FAIL=1
  fi
done < <(git ls-files)

# 2. Check tracked file contents (skip binary files)
if git grep -I -n -i -E "$CONTENT_REGEX" -- . ':!scripts/check-local-hygiene.sh' >/dev/null 2>&1; then
  echo "HYGIENE ERROR: sensitive local path/email/IP pattern detected in tracked files:" >&2
  git grep -I -n -i -E "$CONTENT_REGEX" -- . ':!scripts/check-local-hygiene.sh' | head -n 20 >&2
  FAIL=1
fi

# 3. Check commit metadata/messages
check_commit_range() {
  local log_out
  log_out="$(git log "$@" --format="%H %an <%ae> %cn <%ce> %B")"
  if printf '%s\n' "$log_out" | grep -i -E "$CONTENT_REGEX" >/dev/null 2>&1; then
    echo "HYGIENE ERROR: sensitive pattern found in commit headers/messages ($*)" >&2
    FAIL=1
  fi
}

if [ "$MODE" = "pre-push" ]; then
  ZERO="0000000000000000000000000000000000000000"
  while read -r local_ref local_sha remote_ref remote_sha; do
    [ -z "${local_sha:-}" ] && continue
    [ "$local_sha" = "$ZERO" ] && continue
    if [ "$remote_sha" = "$ZERO" ]; then
      check_commit_range "$local_sha" --not --remotes
    else
      check_commit_range "${remote_sha}..${local_sha}"
    fi
  done
else
  check_commit_range -n 20 HEAD
fi

exit "$FAIL"
