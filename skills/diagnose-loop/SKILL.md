---
name: diagnose-loop
description: Disciplined root-cause debugging loop (reproduce, minimize, hypothesize, instrument, fix, verify) for stubborn or intermittent bugs.
---

# Diagnose Loop

Use this skill when a bug does not have an obvious one-line fix, when a first patch did not resolve the failure, or when behavior differs across environments.

## Core Loop

1. **Reproduce reliably first**
   - Write down the exact command, inputs, environment, and observed failure.
   - If you cannot reproduce it yet, do not edit production code—narrow the trigger until you have a repeatable signal.

2. **Minimize the failing case**
   - Strip away unrelated modules, fixtures, or concurrency until the smallest failing test or script remains.
   - Confirm the minimal repro fails for the same reason as the original report.

3. **List competing hypotheses (at least 2)**
   - Avoid latching onto the first plausible theory.
   - For each hypothesis, state what observation would **falsify** it.

4. **Instrument before patching**
   - Add temporary, targeted logging or assertions to distinguish between hypotheses in a single run.
   - Collect the actual values (exit codes, payloads, timestamps, state transitions) rather than inferring them from memory.

5. **Fix the root cause, not the symptom**
   - Remove temporary debug instrumentation.
   - Apply the smallest change that addresses the verified root cause.
   - Add a regression test based on the minimal repro so the failure cannot return silently.

6. **Verify after the final edit**
   - Re-run the new regression test and the surrounding test suite with `set -o pipefail`.
   - Stop and escalate after 3 failed hypotheses on the same symptom; report the exact evidence gathered so far.

## Anti-Patterns to Avoid

- Shotgun editing multiple files at once without re-running the repro.
- Silencing errors with `try/except: pass` or `|| true` to make a test look green.
- Claiming a fix works based only on reading code without executing the verification command.
