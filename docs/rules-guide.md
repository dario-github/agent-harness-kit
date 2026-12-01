# Layered Rules Guide (`AGENTS.md` & `CLAUDE.md`)

A practical guide to structuring agent instructions so they stay short, portable across tools (Claude Code, OpenAI Codex, and similar CLIs), and enforceable under real engineering pressure.

---

## 1. Why Flat Rule Files Fail

Most teams start by dumping everything into one huge `CLAUDE.md` or `AGENTS.md`. Within a month, three failure modes appear:

1. **Attention dilution:** A 600-line file wastes context on every turn and buries critical safety constraints under low-value style trivia.
2. **Tool fragmentation:** Rules edited in `~/.claude/CLAUDE.md` drift out of sync with `~/.codex/AGENTS.md` and repository-level guides.
3. **Prompting where code is needed:** Hard invariants (never push directly to `main`, never swallow failing test exit codes) are repeated in prose instead of enforced by local hooks.

The fix is **strict layering** plus **promoting repeat failures from prose to hooks**.

---

## 2. The Four-Layer Architecture

Keep each layer narrowly scoped and under a strict line budget:

| Layer | Typical Path | Budget | What Belongs Here | What Does NOT Belong Here |
|---|---|---:|---|---|
| **L0 — Global User** | `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md` | ≤ 100 lines | Universal work loop, verification discipline, credential hygiene, response style | Repo-specific commands, team rosters, project secrets, machine-specific paths |
| **L1 — Repo Root** | `<repo>/AGENTS.md` or `<repo>/CLAUDE.md` | ≤ 150 lines | Build/test/lint commands, repo layout, merge/branch policy, high-risk domains | Personal preferences, copy-pasted API docs, changelog diaries |
| **L2 — Subdirectory** | `<repo>/services/billing/AGENTS.md` | ≤ 60 lines | Local invariants (e.g., idempotency keys, migration numbering, schema contracts) | Rules already stated at L0 or L1 |
| **L3 — Task Brief** | Ephemeral prompt / issue / PR description | Task-scoped | Goal, acceptance checks, out-of-scope files, exact reproduction steps | Permanent repo policy |

### Precedence & Conflict Resolution

- Narrower scope wins on task specifics (`L3 > L2 > L1 > L0`).
- **Safety boundaries never relax downward:** a task brief or subdirectory note cannot override credential safety or branch protection.
- When two layers contradict each other, stop and surface the conflict rather than guessing silently.

---

## 3. Keep Portable Rules Separate from Local State

If you version your global rules in a dotfiles or harness repository, enforce a hard boundary between **portable engineering rules** and **private runtime state**:

**Safe to commit (portable):**
- Workflow loops (inspect → plan → minimal edit → verify → reflect)
- Testing, diff hygiene, and commit/PR conventions
- Tool adapter templates and install scripts
- Sanitized examples using fictional names (`acme/orders-api`, `staging.example.com`)

**Never commit (local-only):**
- API keys, OAuth tokens, `.env` files, or password-manager paths
- Machine-specific absolute paths (always use `${HOME}`, `${WORKSPACE_ROOT}`, or relative paths)
- Private employer/client names, internal domains, cluster IDs, or chat/ticket IDs
- Session transcripts, logs, memory dumps, or backup artifacts (`*.bak.*`, `*.log`)

---

## 4. Writing Rules That Agents Actually Follow

### Prefer executable checks over vague adjectives

Bad:
> Write clean, reliable code and make sure everything works before committing.

Good:
> Before committing any change under `services/orders/`:
> 1. Run `pytest services/orders/tests -q` with `set -o pipefail` (never pipe through `tail`/`head` before `&&`).
> 2. Verify `git diff --stat` contains only files in scope for the task.
> 3. Report exact command outputs; never claim "tests pass" without running them after the last edit.

### Define explicit stop conditions

Agents loop unproductively when stop conditions are missing. Put clear circuit breakers in L0/L1:

- Stop after **3 failed attempts** on the same root cause; summarize what was tried, exact error output, and blocking hypotheses.
- Stop immediately when an action requires missing credentials, external approvals, or destructive operations outside task scope.

### Separate "read first" from "always loaded"

Do not inline 300-line runbooks into root `AGENTS.md`. Keep root `AGENTS.md` as a **table of pointers**:

```markdown
## Deep-Dive Docs (read on demand)
- Database migrations: `docs/migrations.md`
- Release checklist: `docs/release.md`
- Payment state machine: `services/billing/AGENTS.md`
```

---

## 5. Escalation Ladder: From Prose to Hooks

Every time an agent violates the same rule twice, stop adding louder ALL-CAPS text to `AGENTS.md` and promote it one level up the enforcement ladder:

```text
Level 1: Prompt rule in AGENTS.md / CLAUDE.md       (soft guidance)
   │
   ▼  violated twice?
Level 2: Pre-execution / Git hook (hooks/*)         (deterministic local block, exit 2)
   │
   ▼  critical invariant?
Level 3: CI check & branch protection               (server-side hard gate)
```

Concrete examples included in this kit:
- **"Don't hide failing test exit codes behind `| tail && git commit`"** → [`hooks/guard-fake-success.sh`](../hooks/guard-fake-success.sh)
- **"Always brace shell variables before CJK characters (`${VAR}完成`)"** → [`hooks/bash-cjk-var-guard.py`](../hooks/bash-cjk-var-guard.py)
- **"Never push directly to `main` or bypass hooks with `--no-verify`"** → [`hooks/pre-push-branch-guard.sh`](../hooks/pre-push-branch-guard.sh)
- **"Never overwrite an actively running script without syntax & smoke verification"** → [`hooks/kit-edit-atomic.sh`](../hooks/kit-edit-atomic.sh)

---

## 6. Cross-Tool Maintenance Pattern (Claude + Codex)

When you switch between Claude Code (`CLAUDE.md`) and OpenAI Codex (`AGENTS.md`):

1. Keep shared principles identical across `adapters/claude/CLAUDE.md` and `adapters/codex/AGENTS.md`.
2. Put tool-specific wiring in tool-specific files only (e.g., Claude `settings.json` hook definitions in `adapters/claude/settings.hooks.example.json`; Codex runtime defaults in `adapters/codex/config.example.toml`).
3. Use `adapters/install.sh --dry-run` before applying updates, and keep backups of personal overrides.
4. For repo-level instructions, maintain one canonical `AGENTS.md` at the repository root and either symlink `CLAUDE.md -> AGENTS.md` or place a 3-line pointer in `CLAUDE.md` (`Read and follow AGENTS.md in this directory.`).

---

## 7. Quick Audit Checklist for Any Rule File

- [ ] Under 150 lines (or split into linked on-demand docs)?
- [ ] Every verification requirement names an exact runnable command?
- [ ] Zero secrets, internal URLs, colleague names, or absolute home paths?
- [ ] Repeated failure modes backed by a hook or CI check instead of bold text?
- [ ] Tested with a fresh agent session on a small sample task?
