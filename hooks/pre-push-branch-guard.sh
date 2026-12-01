#!/usr/bin/env bash
# pre-push-branch-guard.sh
# Blocks direct pushes, deletions, force-pushes, and --no-verify against protected branches.
#
# Modes:
#   1. Git pre-push hook (copy/symlink to .git/hooks/pre-push):
#        pre-push-branch-guard.sh <remote_name> <remote_url>   (reads ref lines on stdin)
#   2. Command / CLI guard:
#        pre-push-branch-guard.sh --cmd "<shell command>" [--cwd <repo_dir>]
#   3. Claude Code PreToolUse hook:
#        pre-push-branch-guard.sh --claude-hook < payload.json
#
# Configuration (env vars):
#   PROTECTED_BRANCHES    Space/comma-separated globs (default: "main master production release/*")
#   ALLOW_PROTECTED_PUSH  Set to "1" for human emergency override (blocked when STRICT_AGENT_GUARD=1
#                         or agent env vars CLAUDECODE / CODEX_CI / AGENT_SESSION are present)
#
# Exit codes:
#   0 = allowed
#   2 = blocked by branch protection policy
#   1 = usage or runtime error

set -euo pipefail

MODE="git-hook"
CMD_ARG=""
CWD_ARG="$(pwd)"
PROTECTED_BRANCHES="${PROTECTED_BRANCHES:-main master production release/*}"

usage() {
    cat <<'EOF'
Usage:
  .git/hooks/pre-push <remote> <url>
  pre-push-branch-guard.sh --cmd "<shell command>" [--cwd <dir>]
  pre-push-branch-guard.sh --claude-hook [--cwd <dir>] < payload.json
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --cmd)
            [ "$#" -ge 2 ] || { echo "Error: --cmd requires an argument" >&2; exit 1; }
            MODE="cmd"
            CMD_ARG="$2"
            shift 2
            ;;
        --claude-hook)
            MODE="claude"
            shift
            ;;
        --cwd)
            [ "$#" -ge 2 ] || { echo "Error: --cwd requires a directory" >&2; exit 1; }
            CWD_ARG="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            # In git pre-push hook mode, git passes <remote> <url> as positional args
            break
            ;;
    esac
done

override_allowed() {
    if [ "${ALLOW_PROTECTED_PUSH:-0}" != "1" ]; then
        return 1
    fi
    if [ "${STRICT_AGENT_GUARD:-0}" = "1" ] \
        || [ -n "${CLAUDECODE:-}" ] \
        || [ -n "${CODEX_CI:-}" ] \
        || [ -n "${AGENT_SESSION:-}" ]; then
        echo "[pre-push-branch-guard] ALLOW_PROTECTED_PUSH=1 is ignored inside an agent session." >&2
        return 1
    fi
    return 0
}

is_protected_branch() {
    local branch="$1"
    # Strip refs/heads/ prefix if present
    branch="${branch#refs/heads/}"
    local normalized
    normalized="$(printf '%s' "${PROTECTED_BRANCHES}" | tr ',' ' ')"
    local pattern
    for pattern in ${normalized}; do
        # shellcheck disable=SC2254
        case "${branch}" in
            ${pattern}) return 0 ;;
        esac
    done
    return 1
}

if [ "${MODE}" = "git-hook" ]; then
    REMOTE_NAME="${1:-origin}"
    ZERO_SHA="0000000000000000000000000000000000000000"
    blocked=0

    while IFS=' ' read -r local_ref local_sha remote_ref remote_sha; do
        [ -z "${remote_ref:-}" ] && continue
        case "${remote_ref}" in
            refs/heads/*)
                target_branch="${remote_ref#refs/heads/}"
                if is_protected_branch "${target_branch}"; then
                    if override_allowed; then
                        echo "[pre-push-branch-guard] Override active for protected branch '${target_branch}' on '${REMOTE_NAME}'." >&2
                        continue
                    fi
                    if [ "${local_sha}" = "${ZERO_SHA}" ]; then
                        echo "[pre-push-branch-guard] BLOCKED: refusing to DELETE protected branch '${target_branch}' on '${REMOTE_NAME}'." >&2
                    else
                        echo "[pre-push-branch-guard] BLOCKED: direct push to protected branch '${target_branch}' on '${REMOTE_NAME}' is forbidden." >&2
                    fi
                    blocked=1
                fi
                ;;
        esac
    done

    if [ "${blocked}" -ne 0 ]; then
        echo "Fix: push to a feature branch and open a pull request instead." >&2
        exit 2
    fi
    exit 0
fi

# Command / Claude PreToolUse inspection mode
export GUARD_MODE="${MODE}"
export GUARD_CMD_ARG="${CMD_ARG}"
export GUARD_CWD="${CWD_ARG}"
export PROTECTED_BRANCHES

PY_SRC="$(cat <<'PY'
import fnmatch
import json
import os
import shlex
import subprocess
import sys


def get_protected_patterns():
    raw = os.environ.get("PROTECTED_BRANCHES", "main master production release/*")
    return [p for p in raw.replace(",", " ").split() if p]


def is_protected(branch: str, patterns: list[str]) -> bool:
    b = branch.strip()
    if b.startswith("+"):
        b = b[1:]
    if b.startswith("refs/heads/"):
        b = b[len("refs/heads/"):]
    return any(fnmatch.fnmatchcase(b, pat) for pat in patterns)


def override_allowed() -> bool:
    if os.environ.get("ALLOW_PROTECTED_PUSH", "0") != "1":
        return False
    if (
        os.environ.get("STRICT_AGENT_GUARD", "0") == "1"
        or os.environ.get("CLAUDECODE")
        or os.environ.get("CODEX_CI")
        or os.environ.get("AGENT_SESSION")
    ):
        return False
    return True


def current_branch(cwd: str) -> str:
    try:
        out = subprocess.check_output(
            ["git", "-C", cwd, "symbolic-ref", "--short", "HEAD"],
            stderr=subprocess.DEVNULL,
            text=True,
        ).strip()
        return out
    except Exception:
        return ""


def split_commands(cmd: str) -> list[list[str]]:
    """Split a shell command string on &&, ||, ;, |, newlines while respecting quotes."""
    lex = shlex.shlex(cmd, posix=True)
    lex.whitespace_split = False
    lex.commenters = "#"
    # Build tokens keeping shell operators distinct
    tokens = []
    # Use a manual quote-aware splitter to keep flags like --force-with-lease=foo intact
    i = 0
    n = len(cmd)
    groups: list[list[str]] = []
    cur_group: list[str] = []
    buf: list[str] = []
    in_word = False

    def flush_word():
        nonlocal buf, in_word
        if in_word:
            cur_group.append("".join(buf))
            buf = []
            in_word = False

    def flush_group():
        flush_word()
        if cur_group:
            groups.append(list(cur_group))
            cur_group.clear()

    while i < n:
        ch = cmd[i]
        if ch == "#" and not in_word:
            while i < n and cmd[i] != "\n":
                i += 1
            continue
        if ch in " \t\r":
            flush_word()
            i += 1
            continue
        if ch == "\n" or ch == ";":
            flush_group()
            i += 1
            continue
        if cmd[i:i + 2] in ("&&", "||", "|&"):
            flush_group()
            i += 2
            continue
        if ch == "|":
            flush_group()
            i += 1
            continue
        if ch == "'":
            in_word = True
            i += 1
            while i < n and cmd[i] != "'":
                buf.append(cmd[i])
                i += 1
            i += 1
            continue
        if ch == '"':
            in_word = True
            i += 1
            while i < n and cmd[i] != '"':
                if cmd[i] == "\\" and i + 1 < n:
                    buf.append(cmd[i + 1])
                    i += 2
                else:
                    buf.append(cmd[i])
                    i += 1
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            in_word = True
            buf.append(cmd[i + 1])
            i += 2
            continue
        in_word = True
        buf.append(ch)
        i += 1

    flush_group()
    return groups


def inspect_git_push(words: list[str], cwd: str, patterns: list[str]) -> list[str]:
    # Strip leading env assignments
    idx = 0
    while idx < len(words) and "=" in words[idx] and not words[idx].startswith("-"):
        idx += 1
    words = words[idx:]
    if not words or os.path.basename(words[0]) != "git":
        return []

    # Parse git global options before subcommand (e.g. git -C /path push ...)
    repo_cwd = cwd
    i = 1
    while i < len(words):
        tok = words[i]
        if tok == "-C" and i + 1 < len(words):
            repo_cwd = os.path.join(repo_cwd, words[i + 1])
            i += 2
            continue
        if tok in ("-c", "--git-dir", "--work-tree") and i + 1 < len(words):
            i += 2
            continue
        if tok.startswith("-"):
            i += 1
            continue
        break

    if i >= len(words) or words[i] != "push":
        return []

    args = words[i + 1:]
    violations: list[str] = []
    positional: list[str] = []
    is_delete = False
    is_force = False
    is_all = False
    is_mirror = False

    j = 0
    while j < len(args):
        tok = args[j]
        if tok == "--":
            positional.extend(args[j + 1:])
            break
        if tok == "--no-verify":
            violations.append("Bypassing hooks with 'git push --no-verify' is forbidden.")
        elif tok in ("-f", "--force", "--force-if-includes") or tok.startswith("--force-with-lease"):
            is_force = True
        elif tok in ("-d", "--delete"):
            is_delete = True
        elif tok == "--all":
            is_all = True
        elif tok == "--mirror":
            is_mirror = True
        elif tok in ("-o", "--push-option", "--repo", "--receive-pack", "--exec") and j + 1 < len(args):
            j += 2
            continue
        elif tok.startswith("-"):
            # Check combined short flags like -fu or -df
            if not tok.startswith("--"):
                if "f" in tok[1:]:
                    is_force = True
                if "d" in tok[1:]:
                    is_delete = True
        else:
            positional.append(tok)
        j += 1

    if is_mirror or is_all:
        violations.append("Bulk push ('--all' / '--mirror') can overwrite protected branches.")
        return violations

    # positional[0] is remote (if present), positional[1:] are refspecs
    refspecs = positional[1:] if len(positional) >= 2 else []

    if not refspecs:
        branch = current_branch(repo_cwd)
        if branch and is_protected(branch, patterns):
            action = "force-push" if is_force else "direct push"
            violations.append(
                f"Implicit {action} while on protected branch '{branch}'."
            )
    else:
        for spec in refspecs:
            force_spec = spec.startswith("+")
            clean = spec[1:] if force_spec else spec
            if ":" in clean:
                src, dst = clean.split(":", 1)
                if not dst:
                    continue
                if is_protected(dst, patterns):
                    if not src:
                        violations.append(f"Refusing to DELETE protected branch via refspec '{spec}'.")
                    elif is_force or force_spec:
                        violations.append(f"Refusing to FORCE-PUSH protected branch '{dst}' via '{spec}'.")
                    else:
                        violations.append(f"Refusing direct push to protected branch '{dst}' via '{spec}'.")
            else:
                if is_protected(clean, patterns):
                    if is_delete:
                        violations.append(f"Refusing to DELETE protected branch '{clean}'.")
                    elif is_force or force_spec:
                        violations.append(f"Refusing to FORCE-PUSH protected branch '{clean}'.")
                    else:
                        violations.append(f"Refusing direct push to protected branch '{clean}'.")

    return violations


def load_command() -> str:
    mode = os.environ.get("GUARD_MODE", "cmd")
    if mode == "cmd":
        return os.environ.get("GUARD_CMD_ARG", "")
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError as exc:
        sys.stderr.write(f"[pre-push-branch-guard] Invalid JSON payload: {exc}\n")
        sys.exit(1)
    tool_input = payload.get("tool_input") or {}
    return str(tool_input.get("command") or "") if isinstance(tool_input, dict) else ""


def main():
    cmd = load_command()
    if not cmd.strip():
        sys.exit(0)
    cwd = os.environ.get("GUARD_CWD", os.getcwd())
    patterns = get_protected_patterns()

    all_violations: list[str] = []
    for group in split_commands(cmd):
        all_violations.extend(inspect_git_push(group, cwd, patterns))

    if all_violations:
        # Never allow override for --no-verify
        has_no_verify = any("--no-verify" in v for v in all_violations)
        if not has_no_verify and override_allowed():
            sys.stderr.write("[pre-push-branch-guard] Override active (ALLOW_PROTECTED_PUSH=1).\n")
            sys.exit(0)
        sys.stderr.write("[pre-push-branch-guard] BLOCKED unsafe git push:\n")
        for v in all_violations:
            sys.stderr.write(f"  - {v}\n")
        sys.stderr.write(
            "Fix: push to a feature branch (e.g. 'git push -u origin feat/my-change') "
            "and merge through a pull request.\n"
        )
        sys.exit(2)

    sys.exit(0)


if __name__ == "__main__":
    main()
PY
)"
exec python3 -c "${PY_SRC}"
