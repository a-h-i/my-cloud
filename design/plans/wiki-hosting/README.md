# wiki-hosting

Goal: a cheap personal cloud on one VPS, starting with Wiki.js, with about 1 minute of data loss at most.

Where things stand: Tasks 1 to 3 are merged; Tasks 4 to 7 are built on `feat/server` and tested on VMs.

The builder check (2026-12-16) is folded in.

Next step: merge that branch, then go live (Task 9). Renovate (Task 8) waits for its GitHub App.

| File | Holds |
|---|---|
| `design.md` | the design |
| `plan.md` | the build plan, 10 tasks |
| `decisions.md` | dated decisions, append-only |
| `reports/r2-proof.md` | what was checked against R2, and the two Barman adaptations |
| `reports/memory.md` | memory use on a 4 GB server |
