#!/usr/bin/env bash
# Portable, idempotent installer for agent-harness-kit.
# - Installs the 4 safety hooks into "${TARGET_HOME}/.local/share/agent-harness-kit/hooks/"
# - Optionally installs starter CLAUDE.md / AGENTS.md templates without overwriting
#   existing personal rules (unless --force-rules is passed; always backs up first)
# - Never touches auth files, API keys, settings.json, or config.toml

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

TARGET_HOME="${HOME}"
TARGETS="all"
DRY_RUN=0
FORCE_RULES=0
CHECK_ONLY=0
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"

usage() {
    cat <<'EOF'
Usage: ./adapters/install.sh [OPTIONS]

Options:
  --target <list>   Comma-separated targets: all, hooks, claude, codex (default: all)
  --home <dir>      Target home directory (default: $HOME)
  --dry-run         Print planned operations without modifying the filesystem
  --force-rules     Back up and replace existing CLAUDE.md / AGENTS.md with starter templates
  --check           Run offline self-check against installed hooks and repo files
  -h, --help        Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --target)
            [ "$#" -ge 2 ] || { echo "Error: --target requires a value" >&2; exit 2; }
            TARGETS="$2"
            shift 2
            ;;
        --home)
            [ "$#" -ge 2 ] || { echo "Error: --home requires a value" >&2; exit 2; }
            TARGET_HOME="$2"
            shift 2
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --force-rules)
            FORCE_RULES=1
            shift
            ;;
        --check|--self-check)
            CHECK_ONLY=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

HOOKS_DEST="${TARGET_HOME}/.local/share/agent-harness-kit/hooks"
HOOK_FILES=(
    "guard-fake-success.sh"
    "bash-cjk-var-guard.py"
    "pre-push-branch-guard.sh"
    "kit-edit-atomic.sh"
)

run_cmd() {
    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '[dry-run]'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

backup_if_exists() {
    local dst="$1"
    if [ -e "${dst}" ] || [ -L "${dst}" ]; then
        local bak="${dst}.bak.${TIMESTAMP}"
        echo "Backup: ${dst} -> ${bak}"
        run_cmd mv "${dst}" "${bak}"
    fi
}

install_hooks() {
    echo "Installing safety hooks -> ${HOOKS_DEST}"
    run_cmd mkdir -p "${HOOKS_DEST}"
    local hook
    for hook in "${HOOK_FILES[@]}"; do
        local src="${REPO_ROOT}/hooks/${hook}"
        local dst="${HOOKS_DEST}/${hook}"
        if [ ! -f "${src}" ]; then
            echo "Error: missing source hook ${src}" >&2
            exit 1
        fi
        run_cmd ln -sfn "${src}" "${dst}"
        if [ "${DRY_RUN}" -eq 0 ]; then
            chmod +x "${src}"
        fi
        echo "  Linked ${dst} -> ${src}"
    done
}

install_rule_template() {
    local label="$1"
    local src="$2"
    local dst="$3"
    local dst_dir
    dst_dir="$(dirname "${dst}")"

    run_cmd mkdir -p "${dst_dir}"
    if [ -e "${dst}" ] || [ -L "${dst}" ]; then
        if [ "${FORCE_RULES}" -eq 1 ]; then
            backup_if_exists "${dst}"
            run_cmd cp "${src}" "${dst}"
            echo "  [${label}] Replaced ${dst} (backup created)"
        else
            echo "  [${label}] Kept existing ${dst} (pass --force-rules to back up and replace)"
        fi
    else
        run_cmd cp "${src}" "${dst}"
        echo "  [${label}] Installed starter template -> ${dst}"
    fi
}

install_claude() {
    echo "Configuring Claude Code adapter under ${TARGET_HOME}/.claude"
    install_rule_template "claude" \
        "${REPO_ROOT}/adapters/claude/CLAUDE.md" \
        "${TARGET_HOME}/.claude/CLAUDE.md"
    echo "  [claude] Hook wiring reference: ${REPO_ROOT}/adapters/claude/settings.hooks.example.json"
    echo "  [claude] Existing settings.json was NOT modified."
}

install_codex() {
    echo "Configuring Codex adapter under ${TARGET_HOME}/.codex"
    install_rule_template "codex" \
        "${REPO_ROOT}/adapters/codex/AGENTS.md" \
        "${TARGET_HOME}/.codex/AGENTS.md"
    echo "  [codex] Config reference: ${REPO_ROOT}/adapters/codex/config.example.toml"
    echo "  [codex] Existing config.toml was NOT modified."
}

run_self_check() {
    echo "Running offline self-check (home: ${TARGET_HOME})..."
    local failures=0
    local hook

    for hook in "${HOOK_FILES[@]}"; do
        local src="${REPO_ROOT}/hooks/${hook}"
        local installed="${HOOKS_DEST}/${hook}"

        if [ ! -f "${src}" ]; then
            echo "FAIL: missing repo hook ${src}" >&2
            failures=$((failures + 1))
            continue
        fi
        if [ ! -x "${src}" ]; then
            echo "FAIL: repo hook not executable: ${src}" >&2
            failures=$((failures + 1))
        fi

        case "${hook}" in
            *.sh)
                if ! bash -n "${src}"; then
                    echo "FAIL: bash syntax check failed for ${src}" >&2
                    failures=$((failures + 1))
                fi
                ;;
            *.py)
                if ! python3 -B - "${src}" <<'PY'
import os, py_compile, sys, tempfile
fd, tmp = tempfile.mkstemp(suffix=".pyc")
os.close(fd)
try:
    py_compile.compile(sys.argv[1], cfile=tmp, doraise=True)
finally:
    if os.path.exists(tmp):
        os.unlink(tmp)
PY
                then
                    echo "FAIL: python syntax check failed for ${src}" >&2
                    failures=$((failures + 1))
                fi
                ;;
        esac

        if [ -L "${installed}" ] || [ -f "${installed}" ]; then
            if [ ! -x "${installed}" ]; then
                echo "FAIL: installed hook not executable: ${installed}" >&2
                failures=$((failures + 1))
            else
                echo "  OK installed: ${installed}"
            fi
        else
            echo "  WARN not yet installed under ${HOOKS_DEST}: ${hook}"
        fi
    done

    if ! bash -n "${REPO_ROOT}/adapters/install.sh"; then
        echo "FAIL: install.sh syntax check failed" >&2
        failures=$((failures + 1))
    fi

    if [ "${failures}" -ne 0 ]; then
        echo "Self-check FAILED (${failures} issue(s))." >&2
        exit 1
    fi
    echo "Self-check PASSED."
}

if [ "${CHECK_ONLY}" -eq 1 ]; then
    run_self_check
    exit 0
fi

want_hooks=0
want_claude=0
want_codex=0

IFS=',' read -r -a target_list <<< "${TARGETS}"
for t in "${target_list[@]}"; do
    case "${t}" in
        all)
            want_hooks=1
            want_claude=1
            want_codex=1
            ;;
        hooks)
            want_hooks=1
            ;;
        claude)
            want_hooks=1
            want_claude=1
            ;;
        codex)
            want_hooks=1
            want_codex=1
            ;;
        *)
            echo "Error: unknown target '${t}' (expected: all, hooks, claude, codex)" >&2
            exit 2
            ;;
    esac
done

[ "${want_hooks}" -eq 1 ] && install_hooks
[ "${want_claude}" -eq 1 ] && install_claude
[ "${want_codex}" -eq 1 ] && install_codex

echo ""
if [ "${DRY_RUN}" -eq 1 ]; then
    echo "Dry run complete. No files were changed."
else
    echo "Install complete. Run './adapters/install.sh --home ${TARGET_HOME} --check' to verify."
fi
