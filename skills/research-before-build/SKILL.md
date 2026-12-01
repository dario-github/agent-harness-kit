---
name: research-before-build
description: Check official documentation, existing libraries, and prior art before designing or building non-trivial features.
---

# Research Before Build

Use this skill before introducing a new dependency, integration, protocol, UI pattern, or non-trivial architectural subsystem.

## Checklist

1. **Check the codebase first**
   - Search for existing utilities, conventions, and similar implementations in the repository before inventing a parallel abstraction.

2. **Read primary documentation, not memory**
   - Verify CLI flags, API fields, error codes, and deprecation notes against current official docs or installed package metadata.
   - Record exact versions (runtime, SDK, framework) so assumptions do not drift.

3. **Survey 2–3 established approaches**
   - Compare the standard library / mature open-source library option against building custom code.
   - Default to reusing a well-maintained library unless a concrete constraint (size, license, latency, offline requirement) rules it out.

4. **Distill an actionable recipe**
   - Before writing code, write a short 5–10 line brief covering:
     - Chosen approach and why alternatives were rejected
     - Exact interfaces / files to touch
     - Edge cases and rollback plan
     - Verification command

5. **Respect scope and boundaries**
   - Never copy proprietary code or third-party licensed bundles into an unrelated repository.
   - Link to external dependencies instead of vendoring them without license review.
