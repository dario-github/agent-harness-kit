#!/usr/bin/env bash
# guard-fake-success.sh
# Blocks shell pipelines that mask non-zero exit codes (false-green commits/deploys).
#
# Modes:
#   guard-fake-success.sh --cmd "<shell command>"
#   guard-fake-success.sh -f <script.sh>
#   guard-fake-success.sh --claude-hook   (reads Claude Code PreToolUse JSON from stdin)
#   echo "<cmd>" | guard-fake-success.sh  (auto-detects Claude JSON or raw command)
#
# Exit codes:
#   0 = allowed
#   2 = blocked (remediation printed to stderr)
#   1 = usage or runtime error

set -euo pipefail

MODE="auto"
CMD_ARG=""
FILE_ARG=""

usage() {
    cat <<'EOF'
Usage:
  guard-fake-success.sh --cmd "<shell command>"
  guard-fake-success.sh -f <script.sh>
  guard-fake-success.sh --claude-hook < payload.json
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
        -f|--file)
            [ "$#" -ge 2 ] || { echo "Error: -f requires a file path" >&2; exit 1; }
            MODE="file"
            FILE_ARG="$2"
            shift 2
            ;;
        --claude-hook)
            MODE="claude"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown argument: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [ "${MODE}" = "file" ]; then
    if [ ! -f "${FILE_ARG}" ]; then
        echo "Error: file not found: ${FILE_ARG}" >&2
        exit 1
    fi
    CMD_ARG="$(cat "${FILE_ARG}")"
fi

export GUARD_MODE="${MODE}"
export GUARD_CMD_ARG="${CMD_ARG}"

PY_SRC="$(cat <<'PY'
import json
import os
import re
import sys

EXIT_ZERO_FILTERS = frozenset({
    "tail", "head", "tee", "cat", "sed", "awk", "gawk", "mawk",
    "wc", "cut", "tr", "sort", "uniq", "column", "nl", "fmt", "fold",
})

VERIFY_BINS = frozenset({
    "pytest", "vitest", "jest", "mocha", "ava", "phpunit",
    "ruff", "mypy", "eslint", "tsc", "flake8", "pylint", "pyright", "shellcheck",
    "rspec", "nosetests",
})

VERIFY_MULTI = (
    ("npm", {"test", "t"}),
    ("pnpm", {"test", "t"}),
    ("yarn", {"test"}),
    ("bun", {"test"}),
    ("cargo", {"test", "check", "build", "clippy"}),
    ("go", {"test", "vet", "build"}),
    ("make", {"test", "check", "build", "lint"}),
    ("python", {"-m"}),
    ("python3", {"-m"}),
    ("uv", {"run"}),
    ("gh", {"pr"}),
)

SHIP_MULTI = (
    ("git", {"commit", "push", "merge", "tag"}),
    ("gh", {"pr", "release"}),
    ("npm", {"publish"}),
    ("cargo", {"publish"}),
    ("kubectl", {"apply", "rollout"}),
    ("terraform", {"apply"}),
    ("helm", {"upgrade", "install"}),
)


def tokenize_shell(text: str):
    """Quote-aware tokenizer yielding ('OP', op) or ('WORD', word)."""
    tokens = []
    i = 0
    n = len(text)
    buf = []
    in_word = False

    def flush():
        nonlocal buf, in_word
        if in_word:
            tokens.append(("WORD", "".join(buf)))
            buf = []
            in_word = False

    while i < n:
        ch = text[i]
        # Comments outside quotes
        if ch == "#" and not in_word:
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch in " \t\r":
            flush()
            i += 1
            continue
        if ch == "\n":
            flush()
            tokens.append(("OP", "\n"))
            i += 1
            continue
        # Two-char operators
        if text[i:i + 2] in ("&&", "||", "|&"):
            flush()
            tokens.append(("OP", text[i:i + 2]))
            i += 2
            continue
        if ch in ("|", ";"):
            flush()
            tokens.append(("OP", ch))
            i += 1
            continue
        if ch in ("(", ")"):
            flush()
            tokens.append(("OP", ch))
            i += 1
            continue
        # Quoted string — keep placeholder so quoted text is never parsed as operators
        if ch == "'":
            in_word = True
            i += 1
            while i < n and text[i] != "'":
                buf.append(text[i])
                i += 1
            i += 1  # closing quote
            continue
        if ch == '"':
            in_word = True
            i += 1
            while i < n and text[i] != '"':
                if text[i] == "\\" and i + 1 < n:
                    buf.append(text[i + 1])
                    i += 2
                else:
                    buf.append(text[i])
                    i += 1
            i += 1  # closing quote
            continue
        if ch == "\\" and i + 1 < n:
            in_word = True
            if text[i + 1] == "\n":
                i += 2
                continue
            buf.append(text[i + 1])
            i += 2
            continue

        in_word = True
        buf.append(ch)
        i += 1

    flush()
    return tokens


def strip_env_and_wrappers(words):
    """Strip leading VAR=val assignments and transparent command wrappers."""
    idx = 0
    while idx < len(words):
        w = words[idx]
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=.*", w):
            idx += 1
            continue
        if w in ("env", "time", "nice", "command", "nohup", "sudo"):
            idx += 1
            while idx < len(words) and words[idx].startswith("-"):
                idx += 1
            continue
        if w == "timeout" and idx + 1 < len(words):
            idx += 2
            continue
        break
    return words[idx:]


def base_cmd(word: str) -> str:
    return os.path.basename(word)


def enables_pipefail(words) -> bool:
    w = strip_env_and_wrappers(words)
    if not w:
        return False
    if w[0] == "setopt" and any(a.lower().replace("_", "") == "pipefail" for a in w[1:]):
        return True
    if w[0] == "set":
        for idx, tok in enumerate(w[1:], start=1):
            if tok == "pipefail" and idx > 1 and w[idx - 1] in ("-o", "-eo", "-euo", "-uo"):
                return True
            if re.match(r"^-[a-zA-Z]*o$", tok) and idx + 1 < len(w) and w[idx + 1] == "pipefail":
                return True
    return False


def is_exit_zero_filter(words) -> bool:
    w = strip_env_and_wrappers(words)
    if not w:
        return False
    return base_cmd(w[0]) in EXIT_ZERO_FILTERS


def is_verify_cmd(words) -> bool:
    w = strip_env_and_wrappers(words)
    if not w:
        return False
    cmd = base_cmd(w[0])
    if cmd in VERIFY_BINS:
        return True
    if cmd in ("npm", "pnpm", "yarn", "bun") and len(w) >= 3 and w[1] == "run":
        if w[2] in ("test", "build", "lint", "typecheck", "check", "verify"):
            return True
    if cmd in ("python", "python3") and len(w) >= 3 and w[1] == "-m":
        if w[2] in ("pytest", "unittest", "mypy", "ruff", "flake8", "py_compile"):
            return True
    if cmd == "uv" and len(w) >= 2 and w[1] == "run":
        for tok in w[2:]:
            if tok.startswith("-"):
                continue
            if base_cmd(tok) in VERIFY_BINS:
                return True
    if cmd == "gh" and len(w) >= 3 and w[1] == "pr" and w[2] == "checks":
        return True
    for bin_name, subcmds in VERIFY_MULTI:
        if cmd == bin_name and len(w) >= 2 and w[1] in subcmds and bin_name not in ("python", "python3", "uv", "gh"):
            return True
    return False


def is_ship_cmd(words) -> bool:
    w = strip_env_and_wrappers(words)
    if not w:
        return False
    cmd = base_cmd(w[0])
    # Handle `git -C dir commit ...`
    if cmd == "git":
        idx = 1
        while idx < len(w):
            if w[idx] in ("-C", "-c", "--git-dir", "--work-tree"):
                idx += 2
                continue
            if w[idx].startswith("-"):
                idx += 1
                continue
            return w[idx] in ("commit", "push", "merge", "tag")
        return False
    for bin_name, subcmds in SHIP_MULTI:
        if cmd == bin_name and len(w) >= 2 and w[1] in subcmds:
            if bin_name == "gh" and w[1] == "pr":
                return len(w) >= 3 and w[2] in ("merge", "create")
            return True
    return False


def is_noop_true(words) -> bool:
    w = strip_env_and_wrappers(words)
    return bool(w) and w[0] in ("true", ":")


def analyze(command: str):
    tokens = tokenize_shell(command)
    # Build sequence of statements: list of (words, trailing_op)
    # Also group pipelines separated by '|' or '|&'
    items = []  # list of ("STMT", [words]) or ("OP", op)
    cur = []
    for kind, val in tokens:
        if kind == "WORD":
            cur.append(val)
        else:
            if cur:
                items.append(("STMT", cur))
                cur = []
            items.append(("OP", val))
    if cur:
        items.append(("STMT", cur))

    # Group adjacent STMT | STMT into pipelines
    seq = []  # ("PIPE", [stmt_words, ...]) or ("OP", op)
    i = 0
    while i < len(items):
        if items[i][0] == "STMT":
            stages = [items[i][1]]
            while i + 2 < len(items) and items[i + 1] in (("OP", "|"), ("OP", "|&")) and items[i + 2][0] == "STMT":
                stages.append(items[i + 2][1])
                i += 2
            seq.append(("PIPE", stages))
        else:
            seq.append(items[i])
        i += 1

    violations = []
    pipefail_on = False

    for idx, node in enumerate(seq):
        if node[0] != "PIPE":
            continue
        stages = node[1]
        if len(stages) == 1 and enables_pipefail(stages[0]):
            pipefail_on = True
            continue

        next_op = seq[idx + 1][1] if idx + 1 < len(seq) and seq[idx + 1][0] == "OP" else None

        # Rule 1 & Rule 2: Pipeline ending in exit-0 filter without pipefail
        if len(stages) >= 2 and not pipefail_on and is_exit_zero_filter(stages[-1]):
            filter_name = base_cmd(strip_env_and_wrappers(stages[-1])[0])
            left_cmd = " ".join(stages[0][:3])
            if next_op == "&&":
                violations.append(
                    f"False-green pipeline before '&&': '{left_cmd} | {filter_name} && ...' "
                    f"masks failures because '{filter_name}' exits 0."
                )
            elif any(is_verify_cmd(st) for st in stages[:-1]):
                violations.append(
                    f"Verification command masked by '{filter_name}': '{left_cmd} | {filter_name}' "
                    f"exits 0 even when checks fail."
                )

        # Rule 3: Verification command followed by `|| true` or `;` then ship/commit/push
        if any(is_verify_cmd(st) for st in stages):
            # Case 3a: verify || true (or || :) followed by && or ; then ship
            if next_op == "||" and idx + 2 < len(seq) and seq[idx + 2][0] == "PIPE":
                rhs_stages = seq[idx + 2][1]
                if len(rhs_stages) == 1 and is_noop_true(rhs_stages[0]):
                    # Look ahead past optional ')' and operator
                    k = idx + 3
                    while k < len(seq) and seq[k] == ("OP", ")"):
                        k += 1
                    if k + 1 < len(seq) and seq[k][0] == "OP" and seq[k][1] in ("&&", ";", "\n") and seq[k + 1][0] == "PIPE":
                        if any(is_ship_cmd(st) for st in seq[k + 1][1]):
                            left_cmd = " ".join(stages[0][:3])
                            ship_cmd = " ".join(seq[k + 1][1][0][:3])
                            violations.append(
                                f"Swallowed verification failure before ship action: "
                                f"'{left_cmd} || true' followed by '{ship_cmd}'."
                            )
            # Case 3b: verify ; ship (instead of &&)
            if next_op == ";" and idx + 2 < len(seq) and seq[idx + 2][0] == "PIPE":
                if any(is_ship_cmd(st) for st in seq[idx + 2][1]):
                    left_cmd = " ".join(stages[0][:3])
                    ship_cmd = " ".join(seq[idx + 2][1][0][:3])
                    violations.append(
                        f"Unconditional ';' between verification and ship action: "
                        f"'{left_cmd}; {ship_cmd}' runs even when checks fail (use '&&')."
                    )

    return violations


def load_command() -> str:
    mode = os.environ.get("GUARD_MODE", "auto")
    if mode in ("cmd", "file"):
        return os.environ.get("GUARD_CMD_ARG", "")

    raw = sys.stdin.read()
    if mode == "claude":
        try:
            payload = json.loads(raw)
        except json.JSONDecodeError as exc:
            sys.stderr.write(f"[guard-fake-success] Invalid JSON payload: {exc}\n")
            sys.exit(1)
        tool_input = payload.get("tool_input") or {}
        if isinstance(tool_input, dict):
            return str(tool_input.get("command") or "")
        return ""

    # auto mode: parse Claude JSON if applicable, else treat stdin as shell command
    stripped = raw.strip()
    if stripped.startswith("{"):
        try:
            payload = json.loads(stripped)
            if isinstance(payload, dict) and "tool_input" in payload:
                tool_input = payload.get("tool_input") or {}
                if isinstance(tool_input, dict):
                    return str(tool_input.get("command") or "")
        except json.JSONDecodeError:
            pass
    return raw


def main():
    cmd = load_command()
    if not cmd.strip():
        sys.exit(0)
    violations = analyze(cmd)
    if violations:
        sys.stderr.write("[guard-fake-success] BLOCKED potential false-green command:\n")
        for v in violations:
            sys.stderr.write(f"  - {v}\n")
        sys.stderr.write(
            "Fix: enable 'set -o pipefail' before the pipe, redirect to a log file "
            "(cmd > out.log 2>&1 && tail -n 20 out.log), or chain checks with '&&'.\n"
        )
        sys.exit(2)
    sys.exit(0)


if __name__ == "__main__":
    main()
PY
)"
exec python3 -c "${PY_SRC}"
