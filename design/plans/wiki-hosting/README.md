# wiki-hosting

Goal: a cheap personal cloud on one VPS, starting with Wiki.js, with about 1 minute of data loss at most.

Where things stand: Tasks 1 and 2 are built on `feat/locked-backups`; Task 3 has its OpenTofu code, not run against R2 yet.

The builder check (2026-12-16) is folded in.

Next step: Ahmed creates the R2 buckets and tokens and enters the credentials (plan, Task 3 Step 1), then backups are proven on R2.

| File | Holds |
|---|---|
| `design.md` | the design |
| `plan.md` | the build plan, 10 tasks |
| `decisions.md` | dated decisions, append-only |
