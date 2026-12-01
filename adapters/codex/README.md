# OpenAI Codex Adapter

Starter rules and configuration reference for OpenAI Codex CLI.

## Files

- `AGENTS.md` — Clean L0 starter template for `~/.codex/AGENTS.md`.
- `config.example.toml` — Minimal safe defaults reference for `~/.codex/config.toml` (no secrets, no internal endpoints).

## Setup

1. Install hooks and template:

   ```bash
   ./adapters/install.sh --target codex
   ```

   Existing `~/.codex/AGENTS.md` files are preserved by default. Pass `--force-rules` to back up and replace with the starter template.

2. Optionally wire the Git `pre-push` hook in any repository:

   ```bash
   ln -sf "${HOME}/.local/share/agent-harness-kit/hooks/pre-push-branch-guard.sh" .git/hooks/pre-push
   ```

3. Verify offline:

   ```bash
   ./adapters/install.sh --check
   ```
