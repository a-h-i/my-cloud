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

## Cloudflare R2 instead of Backblaze B2 (2026-12-17)

- Decision: backups go to R2, with the buckets in the EU jurisdiction. Decided by: Ahmed.
- Why: he already has the account, with 2FA; the free tier covers the expected use; R2's lock refuses overwrites as well as deletes, so recovering hidden versions is no longer needed.
- Rejected: B2. It is cheaper per GB above 10 GB, and a backup-only account would keep backups apart from his other Cloudflare use.
- Cost (raised by Claude): R2 refuses a repeated upload of the same log file, which `archive-wal` handles.

## OpenTofu with encrypted state in R2 (2026-12-17)

- Decision: OpenTofu instead of Pulumi, state in R2, encrypted. Decided by: Ahmed.
- How: OpenTofu's own state encryption, with the passphrase in the SOPS admin secrets (Claude's proposal), because SOPS can't encrypt a remote state that OpenTofu reads and writes itself.
- The `personal-website` stack stays on Pulumi.

## Backup tokens are created in the Cloudflare dashboard (2026-12-17)

- Decision: OpenTofu does not create the server's R2 tokens. Decided by: Claude.
- Why: its own token would need the right to create any token in the account.

## Ahmed's age key and the SOPS rules (2026-12-17)

- Decision: Ahmed's new post-quantum key in the default `keys.txt`, and a `.sops.yaml` whose rules leave out no path. Decided by: Ahmed.
- How: a catch-all rule encrypts to his key; `ansible/secrets.sops.yaml` is also encrypted to the server's key (Claude's proposal). The server's private key is stored in the admin secrets.

## R2 buckets are made in the dashboard, with tokens per bucket (2026-12-17)

- Decision: Ahmed creates the buckets in the dashboard, and tokens reach only the buckets he selects. The state bucket is `my-cloud-tofu-state`. Decided by: Ahmed.
- Effect: OpenTofu manages only DNS, and no stored token can remove a lock. The lock and lifecycle rules are recorded in the plan (Task 3 Step 1) instead of in code.
- Replaces: an R2 admin token used by OpenTofu to create the backup buckets.
- Names of the backup buckets (Claude's proposal): `my-cloud-backup`, `my-cloud-backup-test`. One token per bucket (Claude's proposal), so the server can't reach the state.

## A check that the wiki answers (2026-12-17)

- Decision: a sixth check, `wiki`, requests the wiki's public address from the server every 5 minutes. Decided by: Ahmed (Claude's proposal).
- Why: the other checks stay green when only the wiki, Caddy or the certificate is broken.
- All six checks are in one Healthchecks.io project and are created by OpenTofu (Claude's proposal).

## Public repository under GPL v3 (2026-12-17)

- Decision: the repository becomes public, licensed under GPL v3. Decided by: Ahmed.
- Replaces: the private repository decided on 2026-12-16.
- Cost (raised by Claude): the encrypted secrets can be copied and kept by anyone, so a leaked age key means replacing every secret it could read.

## Server tests run in VMs on gobag (2026-12-17)

- Decision: the server setup is tested on `gobag`, where Claude may use sudo. Decided by: Ahmed.
- How: in throwaway VMs on it, never on gobag itself (Claude's proposal), because the tests reboot, upgrade and change SSH and the firewall, and gobag runs other work.

## main is protected, and the deploy key is dropped (2026-12-17)

- Decision: changes to `main` need a pull request with a passing check; no force pushes or deletion. Decided by: Ahmed.
- The server reads the public repository without a deploy key.

## nginx with certbot instead of Caddy (2026-12-17)

- Decision: nginx in front, with Let's Encrypt certificates from certbot. Decided by: Ahmed.
- Replaces: Caddy, which was in the approved design.
- Cost (raised by Claude): renewal, reloads and the first certificate are ours to set up and test.
- HTTP/3 is left out (Claude's proposal): it needs an extra open port and brings a small wiki little.

## Certificates are proven over port 80 (2026-12-17)

- Decision: certbot uses the port 80 challenge and registers with an email address Ahmed chose. Decided by: Ahmed.
- Rejected: DNS TXT records through Route 53. They would allow wildcard certificates and internal-only apps, but need an AWS key on the server.
- The address is kept in the encrypted secrets (Claude's proposal), because the repository is public.

## The Fedora upgrade is not tested (2026-12-17)

- Decision: no VM test for the release upgrade. Decided by: Ahmed.
- Why: upgrading is Fedora's code, not ours. Our check that refuses a wrong release number is still tested.

## Every password is locked (2026-12-17)

- Decision: the playbook locks the password of every account, not only SSH password logins. Decided by: Ahmed.
- Why: the server is reachable from the internet, and keys cover every login it needs.
- Cost: the provider's web console can't log in either; when SSH breaks, its rescue mode is the way in.

## Hetzner Cloud instead of OVH (2026-12-22)

- Decision: the server is a Hetzner Cloud server with Fedora 45. Decided by: Ahmed.
- Why: OVH cancelled the order and has no stock. Hetzner has a Fedora 45 image, so the first run needs no release upgrade.
- Cost: Hetzner's cheapest plans are often sold out; the CPX22, with the same CPU and memory, is 16.49 euros a month.
- It keeps a public IPv4 address (Claude's proposal): `github.com` and `ghcr.io` have no IPv6.

## Root logs in over SSH with a key (2026-12-22)

- Decision: the server is managed as `root`, with keys only. Decided by: Ahmed.
- Why: it is the account Hetzner's images come with, and a user with `sudo` and no password would be no safer.
- Replaces: root logins off, with a `fedora` user.

## Two-factor login is optional (2026-12-22)

- Decision: the wiki doesn't require two-factor login. Decided by: Ahmed.
- Replaces: 2FA required for every group, in the approved design.
- Cost (raised by Claude): an account without it is protected by its password alone, on a public login page.
