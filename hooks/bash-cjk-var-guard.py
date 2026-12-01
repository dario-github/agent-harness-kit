#!/usr/bin/env python3
"""bash-cjk-var-guard.py

Blocks unbraced shell variables immediately followed by CJK / non-ASCII word
characters (e.g. "$COUNT条记录"), which zsh parses as a single undefined
identifier and silently expands to an empty string.

Modes:
  bash-cjk-var-guard.py --cmd "<shell command>"
  bash-cjk-var-guard.py <file1.sh> [file2.sh ...]
  bash-cjk-var-guard.py --claude-hook   (reads Claude Code PreToolUse JSON)
  echo "<cmd>" | bash-cjk-var-guard.py  (auto-detects Claude JSON or raw text)

Exit codes:
  0 = allowed
  2 = blocked (offending tokens & ${VAR} fix printed to stderr)
  1 = usage / IO / JSON error
"""

from __future__ import annotations

import argparse
import json
import sys
import unicodedata
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Finding:
    line: int
    column: int
    var_name: str
    following_char: str
    snippet: str

    def format(self, source: str) -> str:
        return (
            f"{source}:{self.line}:{self.column}: unbraced '${self.var_name}' "
            f"immediately followed by '{self.following_char}' in \"{self.snippet}\" "
            f"-> use '${{{self.var_name}}}{self.following_char}'"
        )


def is_cjk_or_non_ascii_ident_char(ch: str) -> bool:
    """Return True if ch is a CJK character or non-ASCII letter/number that zsh
    can absorb into an unbraced parameter name under MULTIBYTE."""
    cp = ord(ch)
    if cp < 128:
        return False
    # Explicit CJK Unified Ideographs, Extension A, Hiragana, Katakana, Hangul
    if (
        0x3400 <= cp <= 0x4DBF
        or 0x4E00 <= cp <= 0x9FFF
        or 0xF900 <= cp <= 0xFAFF
        or 0x3040 <= cp <= 0x30FF
        or 0xAC00 <= cp <= 0xD7AF
    ):
        return True
    # Any other non-ASCII Unicode letter (e.g. Cyrillic, Greek, accented Latin)
    cat = unicodedata.category(ch)
    return cat.startswith("L")


def is_ascii_ident_start(ch: str) -> bool:
    return ("A" <= ch <= "Z") or ("a" <= ch <= "z") or ch == "_"


def is_ascii_ident_cont(ch: str) -> bool:
    return is_ascii_ident_start(ch) or ("0" <= ch <= "9")


def scan_shell(text: str) -> list[Finding]:
    """Scan shell source for unbraced $VAR adjacent to non-ASCII word chars.

    Ignores:
      - single-quoted strings ('...') where shell performs no expansion
      - escaped dollar signs (\\$)
      - shell comments (# ... outside quotes)
      - properly braced ${VAR} and arithmetic $((...))
    Inspects:
      - unquoted shell code
      - double-quoted strings ("...")
      - contents of $(...) command substitutions
    """
    findings: list[Finding] = []
    n = len(text)
    i = 0
    line = 1
    col = 1
    in_single = False
    in_double = False

    def advance(ch: str):
        nonlocal line, col
        if ch == "\n":
            line += 1
            col = 1
        else:
            col += 1

    while i < n:
        ch = text[i]

        if in_single:
            if ch == "'":
                in_single = False
            advance(ch)
            i += 1
            continue

        # Backslash escape outside single quotes
        if ch == "\\" and i + 1 < n:
            advance(ch)
            advance(text[i + 1])
            i += 2
            continue

        if not in_double and ch == "'":
            in_single = True
            advance(ch)
            i += 1
            continue

        if ch == '"':
            in_double = not in_double
            advance(ch)
            i += 1
            continue

        # Shell comments outside quotes (only at start of word)
        if not in_double and ch == "#" and (i == 0 or text[i - 1] in " \t\n;(&|"):
            while i < n and text[i] != "\n":
                advance(text[i])
                i += 1
            continue

        # Variable reference candidate
        if ch == "$" and i + 1 < n:
            nxt = text[i + 1]
            # Properly braced ${...} or command/arithmetic substitution $(...) / $((...))
            if nxt in ("{", "("):
                advance(ch)
                i += 1
                continue

            var_line, var_col = line, col
            if is_ascii_ident_start(nxt):
                j = i + 2
                while j < n and is_ascii_ident_cont(text[j]):
                    j += 1
                var_name = text[i + 1 : j]
                if j < n and is_cjk_or_non_ascii_ident_char(text[j]):
                    snippet_end = min(n, j + 4)
                    snippet = text[i:snippet_end].replace("\n", "\\n")
                    findings.append(
                        Finding(
                            line=var_line,
                            column=var_col,
                            var_name=var_name,
                            following_char=text[j],
                            snippet=snippet,
                        )
                    )
                for k in range(i, j):
                    advance(text[k])
                i = j
                continue

            # Positional parameter $1..$9 immediately followed by CJK/non-ASCII
            if "1" <= nxt <= "9" and i + 2 < n and is_cjk_or_non_ascii_ident_char(text[i + 2]):
                snippet_end = min(n, i + 6)
                snippet = text[i:snippet_end].replace("\n", "\\n")
                findings.append(
                    Finding(
                        line=var_line,
                        column=var_col,
                        var_name=nxt,
                        following_char=text[i + 2],
                        snippet=snippet,
                    )
                )
                advance(ch)
                advance(nxt)
                i += 2
                continue

        advance(ch)
        i += 1

    return findings


def extract_claude_command(raw: str) -> str:
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError as exc:
        sys.stderr.write(f"[bash-cjk-var-guard] Invalid JSON payload: {exc}\n")
        sys.exit(1)
    tool_input = payload.get("tool_input") or {}
    if isinstance(tool_input, dict):
        return str(tool_input.get("command") or "")
    return ""


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Detect unbraced shell variables adjacent to CJK / non-ASCII characters."
    )
    parser.add_argument("--cmd", help="Shell command string to inspect")
    parser.add_argument(
        "--claude-hook",
        action="store_true",
        help="Read Claude Code PreToolUse JSON payload from stdin",
    )
    parser.add_argument("files", nargs="*", help="Shell script file(s) to inspect")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    targets: list[tuple[str, str]] = []

    if args.cmd is not None:
        targets.append(("<cmd>", args.cmd))
    elif args.claude_hook:
        targets.append(("<claude-hook>", extract_claude_command(sys.stdin.read())))
    elif args.files:
        for file_arg in args.files:
            path = Path(file_arg)
            if not path.is_file():
                sys.stderr.write(f"[bash-cjk-var-guard] File not found: {file_arg}\n")
                return 1
            targets.append((file_arg, path.read_text(encoding="utf-8")))
    else:
        raw = sys.stdin.read()
        stripped = raw.strip()
        if stripped.startswith("{"):
            try:
                payload = json.loads(stripped)
                if isinstance(payload, dict) and "tool_input" in payload:
                    tool_input = payload.get("tool_input") or {}
                    cmd = str(tool_input.get("command") or "") if isinstance(tool_input, dict) else ""
                    targets.append(("<claude-hook>", cmd))
                else:
                    targets.append(("<stdin>", raw))
            except json.JSONDecodeError:
                targets.append(("<stdin>", raw))
        else:
            targets.append(("<stdin>", raw))

    all_findings: list[tuple[str, Finding]] = []
    for source, content in targets:
        for finding in scan_shell(content):
            all_findings.append((source, finding))

    if all_findings:
        sys.stderr.write(
            "[bash-cjk-var-guard] BLOCKED unbraced shell variable adjacent to CJK/non-ASCII text:\n"
        )
        for source, finding in all_findings:
            sys.stderr.write(f"  - {finding.format(source)}\n")
        sys.stderr.write(
            "Why: zsh (macOS default shell) treats adjacent CJK characters as part of the "
            "variable name and expands it to empty string. Always brace as ${VAR}.\n"
        )
        return 2

    return 0


if __name__ == "__main__":
    sys.exit(main())
