#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="${REPO_ROOT}/hooks/kit-edit-atomic.sh"

pass=0
fail=0

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

ok() {
    echo "  PASS: $1"
    pass=$((pass + 1))
}

err() {
    echo "  FAIL: $1" >&2
    fail=$((fail + 1))
}

get_inode() {
    if stat -f '%i' "$1" >/dev/null 2>&1; then
        stat -f '%i' "$1"
    else
        stat -c '%i' "$1"
    fi
}

echo "=== test_kit_edit_atomic ==="

# 1. Valid bash update swaps inode atomically and preserves +x mode
target_sh="${tmp_dir}/worker.sh"
cat > "${target_sh}" <<'EOF'
#!/usr/bin/env bash
echo "v1"
EOF
chmod 0755 "${target_sh}"
old_inode="$(get_inode "${target_sh}")"

cand_ok="${tmp_dir}/worker_v2.sh"
cat > "${cand_ok}" <<'EOF'
#!/usr/bin/env bash
echo "v2"
EOF

"${TOOL}" --backup-dir "${tmp_dir}/backups" --smoke 'bash "$CANDIDATE_FILE" | grep -q "^v2$"' "${target_sh}" "${cand_ok}" >/dev/null
new_inode="$(get_inode "${target_sh}")"
out="$("${target_sh}")"
backup_count="$(find "${tmp_dir}/backups" -name 'worker.sh.bak.*' | wc -l | tr -d ' ')"

if [ "${out}" = "v2" ] && [ "${old_inode}" != "${new_inode}" ] && [ -x "${target_sh}" ] && [ "${backup_count}" -eq 1 ]; then
    ok "atomic bash update swaps inode, preserves +x, runs smoke, and writes backup"
else
    err "bash update check failed (out=${out}, old=${old_inode}, new=${new_inode}, backups=${backup_count})"
fi

# 2. Broken bash syntax aborts without touching target
cand_bad_sh="${tmp_dir}/worker_bad.sh"
printf '#!/usr/bin/env bash\nif [ 1 -eq 1 ]; then\n  echo "missing fi"\n' > "${cand_bad_sh}"
set +e
"${TOOL}" "${target_sh}" "${cand_bad_sh}" >/dev/null 2>&1
rc_bad_sh=$?
set -e
if [ "${rc_bad_sh}" -eq 2 ] && [ "$("${target_sh}")" = "v2" ]; then
    ok "broken bash syntax exits 2 and leaves target untouched"
else
    err "broken bash syntax check failed (rc=${rc_bad_sh})"
fi

# 3. Smoke test failure aborts without touching target
cand_bad_smoke="${tmp_dir}/worker_v3.sh"
printf '#!/usr/bin/env bash\necho "v3"\n' > "${cand_bad_smoke}"
set +e
"${TOOL}" --smoke 'bash "$CANDIDATE_FILE" | grep -q "^expected_v99$"' "${target_sh}" "${cand_bad_smoke}" >/dev/null 2>&1
rc_bad_smoke=$?
set -e
if [ "${rc_bad_smoke}" -eq 2 ] && [ "$("${target_sh}")" = "v2" ]; then
    ok "failed smoke test exits 2 and preserves original script"
else
    err "failed smoke test check failed (rc=${rc_bad_smoke})"
fi

# 4. Python syntax validation rejects broken .py and leaves no __pycache__
target_py="${tmp_dir}/job.py"
printf 'print("ok")\n' > "${target_py}"
cand_bad_py="${tmp_dir}/job_bad.py"
printf 'def broken(:\n    pass\n' > "${cand_bad_py}"
set +e
"${TOOL}" "${target_py}" "${cand_bad_py}" >/dev/null 2>&1
rc_bad_py=$?
set -e
if [ "${rc_bad_py}" -eq 2 ] && [ ! -d "${tmp_dir}/__pycache__" ] && grep -q 'print("ok")' "${target_py}"; then
    ok "broken python script rejected cleanly with no stray __pycache__"
else
    err "broken python check failed (rc=${rc_bad_py})"
fi

# 5. Stdin mode + dry-run mode
printf '#!/usr/bin/env bash\necho "v4-dry"\n' | "${TOOL}" --dry-run "${target_sh}" - >/dev/null
if [ "$("${target_sh}")" = "v2" ]; then
    ok "stdin + --dry-run validates without mutating target"
else
    err "--dry-run modified target"
fi

# 6. JSON validation rejects invalid JSON and accepts valid JSON
target_json="${tmp_dir}/config.json"
printf '{"ok": true}\n' > "${target_json}"
set +e
printf '{invalid json\n' | "${TOOL}" "${target_json}" - >/dev/null 2>&1
rc_bad_json=$?
set -e
printf '{"ok": true, "version": 2}\n' | "${TOOL}" "${target_json}" - >/dev/null
if [ "${rc_bad_json}" -eq 2 ] && grep -q '"version": 2' "${target_json}"; then
    ok "JSON syntax check blocks invalid JSON and swaps valid JSON"
else
    err "JSON validation check failed (rc_bad_json=${rc_bad_json})"
fi

# 7. Stale lock recovery (dead PID inside lock dir)
stale_lock="${tmp_dir}/.worker.sh.edit.lock"
mkdir -p "${stale_lock}"
echo "999999" > "${stale_lock}/pid"
printf '#!/usr/bin/env bash\necho "v5-recovered"\n' | "${TOOL}" "${target_sh}" - >/dev/null
if [ "$("${target_sh}")" = "v5-recovered" ] && [ ! -d "${stale_lock}" ]; then
    ok "recovers cleanly from stale dead-PID lock directory"
else
    err "stale lock recovery failed"
fi

echo "Summary: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
