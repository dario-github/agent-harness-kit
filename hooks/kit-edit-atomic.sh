#!/usr/bin/env bash
# kit-edit-atomic.sh
# Safely updates a live script or config file:
#   1. Acquires a portable mkdir-based advisory lock (<target>.edit.lock)
#   2. Stages new content into a temp file in the target's directory (same mount)
#   3. Runs automatic syntax validation (bash / zsh / python / node / json)
#   4. Runs an optional smoke test command before touching the live target
#   5. Optionally saves a timestamped backup and atomically replaces via mv(1)
#
# Usage:
#   kit-edit-atomic.sh [OPTIONS] <target-file> <candidate-file | ->
#
# Options:
#   --smoke "<cmd>"       Run smoke check before swap (exports CANDIDATE_FILE, TARGET_FILE;
#                         replaces {candidate} placeholder if present)
#   --backup-dir <dir>    Save pre-edit copy of target into <dir>
#   --no-syntax-check     Skip automatic syntax check
#   --dry-run             Validate syntax & smoke test without modifying target
#   --lock-timeout <sec>  Max seconds to wait for advisory lock (default: 10)
#   -h, --help            Show help

set -euo pipefail

SMOKE_CMD=""
BACKUP_DIR=""
NO_SYNTAX_CHECK=0
DRY_RUN=0
LOCK_TIMEOUT=10

usage() {
    cat <<'EOF'
Usage: kit-edit-atomic.sh [OPTIONS] <target-file> <candidate-file | ->

Options:
  --smoke "<cmd>"       Run smoke check against staged candidate before swap
  --backup-dir <dir>    Save timestamped backup of previous target into <dir>
  --no-syntax-check     Skip automatic syntax check
  --dry-run             Validate candidate without replacing target
  --lock-timeout <sec>  Seconds to wait for lock (default: 10)
  -h, --help            Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --smoke)
            [ "$#" -ge 2 ] || { echo "Error: --smoke requires a command" >&2; exit 1; }
            SMOKE_CMD="$2"
            shift 2
            ;;
        --backup-dir)
            [ "$#" -ge 2 ] || { echo "Error: --backup-dir requires a directory" >&2; exit 1; }
            BACKUP_DIR="$2"
            shift 2
            ;;
        --no-syntax-check)
            NO_SYNTAX_CHECK=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --lock-timeout)
            [ "$#" -ge 2 ] || { echo "Error: --lock-timeout requires an integer" >&2; exit 1; }
            LOCK_TIMEOUT="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "Error: unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
        *)
            break
            ;;
    esac
done

if [ "$#" -ne 2 ]; then
    echo "Error: expected <target-file> and <candidate-file | ->" >&2
    usage >&2
    exit 1
fi

TARGET="$1"
SOURCE="$2"

TARGET_DIR="$(dirname "${TARGET}")"
TARGET_BASE="$(basename "${TARGET}")"

if [ ! -d "${TARGET_DIR}" ]; then
    echo "Error: target directory does not exist: ${TARGET_DIR}" >&2
    exit 1
fi

if [ "${SOURCE}" != "-" ] && [ ! -f "${SOURCE}" ]; then
    echo "Error: candidate source file not found: ${SOURCE}" >&2
    exit 1
fi

LOCK_DIR="${TARGET_DIR}/.${TARGET_BASE}.edit.lock"
STAGED=""
PY_TMP=""
LOCK_HELD=0

cleanup() {
    [ -n "${STAGED}" ] && [ -e "${STAGED}" ] && rm -f "${STAGED}" || true
    [ -n "${PY_TMP}" ] && [ -e "${PY_TMP}" ] && rm -f "${PY_TMP}" || true
    if [ "${LOCK_HELD}" -eq 1 ] && [ -d "${LOCK_DIR}" ]; then
        rm -rf "${LOCK_DIR}" || true
    fi
}
trap cleanup EXIT INT TERM

acquire_lock() {
    local waited=0
    while ! mkdir "${LOCK_DIR}" 2>/dev/null; do
        # Check for stale lock from a dead process
        if [ -f "${LOCK_DIR}/pid" ]; then
            local holder_pid
            holder_pid="$(cat "${LOCK_DIR}/pid" 2>/dev/null || true)"
            if [ -n "${holder_pid}" ] && ! kill -0 "${holder_pid}" 2>/dev/null; then
                rm -rf "${LOCK_DIR}" 2>/dev/null || true
                continue
            fi
        fi
        if [ "${waited}" -ge "${LOCK_TIMEOUT}" ]; then
            echo "[kit-edit-atomic] Error: timed out waiting for lock ${LOCK_DIR}" >&2
            exit 1
        fi
        sleep 0.2
        waited=$((waited + 1))
    done
    printf '%s\n' "$$" > "${LOCK_DIR}/pid"
    LOCK_HELD=1
}

get_mode() {
    local path="$1"
    if stat -f '%Lp' "${path}" >/dev/null 2>&1; then
        stat -f '%Lp' "${path}"
    else
        stat -c '%a' "${path}"
    fi
}

detect_kind() {
    local name="$1"
    local file="$2"
    case "${name}" in
        *.sh|*.bash) echo "bash"; return 0 ;;
        *.zsh)       echo "zsh"; return 0 ;;
        *.py)        echo "python"; return 0 ;;
        *.js|*.mjs|*.cjs) echo "node"; return 0 ;;
        *.json)      echo "json"; return 0 ;;
    esac

    local first_line=""
    IFS= read -r first_line < "${file}" || true
    case "${first_line}" in
        "#!"*bash*|"#!"*"/sh"|"#!"*" sh") echo "bash" ;;
        "#!"*zsh*)    echo "zsh" ;;
        "#!"*python*) echo "python" ;;
        "#!"*node*)   echo "node" ;;
        *)            echo "unknown" ;;
    esac
}

run_syntax_check() {
    local kind="$1"
    local file="$2"

    case "${kind}" in
        bash)
            bash -n "${file}"
            ;;
        zsh)
            if command -v zsh >/dev/null 2>&1; then
                zsh -n "${file}"
            else
                bash -n "${file}"
            fi
            ;;
        python)
            PY_TMP="$(mktemp "${TMPDIR:-/tmp}/kit-edit-pyc.XXXXXX")"
            python3 -B - "${file}" "${PY_TMP}" <<'PY'
import py_compile
import sys

py_compile.compile(sys.argv[1], cfile=sys.argv[2], doraise=True)
PY
            ;;
        node)
            if command -v node >/dev/null 2>&1; then
                node --check "${file}"
            fi
            ;;
        json)
            python3 -m json.tool "${file}" >/dev/null
            ;;
        unknown)
            return 0
            ;;
    esac
}

acquire_lock

# Stage candidate on the same filesystem so mv is an atomic rename(2)
STAGED="$(mktemp "${TARGET_DIR}/.${TARGET_BASE}.staged.XXXXXX")"
if [ "${SOURCE}" = "-" ]; then
    cat > "${STAGED}"
else
    cat "${SOURCE}" > "${STAGED}"
fi

# Preserve mode from existing target, or executable mode for scripts with shebang
if [ -e "${TARGET}" ]; then
    orig_mode="$(get_mode "${TARGET}")"
    chmod "${orig_mode}" "${STAGED}"
else
    first_line=""
    IFS= read -r first_line < "${STAGED}" || true
    case "${first_line}" in
        "#!"*) chmod 0755 "${STAGED}" ;;
        *)     chmod 0644 "${STAGED}" ;;
    esac
fi

if [ "${NO_SYNTAX_CHECK}" -eq 0 ]; then
    kind="$(detect_kind "${TARGET_BASE}" "${STAGED}")"
    if ! run_syntax_check "${kind}" "${STAGED}"; then
        echo "[kit-edit-atomic] ABORTED: syntax check (${kind}) failed; '${TARGET}' was not modified." >&2
        exit 2
    fi
fi

if [ -n "${SMOKE_CMD}" ]; then
    expanded_smoke="${SMOKE_CMD//\{candidate\}/${STAGED}}"
    if ! CANDIDATE_FILE="${STAGED}" TARGET_FILE="${TARGET}" bash -c "${expanded_smoke}"; then
        echo "[kit-edit-atomic] ABORTED: smoke check failed; '${TARGET}' was not modified." >&2
        exit 2
    fi
fi

if [ "${DRY_RUN}" -eq 1 ]; then
    echo "[kit-edit-atomic] DRY-RUN PASS: '${TARGET}' validated and left untouched."
    exit 0
fi

if [ -n "${BACKUP_DIR}" ] && [ -e "${TARGET}" ]; then
    mkdir -p "${BACKUP_DIR}"
    ts="$(date +%Y%m%d-%H%M%S)"
    cp -p "${TARGET}" "${BACKUP_DIR}/${TARGET_BASE}.bak.${ts}"
fi

# Atomic swap on the same mount
mv -f "${STAGED}" "${TARGET}"
STAGED=""
echo "[kit-edit-atomic] Updated '${TARGET}' atomically."
