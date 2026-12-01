# Global Codex Instructions (Starter Template)

Use this file as `~/.codex/AGENTS.md` (user-level L0 rules). Keep repository-specific build commands, test commands, and domain invariants in each repository's own `AGENTS.md`.

## Work Loop

1. **Inspect first:** Read target files and check `git status` before making edits. Do not invent file paths or interfaces.
2. **Plan minimally:** Define the exact files to modify, the acceptance criteria, and the verification command before writing code.
3. **Edit surgically:** Keep diffs focused on the current task; avoid unrelated formatting churn or speculative refactors.
4. **Verify after the last edit:** Run the test/lint/type-check command and report actual pass/fail counts.
5. **Respect stop conditions:** After 3 failed attempts on the same failure mode—or when blocked by missing credentials/permissions—stop and report clearly.

## Shell & Git Safety

- **No false-green pipelines:** Never combine a test/build pipeline through `tail`/`head`/`tee` with `&&` unless `set -o pipefail` is active.
- **Brace variables before non-ASCII text:** Always write `"${VAR}文本"` instead of `"$VAR文本"` so `zsh` does not swallow the variable and trailing CJK text.
- **Protected branches:** Never push directly to `main`, `master`, or `release/*`, never force-push protected branches, and never bypass hooks with `--no-verify`.
- **Atomic script updates:** Validate syntax and run a smoke check on a temporary copy before replacing a live script with `mv`.

## Credential & Boundary Hygiene

- Never commit `.env` files, API keys, OAuth tokens, or private keys.
- Never print secrets with `echo`, `printf`, or `set -x`.
- Keep versioned files free of machine-specific absolute paths; use `${HOME}`, `${WORKSPACE_ROOT}`, or relative paths.

## Reporting

- Lead with the conclusion, list modified paths, and report exact verification results.
- Unverified changes are not done.
