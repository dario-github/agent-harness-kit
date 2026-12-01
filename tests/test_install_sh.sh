#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALLER="${REPO_ROOT}/adapters/install.sh"

pass=0
fail=0

tmp_home="$(mktemp -d)"
trap 'rm -rf "${tmp_home}"' EXIT

ok() {
    echo "  PASS: $1"
    pass=$((pass + 1))
}

err() {
    echo "  FAIL: $1" >&2
    fail=$((fail + 1))
}

echo "=== test_install_sh ==="

# 1. --dry-run creates nothing
"${INSTALLER}" --home "${tmp_home}" --dry-run >/dev/null
if [ ! -e "${tmp_home}/.local" ] && [ ! -e "${tmp_home}/.claude" ] && [ ! -e "${tmp_home}/.codex" ]; then
    ok "--dry-run leaves target home untouched"
else
    err "--dry-run unexpectedly created files"
fi

# 2. Fresh install links all 4 hooks and installs CLAUDE.md + AGENTS.md
"${INSTALLER}" --home "${tmp_home}" --target all >/dev/null
if [ -L "${tmp_home}/.local/share/agent-harness-kit/hooks/guard-fake-success.sh" ] \
    && [ -L "${tmp_home}/.local/share/agent-harness-kit/hooks/bash-cjk-var-guard.py" ] \
    && [ -L "${tmp_home}/.local/share/agent-harness-kit/hooks/pre-push-branch-guard.sh" ] \
    && [ -L "${tmp_home}/.local/share/agent-harness-kit/hooks/kit-edit-atomic.sh" ] \
    && [ -f "${tmp_home}/.claude/CLAUDE.md" ] \
    && [ -f "${tmp_home}/.codex/AGENTS.md" ] \
    && [ ! -e "${tmp_home}/.claude/settings.json" ] \
    && [ ! -e "${tmp_home}/.codex/config.toml" ]; then
    ok "fresh install links all 4 hooks, copies rule templates, leaves settings/config untouched"
else
    err "fresh install missing expected targets or touched settings/config"
fi

# 3. Existing personal rules preserved by default
printf '# My Custom Rules\n' > "${tmp_home}/.claude/CLAUDE.md"
"${INSTALLER}" --home "${tmp_home}" --target claude >/dev/null
if grep -q 'My Custom Rules' "${tmp_home}/.claude/CLAUDE.md"; then
    ok "preserves existing personal CLAUDE.md without --force-rules"
else
    err "overwrote personal CLAUDE.md without --force-rules"
fi

# 4. --force-rules backs up existing file before replacing
"${INSTALLER}" --home "${tmp_home}" --target claude --force-rules >/dev/null
bak_count="$(find "${tmp_home}/.claude" -name 'CLAUDE.md.bak.*' | wc -l | tr -d ' ')"
if [ "${bak_count}" -ge 1 ] && grep -q 'Global Claude Code Instructions' "${tmp_home}/.claude/CLAUDE.md"; then
    ok "--force-rules creates timestamped backup and installs template"
else
    err "--force-rules backup/replace check failed (bak_count=${bak_count})"
fi

# 5. Offline --check passes
if "${INSTALLER}" --home "${tmp_home}" --check >/dev/null; then
    ok "--check self-check passes on installed home"
else
    err "--check failed"
fi

echo "Summary: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
