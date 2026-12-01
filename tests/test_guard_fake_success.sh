#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="${REPO_ROOT}/hooks/guard-fake-success.sh"

pass=0
fail=0

assert_block() {
    local label="$1"
    local cmd="$2"
    set +e
    "${HOOK}" --cmd "${cmd}" >/dev/null 2>&1
    local rc=$?
    set -e
    if [ "${rc}" -eq 2 ]; then
        echo "  PASS [block]: ${label}"
        pass=$((pass + 1))
    else
        echo "  FAIL [expected block=2, got ${rc}]: ${label} (${cmd})" >&2
        fail=$((fail + 1))
    fi
}

assert_allow() {
    local label="$1"
    local cmd="$2"
    set +e
    "${HOOK}" --cmd "${cmd}" >/dev/null 2>&1
    local rc=$?
    set -e
    if [ "${rc}" -eq 0 ]; then
        echo "  PASS [allow]: ${label}"
        pass=$((pass + 1))
    else
        echo "  FAIL [expected allow=0, got ${rc}]: ${label} (${cmd})" >&2
        fail=$((fail + 1))
    fi
}

echo "=== test_guard_fake_success ==="

# Should BLOCK (exit 2)
assert_block "pytest piped to tail before && git commit" \
    "pytest tests/ | tail -n 20 && git commit -m 'ok'"
assert_block "arbitrary script piped to tee before &&" \
    "./run-checks.sh | tee check.log && ./deploy.sh"
assert_block "npm test piped to head without pipefail" \
    "npm test | head -n 40"
assert_block "cargo test piped to sed without pipefail" \
    "cargo test | sed -n '1,20p'"
assert_block "python3 -m pytest piped to awk" \
    "python3 -m pytest -q | awk '{print \$1}'"
assert_block "go test piped to tail" \
    "go test ./... | tail -n 30"
assert_block "swallowed failure via || true before && git push" \
    "(pytest || true) && git push origin feat/demo"
assert_block "unconditional semicolon between npm run build and git commit" \
    "npm run build; git commit -am 'ship'"

# Should ALLOW (exit 0)
assert_allow "pipefail enabled before pipe &&" \
    "set -o pipefail; pytest tests/ | tail -n 20 && git commit -m 'ok'"
assert_allow "set -euo pipefail before pipe" \
    "set -euo pipefail; npm test | tee test.log"
assert_allow "redirect to log file then tail" \
    "pytest tests/ > /tmp/test.log 2>&1 && tail -n 20 /tmp/test.log"
assert_allow "plain pytest && git commit" \
    "pytest tests/ && git commit -m 'verified'"
assert_allow "read-only ls | head" \
    "ls -la | head -n 20"
assert_allow "git log | tail" \
    "git log --oneline | tail -n 10"
assert_allow "quoted commit message mentioning pipe &&" \
    "git commit -m 'fix guard for pytest | tail && git commit'"
assert_allow "echo string mentioning pipe" \
    "echo \"npm test | head -n 20 && git push\""

# Claude PreToolUse JSON mode
set +e
printf '{"tool_name":"Bash","tool_input":{"command":"pytest | tail -n 5 && git commit -m ok"}}\n' \
    | "${HOOK}" --claude-hook >/dev/null 2>&1
rc_claude_block=$?
printf '{"tool_name":"Bash","tool_input":{"command":"set -o pipefail; pytest | tail -n 5"}}\n' \
    | "${HOOK}" --claude-hook >/dev/null 2>&1
rc_claude_allow=$?
set -e

if [ "${rc_claude_block}" -eq 2 ] && [ "${rc_claude_allow}" -eq 0 ]; then
    echo "  PASS [claude-hook]: blocks unsafe JSON payload and allows safe JSON payload"
    pass=$((pass + 1))
else
    echo "  FAIL [claude-hook]: block=${rc_claude_block} allow=${rc_claude_allow}" >&2
    fail=$((fail + 1))
fi

# File mode (-f)
tmp_script="$(mktemp)"
trap 'rm -f "${tmp_script}"' EXIT
printf '#!/usr/bin/env bash\nnpm test | tail -n 10 && git push origin dev\n' > "${tmp_script}"
set +e
"${HOOK}" -f "${tmp_script}" >/dev/null 2>&1
rc_file=$?
set -e
if [ "${rc_file}" -eq 2 ]; then
    echo "  PASS [file]: detects violation inside script file"
    pass=$((pass + 1))
else
    echo "  FAIL [file]: expected 2, got ${rc_file}" >&2
    fail=$((fail + 1))
fi

echo "Summary: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
