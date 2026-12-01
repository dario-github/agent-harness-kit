# Claude Code Adapter

Templates and hook wiring for [Claude Code](https://docs.anthropic.com/en/docs/claude-code).

## Files

- `CLAUDE.md` — Clean L0 starter template for `~/.claude/CLAUDE.md`.
- `settings.hooks.example.json` — Example `PreToolUse` hook entries to merge into `~/.claude/settings.json` (or `.claude/settings.json` per repository).

## Setup

1. Install hooks and template:

   ```bash
   ./adapters/install.sh --target claude
   ```

   Existing `~/.claude/CLAUDE.md` files are preserved by default. Pass `--force-rules` to back up your current file and install the template.

2. Merge the `PreToolUse` entries from `settings.hooks.example.json` into `~/.claude/settings.json` (the installer deliberately never mutates your existing `settings.json` or auth state).

3. Verify offline:

   ```bash
   ./adapters/install.sh --check
   ```
