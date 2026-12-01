# Safety Hooks

Four deterministic, offline, zero-dependency guards addressing real failure modes encountered with AI coding agents in daily shell workflows.

## Exit Code Contract

All pre-execution guards follow the same convention (compatible with Claude Code `PreToolUse` hooks and standalone CLI checks):

- `0` — Command / push / edit allowed.
- `2` — Blocked by safety policy (human- and agent-readable fix guidance printed to `stderr`).
- `1` — Unexpected usage / input / runtime error.

---

## 1. `guard-fake-success.sh`

**Problem:** In `bash` and `zsh` (without `pipefail`), a pipeline returns the exit status of its *last* command. An agent running:

```bash
pytest | tail -n 20 && git commit -m "all tests pass"
```

sees `tail` exit `0` even when `pytest` fails—creating a "false-green" commit or deploy.

**What it blocks:**
- Any pipeline `A | <exit-0-filter> && B` (where the filter is `tail`, `head`, `tee`, `cat`, `sed`, `awk`, `wc`, `cut`, `tr`, `sort`, `uniq`, `column`, `nl`, `fmt`, `fold`) without `set -o pipefail`.
- Test/build/lint commands (`pytest`, `npm test`, `cargo test`, `go test`, `vitest`, `jest`, `tsc`, `eslint`, `ruff`, `mypy`, `make test`, etc.) piped into exit-0 filters without `set -o pipefail`.
- Test/build commands chained with `;` or `|| true` directly into mutating git/deploy actions (`git commit`, `git push`, `gh pr merge`, `deploy`).

**Safe alternatives:**
- Prefix with `set -o pipefail; pytest | tail -n 20 && git commit ...`
- Or redirect to a log file: `pytest > /tmp/test.log 2>&1 && tail -n 20 /tmp/test.log`

---

## 2. `bash-cjk-var-guard.py`

**Problem:** On macOS (`zsh` with `MULTIBYTE`, the default login shell), an unbraced variable immediately followed by CJK characters is parsed as a *single identifier name*—silently expanding to an empty string:

```zsh
COUNT=42
echo "$COUNT条记录"    # prints "" (empty!) in zsh
echo "${COUNT}条记录"  # prints "42条记录" in zsh, bash, and sh
```

**What it blocks:**
- Unbraced `$VAR` immediately followed by CJK / non-ASCII word characters in unquoted or double-quoted shell segments (while ignoring single-quoted literals, escaped `\$VAR`, and properly braced `${VAR}`).

---

## 3. `pre-push-branch-guard.sh`

**Problem:** Admin accounts and autonomous agents can accidentally push directly to `main`/`master`/`release/*` or bypass hooks with `--no-verify`.

**Two modes:**
1. **Git `pre-push` hook:** Install at `.git/hooks/pre-push` (or via `git config core.hooksPath`). Reads `<local_ref> <local_sha> <remote_ref> <remote_sha>` lines from stdin and blocks pushes or deletions targeting protected branches (`PROTECTED_BRANCHES`, default: `main master production release/*`).
2. **Command / Claude `PreToolUse` guard (`--cmd` / `--claude-hook`):** Blocks `git push` targeting protected branches (explicit refspecs, `--force`/`-f`, implicit bare `git push` while checked out on a protected branch) and always blocks `git push --no-verify`.

Human emergency override (disabled when `STRICT_AGENT_GUARD=1` or an agent env var is active): `ALLOW_PROTECTED_PUSH=1`.

---

## 4. `kit-edit-atomic.sh`

**Problem:** Overwriting a live shell or Python script in place (`cat new.sh > live.sh`) can corrupt an active interpreter mid-read or break cron jobs with a syntax error.

**How it works:**
1. Acquires a portable `mkdir`-based advisory lock (`<target>.edit.lock`) with stale-PID detection and automatic trap cleanup.
2. Stages candidate content into a temporary file in the *same directory* as the target (preserving permissions so `mv` executes a single atomic `rename(2)`).
3. Runs automatic syntax validation based on extension or shebang (`bash -n`, `zsh -n`, `python3 -m py_compile`, `node --check`, `json.tool`).
4. Runs an optional `--smoke "<cmd>"` command against `CANDIDATE_FILE` before touching the live target.
5. Optionally writes a timestamped backup (`--backup-dir <dir>`), then atomically replaces the target with `mv -f`.
