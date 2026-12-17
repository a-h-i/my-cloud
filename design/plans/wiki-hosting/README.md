# wiki-hosting

Goal: a cheap personal cloud on one VPS, starting with Wiki.js, with about 1 minute of data loss at most.

Where things stand: Tasks 1 to 3 are built on `feat/locked-backups`; backups are proven on R2.

The builder check (2026-12-16) is folded in.

Next step: merge that branch, then Task 4.

| File | Holds |
|---|---|
| `design.md` | the design |
| `plan.md` | the build plan, 10 tasks |
| `decisions.md` | dated decisions, append-only |
| `reports/r2-proof.md` | what was checked against R2, and the two Barman adaptations |
