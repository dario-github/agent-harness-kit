# agent-harness-kit

[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)

Portable rules, cross-tool adapters (Claude Code & OpenAI Codex), and battle-tested shell safety hooks for engineers running AI coding agents every day.

> **Why this exists:** Prompt-only instructions fail silently under long sessions and shell edge cases—an agent pipes a failing test suite into `tail` before `&& git commit`, drops a variable next to CJK text in `zsh`, force-pushes `main` from an admin token, or overwrites a live script mid-run. `agent-harness-kit` turns those failure modes into deterministic, zero-dependency local guards and portable layered rules.

## What's Inside

```text
agent-harness-kit/
├── LICENSE
├── README.md
├── docs/
│   └── rules-guide.md               # Layered AGENTS.md / CLAUDE.md authoring guide & anti-patterns
├── adapters/
│   ├── install.sh                   # Idempotent installer with --dry-run, backup, and self-check
│   ├── claude/
│   │   ├── CLAUDE.md                # Clean starter rules template for Claude Code
│   │   ├── settings.hooks.example.json
│   │   └── README.md
│   └── codex/
│       ├── AGENTS.md                # Clean starter rules template for Codex CLI
│       ├── config.example.toml
│       └── README.md
├── hooks/
│   ├── guard-fake-success.sh        # Blocks swallowed-exit-code pipelines before && / commit
│   ├── bash-cjk-var-guard.py        # Catches unbraced $VAR adjacent to CJK/non-ASCII chars
│   ├── pre-push-branch-guard.sh     # Blocks direct/force pushes & --no-verify to protected branches
│   ├── kit-edit-atomic.sh           # Syntax-checks, smoke-tests, then atomically swaps live scripts
│   └── README.md
├── skills/
│   └── README.md                    # Portable skill catalog (in progress)
└── tests/
    └── run_all.sh                   # Offline test runner (no network, no API keys required)
```

## Quick Start

### 1. Run the offline self-check

```bash
git clone https://github.com/dario-github/agent-harness-kit.git
cd agent-harness-kit
./tests/run_all.sh
```

Requires only `bash`, `python3` (3.9+, stdlib only), and `git`.

### 2. Preview and install adapters & hooks

```bash
# Dry-run first (touches nothing)
./adapters/install.sh --dry-run

# Install hooks to ~/.local/share/agent-harness-kit/hooks and link templates safely
# Existing user files are backed up with a timestamp before any change.
./adapters/install.sh --target claude,codex
```

To install into a custom directory (for CI, containers, or isolated testing):

```bash
./adapters/install.sh --home /tmp/test-home --target all
```

### 3. Wire the 4 safety guards

| Guard | Failure mode prevented | Usage |
|---|---|---|
| [`hooks/guard-fake-success.sh`](hooks/guard-fake-success.sh) | `pytest \| tail -n 20 && git commit` reporting green when tests failed | Claude Code `PreToolUse` hook or CLI (`--cmd`) |
| [`hooks/bash-cjk-var-guard.py`](hooks/bash-cjk-var-guard.py) | `zsh` expanding `"$COUNT条记录"` to `""` (empty string) | Claude Code `PreToolUse` hook or CLI (`--cmd` / file) |
| [`hooks/pre-push-branch-guard.sh`](hooks/pre-push-branch-guard.sh) | Agent pushing directly to `main`, force-pushing, or using `--no-verify` | Git `pre-push` hook + Claude Code `PreToolUse` hook |
| [`hooks/kit-edit-atomic.sh`](hooks/kit-edit-atomic.sh) | Overwriting a running script in place and breaking active processes | CLI wrapper (`kit-edit-atomic.sh --smoke ... target new`) |

See [`hooks/README.md`](hooks/README.md) for exit codes (`0` allow, `2` block) and configuration flags, and [`docs/rules-guide.md`](docs/rules-guide.md) for structuring global vs. repository vs. subdirectory rule files.

## Core vs. Enhanced Edition

This repository is the **Core** edition, released under **Apache-2.0**: everything needed for an individual engineer or small team to run disciplined rules, cross-tool adapters, and local shell safety hooks with zero vendor lock-in.

For production teams running 5–15+ concurrent agent lanes, an **Enhanced** private edition and advisory engagement are available, covering:

- **Multi-provider routing & quota protection:** Cross-vendor writer/reviewer routing, spend-rate tracking, and automatic tier fallback before budget caps are breached.
- **Unattended duty & watchdog:** Stale-lane detection, silent-failure recovery, and clean session handoff across context limits.
- **Automated visual QA gates:** Multi-viewport screenshot diffing, text-overlap detection, and glanceability checks for frontend PRs.
- **Release & migration safety:** Merge trains, migration-number conflict guards, read-only database audit gates, and outbound secret/compliance filters.
- **Team onboarding & custom adapters:** Private deployment, internal chat/tracker integration, and custom workflow playbooks.

## Contact

Interested in the Enhanced edition, team workshops, or architecture consulting?

- **Website:** [dariolink.com](https://www.dariolink.com)
- **Email:** [zdclink@gmail.com](mailto:zdclink@gmail.com)
- **GitHub:** [github.com/dario-github](https://github.com/dario-github)
- **LinkedIn:** [linkedin.com/in/dongcheng-dario-z-033637a0](https://www.linkedin.com/in/dongcheng-dario-z-033637a0)

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
