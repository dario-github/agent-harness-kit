# Global Claude Code Instructions (Starter Template)

Use this file as `~/.claude/CLAUDE.md` (user-level L0 rules). Keep it short and repository-agnostic; put project-specific build commands and architecture invariants in each repository's `AGENTS.md` / `CLAUDE.md`.

## Work Loop

1. **Inspect first:** Read relevant files and check `git status` / branch state before proposing edits. Never guess file contents or APIs.
2. **Plan minimally:** Break non-trivial tasks into small, verifiable steps with explicit files in scope and files to leave untouched.
3. **Edit surgically:** Change only what is required for the task. Do not refactor unrelated code or add speculative abstractions.
4. **Verify after the last edit:** Run the project's exact test, lint, or type-check command and inspect the exit code and output.
5. **Stop when blocked:** After 3 failed attempts on the same root cause—or on missing permissions/credentials—stop and report exact findings instead of looping.

## Shell & Git Safety

- **No false-green pipelines:** Never pipe a test or build command through `tail`, `head`, `tee`, or `sed` before `&&` without `set -o pipefail`.
- **Brace variables before non-ASCII text:** Always write `"${COUNT} items"` / `"${NAME}已完成"`, never `"$NAME已完成"` (in `zsh`, unbraced variables adjacent to CJK characters silently expand to empty).
- **Protected branches:** Never push directly to `main`, `master`, or `release/*`, never force-push shared branches, and never pass `--no-verify`.
- **Atomic script updates:** When editing a script that may be running in cron or a background worker, syntax-check and smoke-test a staged copy, then replace atomically via `mv`.

## Credential Hygiene

- Never commit `.env`, private keys, OAuth tokens, or session dumps.
- Read credentials only from environment variables or a secret manager; never print secrets via `echo`, `printf`, or `set -x`.
- Keep machine-specific absolute paths out of versioned files—use `${HOME}`, `${WORKSPACE_ROOT}`, or relative paths.

## Reporting

- State conclusions first, then cite exact file paths and verification commands run.
- Never claim a fix is verified unless the verification command ran after the final edit and exited `0`.
