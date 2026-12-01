#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="${REPO_ROOT}/hooks/pre-push-branch-guard.sh"

pass=0
fail=0

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

# Create a local bare remote + working clone for realistic git tests (100% offline)
remote_repo="${tmp_dir}/remote.git"
work_repo="${tmp_dir}/work"
git init --bare -b main "${remote_repo}" >/dev/null 2>&1
git clone "${remote_repo}" "${work_repo}" >/dev/null 2>&1
git -C "${work_repo}" config user.name "Test Author"
git -C "${work_repo}" config user.email "test@example.com"
git -C "${work_repo}" checkout -b main >/dev/null 2>&1 || true
echo "hello" > "${work_repo}/README.md"
git -C "${work_repo}" add README.md
git -C "${work_repo}" commit -m "init" >/dev/null 2>&1
# Seed remote main before installing hook
git -C "${work_repo}" push -u origin main >/dev/null 2>&1

# Install pre-push hook into local clone
ln -sf "${HOOK}" "${work_repo}/.git/hooks/pre-push"

assert_cmd_rc() {
    local expected="$1"
    local label="$2"
    shift 2
    set +e
    "$@" >/dev/null 2>&1
    local rc=$?
    set -e
    if [ "${rc}" -eq "${expected}" ]; then
        echo "  PASS: ${label}"
        pass=$((pass + 1))
    else
        echo "  FAIL [expected ${expected}, got ${rc}]: ${label}" >&2
        fail=$((fail + 1))
    fi
}

echo "=== test_pre_push_branch_guard ==="

# 1. Real git pre-push hook mode
echo "change" >> "${work_repo}/README.md"
git -C "${work_repo}" add README.md
git -C "${work_repo}" commit -m "commit on main" >/dev/null 2>&1

assert_cmd_rc 1 "git hook blocks direct push to main" \
    env -u ALLOW_PROTECTED_PUSH -u CLAUDECODE git -C "${work_repo}" push origin main

assert_cmd_rc 1 "git hook blocks push to release/v1.0" \
    env -u ALLOW_PROTECTED_PUSH -u CLAUDECODE git -C "${work_repo}" push origin main:release/v1.0

assert_cmd_rc 1 "git hook blocks override when CLAUDECODE=1" \
    env ALLOW_PROTECTED_PUSH=1 CLAUDECODE=1 git -C "${work_repo}" push origin main

# Feature branch push succeeds
git -C "${work_repo}" checkout -b feat/demo >/dev/null 2>&1
assert_cmd_rc 0 "git hook allows push to feat/demo" \
    env -u ALLOW_PROTECTED_PUSH -u CLAUDECODE git -C "${work_repo}" push -u origin feat/demo

# Human emergency override works outside agent env
git -C "${work_repo}" checkout main >/dev/null 2>&1
assert_cmd_rc 0 "git hook allows human ALLOW_PROTECTED_PUSH=1 outside agent session" \
    env -u CLAUDECODE -u CODEX_CI -u AGENT_SESSION -u STRICT_AGENT_GUARD ALLOW_PROTECTED_PUSH=1 \
    git -C "${work_repo}" push origin main

# Deleting protected branch blocked
assert_cmd_rc 1 "git hook blocks deleting protected branch main" \
    env -u ALLOW_PROTECTED_PUSH -u CLAUDECODE git -C "${work_repo}" push origin :main

# 2. Command inspection mode (--cmd)
assert_cmd_rc 2 "cmd mode blocks git push origin main" \
    "${HOOK}" --cmd "git push origin main" --cwd "${work_repo}"

assert_cmd_rc 2 "cmd mode blocks git push origin HEAD:main" \
    "${HOOK}" --cmd "git push origin HEAD:main" --cwd "${work_repo}"

assert_cmd_rc 2 "cmd mode blocks git push -f origin master" \
    "${HOOK}" --cmd "git push -f origin master" --cwd "${work_repo}"

assert_cmd_rc 2 "cmd mode blocks git push --no-verify origin feat/x" \
    "${HOOK}" --cmd "git push --no-verify origin feat/x" --cwd "${work_repo}"

assert_cmd_rc 2 "cmd mode blocks implicit bare git push while on main" \
    "${HOOK}" --cmd "git push" --cwd "${work_repo}"

assert_cmd_rc 0 "cmd mode allows git push -u origin feat/login" \
    "${HOOK}" --cmd "git push -u origin feat/login" --cwd "${work_repo}"

assert_cmd_rc 0 "cmd mode allows git push -n (--dry-run) origin feat/login" \
    "${HOOK}" --cmd "git push -n origin feat/login" --cwd "${work_repo}"

# Switch work_repo to feat/demo so bare git push is allowed
git -C "${work_repo}" checkout feat/demo >/dev/null 2>&1
assert_cmd_rc 0 "cmd mode allows implicit bare git push on feature branch" \
    "${HOOK}" --cmd "git push" --cwd "${work_repo}"

# 3. Claude PreToolUse JSON mode
set +e
printf '{"tool_name":"Bash","tool_input":{"command":"git push origin release/v2.0"}}\n' \
    | "${HOOK}" --claude-hook --cwd "${work_repo}" >/dev/null 2>&1
rc_c_block=$?
printf '{"tool_name":"Bash","tool_input":{"command":"git push -u origin fix/typo"}}\n' \
    | "${HOOK}" --claude-hook --cwd "${work_repo}" >/dev/null 2>&1
rc_c_allow=$?
set -e
if [ "${rc_c_block}" -eq 2 ] && [ "${rc_c_allow}" -eq 0 ]; then
    echo "  PASS: claude-hook blocks release/* push and allows feature push"
    pass=$((pass + 1))
else
    echo "  FAIL: claude-hook block=${rc_c_block} allow=${rc_c_allow}" >&2
    fail=$((fail + 1))
fi

echo "Summary: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
