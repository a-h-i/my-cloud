# Decisions

## Wiki.js 3.x as the wiki (2026-12-15)

- Decision: Wiki.js 3.x. Decided by: Ahmed.
- Why: AGPL, with an MCP server built in that can read and write.
- Rejected: Docmost (MCP needs a paid licence).

## Public access, tight data loss target, no HA (2026-12-16)

- Decision: reachable from the internet; backups with a tight RPO for everything hosted; HA and RTO don't matter. Decided by: Ahmed.
- Rejected: access only over a private network.

## Docker Compose with one shared Postgres (2026-12-16)

- Decision: approach 1 on an OVH VPS-1. Decided by: Ahmed, by approving the write-up on that basis.
- Why: cheapest, least upkeep; Hetzner's cheap plans could not be ordered.
- Rejected: ZFS replication to a second VPS; single-node k3s.

## Barman to Backblaze B2, files in Postgres or object storage (2026-12-16)

- Decision: Barman cloud scripts to a locked B2 bucket; no restic at first. Decided by: Ahmed (his suggestion).
- Why: same data loss as pgBackRest; CloudNativePG uses it too.
- Rejected: pgBackRest (kept as the fallback if Barman fails against B2).

## A new repository (2026-12-16)

- Decision: this work gets a new repository. Decided by: Ahmed. Name and visibility still to confirm.

## Repository name and visibility (2026-12-16)

- Decision: private GitHub repository `a-h-i/my-cloud`, from the existing local `my-cloud`. Decided by: Ahmed.

## Plans are checked in under design/plans (2026-12-16)

- Decision: each plan has its own folder, `design/plans/<plan>/`, committed to the repository. Decided by: Ahmed.
- Rejected: an untracked `.planning/` folder.

## The server is managed with GitOps from this repository (2026-12-16)

- Decision: the OVH server follows what this repository says. Decided by: Ahmed. The tool is still to choose.
- Replaces in the draft: Ansible run by hand from the workstation, and a daily job pulling the newest image tags.

## ansible-pull as the GitOps tool (2026-12-16)

- Decision: the server applies this repository to itself with `ansible-pull`. Decided by: Ahmed.
- Why: one tool covers the operating system and the containers.
- Rejected: doco-cd (containers only); k3s with Flux (memory and upkeep).

## All secrets in the repository with SOPS (2026-12-16)

- Decision: every secret is committed, encrypted with SOPS. Decided by: Ahmed.
- How: admin secrets are encrypted to Ahmed's age key only, server secrets to both keys (Claude's proposal), so a compromised server can't read the credentials that could delete its backups.
- Replaces in the draft: admin credentials kept only in the password manager.

## Design approved (2026-12-16)

- Decision: `design.md` is approved, including the calls marked as Claude's. Decided by: Ahmed.

## Fedora with automatic updates and reboots (2026-12-16)

- Decision: the server runs Fedora, updates itself and restarts by itself. Decided by: Ahmed.
- Replaces in the draft: Debian stable.
- Cost (raised by Claude): a release is supported for about 13 months and OVH's newest image, Fedora 44, ends in May 2027, so a release upgrade is due at least once a year. It is triggered by a merge (Claude's proposal).

## Start on Fedora 45 (2026-12-16)

- Decision: `fedora_release` is 45 from the first run; the server upgrades itself from OVH's Fedora 44 image. Decided by: Ahmed.
- Why: support until 2027-12-08 instead of May 2027, and the upgrade is proven before there is data.
- Later releases still wait for a merge.
