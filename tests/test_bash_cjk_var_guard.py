#!/usr/bin/env python3
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
HOOK = REPO_ROOT / "hooks" / "bash-cjk-var-guard.py"


class TestBashCjkVarGuard(unittest.TestCase):
    def run_hook(self, args: list[str], stdin: str | None = None) -> subprocess.CompletedProcess:
        return subprocess.run(
            [sys.executable, str(HOOK), *args],
            input=stdin,
            text=True,
            capture_output=True,
            check=False,
        )

    def test_blocks_unbraced_var_before_chinese(self):
        res = self.run_hook(["--cmd", 'echo "$COUNT条记录已完成"'])
        self.assertEqual(res.returncode, 2, res.stderr)
        self.assertIn("${COUNT}条", res.stderr)

    def test_blocks_unquoted_var_before_cjk(self):
        res = self.run_hook(["--cmd", "echo $USER_NAME的报告"])
        self.assertEqual(res.returncode, 2, res.stderr)
        self.assertIn("${USER_NAME}的", res.stderr)

    def test_blocks_positional_var_before_cjk(self):
        res = self.run_hook(["--cmd", 'echo "第$1轮完成"'])
        self.assertEqual(res.returncode, 2, res.stderr)
        self.assertIn("${1}轮", res.stderr)

    def test_blocks_japanese_and_korean_adjacent_vars(self):
        res_ja = self.run_hook(["--cmd", 'echo "$STATUS完了"'])
        res_ko = self.run_hook(["--cmd", 'echo "$ITEM완료"'])
        self.assertEqual(res_ja.returncode, 2)
        self.assertEqual(res_ko.returncode, 2)

    def test_blocks_inside_command_substitution(self):
        res = self.run_hook(["--cmd", 'msg="$(printf "%s" "$TOTAL项")"'])
        self.assertEqual(res.returncode, 2)
        self.assertIn("${TOTAL}项", res.stderr)

    def test_allows_braced_vars(self):
        res = self.run_hook(["--cmd", 'echo "${COUNT}条记录，${STATUS}完了"'])
        self.assertEqual(res.returncode, 0, res.stderr)

    def test_allows_single_quoted_literals(self):
        res = self.run_hook(["--cmd", "echo '$COUNT条记录'"])
        self.assertEqual(res.returncode, 0, res.stderr)

    def test_allows_escaped_dollar(self):
        res = self.run_hook(["--cmd", r'echo "\$COUNT条记录"'])
        self.assertEqual(res.returncode, 0, res.stderr)

    def test_allows_comments_and_ascii(self):
        cmd = '# $COUNT条记录 is just a comment\necho "$COUNT items done"\n'
        res = self.run_hook(["--cmd", cmd])
        self.assertEqual(res.returncode, 0, res.stderr)

    def test_claude_hook_json_mode(self):
        bad = json.dumps({"tool_name": "Bash", "tool_input": {"command": 'echo "$N条"'}})
        good = json.dumps({"tool_name": "Bash", "tool_input": {"command": 'echo "${N}条"'}})
        self.assertEqual(self.run_hook(["--claude-hook"], stdin=bad).returncode, 2)
        self.assertEqual(self.run_hook(["--claude-hook"], stdin=good).returncode, 0)

    def test_file_mode(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "sample.sh"
            p.write_text('#!/usr/bin/env bash\nNAME=demo\necho "$NAME完成"\n', encoding="utf-8")
            res = self.run_hook([str(p)])
            self.assertEqual(res.returncode, 2)
            self.assertIn("sample.sh:3:", res.stderr)

    def test_zsh_bug_reproduction_when_zsh_installed(self):
        zsh = shutil.which("zsh")
        if not zsh:
            self.skipTest("zsh not available")
        unbraced = subprocess.check_output(
            [zsh, "-c", 'x=OK; printf "%s" "$x完成"'], text=True
        )
        braced = subprocess.check_output(
            [zsh, "-c", 'x=OK; printf "%s" "${x}完成"'], text=True
        )
        self.assertEqual(unbraced, "")
        self.assertEqual(braced, "OK完成")


if __name__ == "__main__":
    unittest.main(verbosity=2)
