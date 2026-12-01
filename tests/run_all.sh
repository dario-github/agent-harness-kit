#!/usr/bin/env bash
# Offline test runner for agent-harness-kit (zero network / API calls).

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Running agent-harness-kit offline test suite..."
echo ""

bash "${TESTS_DIR}/test_guard_fake_success.sh"
echo ""
python3 "${TESTS_DIR}/test_bash_cjk_var_guard.py"
echo ""
bash "${TESTS_DIR}/test_pre_push_branch_guard.sh"
echo ""
bash "${TESTS_DIR}/test_kit_edit_atomic.sh"
echo ""
bash "${TESTS_DIR}/test_install_sh.sh"
echo ""
echo "ALL AGENT-HARNESS-KIT OFFLINE TESTS PASSED."
