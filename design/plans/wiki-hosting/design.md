# Personal cloud, first version: Wiki.js on one VPS

Status: approved by Ahmed, 2026-12-16; moved from Backblaze B2 and Pulumi to Cloudflare R2 and OpenTofu on 2026-12-17.
Items marked **(Claude's call)** were filled in by Claude and not discussed; correct any of them.

## Intent

Ahmed wants a cheap home for his own services and tools, starting with a Notion-style wiki that is open source and that AI assistants can read and write over MCP. Later services are decided as needs arise (project planning and n8n were named).

## Goals

1. Wiki.js 3.x at `https://wiki.ahm3dhisham.com`, reachable from the internet.
2. Claude Code and claude.ai can search, read, create and update pages through the built-in MCP server.
3. Everything hosted is backed up off-site. At most about 1 minute of data is lost if the server disappears.
4. Around EUR 4 to 5 a month before VAT.
5. The server is managed from this repository: merging to `main` is how it changes.
6. A second app can be added without redesigning anything.

## Non-goals

- High availability or fast recovery. Hours of downtime during a rebuild are fine.
- Installing n8n or a planning tool now.
- Kubernetes, a hosting panel (Coolify, Dokploy), a metrics stack, single sign-on.

## Anti-goals

- A backup nobody has restored.
- A compromised server being able to destroy its own backups.
- The wiki holding the only copy of the instructions for rebuilding the wiki.
- A public instance that falls behind on security releases. Wiki.js published 12 advisories on 2026-12-15, 6 of them high severity.

## Approaches considered

| | Trade-off | Outcome |
|---|---|---|
| 1. Docker Compose, shared Postgres, log shipping to object storage | Least to run; apps must keep state in Postgres or object storage | **Picked** |
| 2. Compose on ZFS, snapshots replicated every minute to a second VPS | Covers any app; needs a second server | Rejected: cost and upkeep |
| 3. Single-node k3s, Flux, CloudNativePG | Familiar GitOps; more memory and upkeep | Rejected: too much for a few apps |

Backup tool: Barman's cloud scripts (Ahmed's suggestion) over pgBackRest. Same data loss. CloudNativePG uses Barman, which keeps a later move to Kubernetes open. Given up: incremental backups and encryption before upload.

GitOps tool: `ansible-pull`, which covers the whole server with one tool. Rejected: doco-cd (containers only, so the OS would still need Ansible) and k3s with Flux (memory and upkeep).

## Decided

- Fedora, with automatic updates and reboots.
- Docker Compose on one VPS: Hetzner Cloud, 2 vCPU, 4 GB RAM, at least 40 GB disk, with a public IPv4 address. Resize when memory runs short.
- One PostgreSQL shared by all apps.
- Barman cloud scripts to a Cloudflare R2 bucket in the EU jurisdiction, with a 14-day bucket lock.
- OpenTofu for DNS, with encrypted state in R2. The R2 buckets, their locks and their tokens are made in the Cloudflare dashboard.
- Files go to Postgres or to object storage. No restic until an app needs it.
- All secrets are in this repository, encrypted with SOPS.
- Login and 2FA required, no anonymous reading, updates applied automatically.
- The server pulls its configuration from this repository with `ansible-pull`.
- A new repository for this.

## Design

### Repository

- This repository, `a-h-i/my-cloud` on GitHub, public and licensed under GPL v3. Encrypted secrets and their full history are therefore public: a leaked key exposes every version it could decrypt, so the secrets themselves must then be replaced.
- It holds the host setup, the Compose files, the backup and restore scripts, the DNS record and the runbooks.
- All secrets are committed to this repository, encrypted with SOPS and age, in two groups:

  | Group | Holds | Can be decrypted by |
  |---|---|---|
  | Server | what the running server needs: database passwords, its limited R2 key, alert URLs | the server's key and Ahmed's key |
  | Admin | the state and test bucket tokens, AWS, the state passphrase, the server's own age key | Ahmed's key only |

- The server pulls the whole repository, so an admin secret it could decrypt would let a compromised server delete its own backups. A repository check fails when an admin file lists the server's key.
- Every other path is encrypted to Ahmed's key by a catch-all rule, so none is left out.
- Outside the repository: Ahmed's age key and his GitHub login, which are needed to read the repository at all.
- OpenTofu keeps its state in its own R2 bucket in the EU, `my-cloud-tofu-state`. State and plan files are encrypted by OpenTofu itself, with a passphrase kept in the admin secrets; it refuses to write them unencrypted. SOPS can't encrypt the state directly, because OpenTofu reads and writes it remotely on every run.
- The state bucket has no lock, since every run overwrites the state, and R2 keeps no older versions. Losing it means importing the DNS record, not losing data.

### Server

- Ordered by hand in an EU location. Runs Fedora 45, supported until 2027-12-08. Hetzner has a Fedora 45 image, so the first setup run needs no upgrade. SELinux is set to enforcing; Hetzner's image starts permissive.
- SSH as root, with keys only. Open ports: 22, 80, 443. Docker bypasses host firewall rules for published ports, so only the reverse proxy publishes any.
- All package updates install every night with `dnf5-automatic`, and the server reboots itself when an update needs it. Every container comes back on its own after a reboot.
- Those updates never move to the next Fedora release, and each release gets updates for about 13 months. The release number is therefore set in Git: merging a higher number makes the server upgrade itself and reboot. Renovate proposes it, Ahmed merges it, and an alert starts 60 days before support ends.

### GitOps

- One Ansible playbook describes the whole server: system packages, SSH, firewall, Docker, the Compose stack, timers and alerts. The server runs it on itself with `ansible-pull`.
- Every 5 minutes it checks `main` and applies a new commit. Once an hour it applies the playbook even without a new commit, which reverts manual changes and retries a failed run.
- The repository is public, so the server reads it without a key. GitHub holds no login to the server.
- Anyone who can push to `main` controls the server, so the GitHub account needs strong 2FA. A rule on `main` requires a pull request with a passing check.
- **Bootstrap, by hand, once per server:** install Ansible, place the server's age key, run `ansible-pull` the first time.
- **An empty database is never created silently.** On a server without Postgres data, the playbook stops until told either to start fresh or to restore. Otherwise a rebuilt server would come up with an empty wiki.
- **Not managed by the loop:** ordering the VPS; DNS, which is OpenTofu run from the workstation; the R2 buckets, made in the dashboard; settings made inside Wiki.js, which live in its database and are backed up with it.

### Containers

| Container | Role |
|---|---|
| nginx | HTTPS and routing; the only published ports (80 and 443, no HTTP/3) |
| certbot | gets and renews Let's Encrypt certificates; runs from a timer, not permanently |
| Wiki.js | `ghcr.io/requarks/wiki`, exact version pinned; reachable only through nginx |
| PostgreSQL 18 | Custom image built on the server: the official one, version pinned, plus `barman-cli-cloud`; never published |

- Each app has its own database and role in the shared Postgres. No app uses the superuser.
- Wiki.js needs the `ltree` and `pg_trgm` extensions, created ahead of time if its role may not create them.
- Wiki.js pages and uploads are stored in Postgres (checked in the 3.10.0 source). Its data directory is a cache and is not backed up. No Git or disk storage target is enabled.

### Certificates

- certbot proves control of the name over port 80: nginx serves the challenge files that certbot writes to a shared folder. The server therefore needs no DNS credentials.
- nginx can't start HTTPS without a certificate, so the first run gives it a temporary self-signed one, which certbot's replaces.
- A timer tries to renew twice a day, and nginx reloads when a certificate changed.
- The `wiki` check also fails when the certificate has under 14 days left, so a broken renewal raises an alert before visitors notice.
- certbot registers with an address from the encrypted server secrets (`acme_email`).

### Wiki access

- Local accounts with self-registration off. 2FA is enforced at group level. The guests group has no read permission.
- "Trust X-Forwarded-* Proxy Headers" is on, since nginx sits in front.
- MCP is enabled, with its move, delete and upload tools left off (the default).
- Claude Code uses a personal access token limited to the MCP scope and page read/write. claude.ai uses the built-in OAuth.
- AI access goes through a normal account, not the administrator **(Claude's call)**.
- No outgoing email. A lost login is recovered from the server **(Claude's call)**.

### Backups

- **Continuous:** Postgres archives its log with `barman-cloud-wal-archive`, compressed, with `archive_timeout` at 60 seconds.
- **Daily:** one full backup with `barman-cloud-backup`, compressed.
- **Location:** Cloudflare R2, EU jurisdiction, a separate provider from the server. It is Ahmed's existing account, protected with 2FA: whoever controls that account can remove the lock.
- **Protection:** a bucket lock of 14 days on every object. Until then R2 refuses to delete or overwrite it. The server's R2 token is "Object Read & Write" on that one bucket, which can't change the lock. No token in this repository can: that takes Ahmed's Cloudflare login.
- **What the lock does not stop:** a compromised server can still add bad files under new names: a false newer backup, or log files whose names the real ones will need, which stops archiving and raises an alert. Backups made before the compromise are intact, so the runbook restores to a time before it, after checking when the chosen backup was uploaded.
- **Repeated uploads:** Postgres archives a log file again when it did not learn that the first upload succeeded, and R2 refuses the overwrite. `archive-wal` counts that as archived only when the stored file is identical.
- **Expiry:** a bucket lifecycle rule deletes files at 15 days, so the server never deletes anything. If backups stop, this rule eventually removes the old ones, which is why alerts are required.
- **Encryption:** R2's server-side encryption with keys managed by Cloudflare **(Claude's call)**. A customer-held key is possible, but losing it loses every backup.
- **After a restore:** the rebuilt server archives under a new Barman server name, so two histories never mix.
- **R2 compatibility:** proven on 2026-12-17, with two adaptations (`reports/r2-proof.md`): `backup.info` is uploaded once instead of twice, and a refused repeat of an identical log file counts as archived. Barman runs with `AWS_REQUEST_CHECKSUM_CALCULATION` and `AWS_RESPONSE_CHECKSUM_VALIDATION` set to `when_required` and without object tags, which R2 does not support. pgBackRest also rewrites its info files, so the fallback is a store whose lock keeps versions, such as B2.

### Restore checks

- **Weekly, automatic:** restore the latest backup into a throwaway container, replay the log, check that the wiki's pages are there and that the newest data is recent.
- **Once before real use, by hand:** rebuild from nothing on another machine, using only the repository, Ahmed's age key and R2.
- The rebuild runbook lives in the repository, never only in the wiki.

### Updates

- Image versions are pinned in Git. Renovate opens a pull request for each newer version and merges minor and patch releases itself once the repository's checks pass. Major versions wait for Ahmed.
- Renovate runs as a GitHub workflow every 3 hours **(Claude's call)**: hourly runs could use up the free Actions minutes of a private repository.
- Before the playbook changes an app's image, it dumps that app's database. Afterwards it checks that the app answers, and alerts if not.
- Ahmed decides whether to roll back **(Claude's call)**: revert the version in Git and, if the schema changed, restore that app's dump, which loses its edits since the update. Restoring the shared Postgres to a point in time would rewind every app, so it is kept for losing the server or the database.

### Alerts

An external heartbeat service (Healthchecks.io free tier) emails Ahmed when an expected ping does not arrive **(Claude's call)**. Pings: log archiving healthy (every few minutes), daily backup, weekly restore check, successful playbook run, system updates, and the wiki answering over HTTPS at its public address (every 5 minutes). Disk usage is part of the first, because failed archiving makes Postgres keep its log until the disk fills.

### DNS

The `wiki` record is managed by a small OpenTofu configuration in this repository. It looks up the existing Route 53 zone. The `personal-website` Pulumi stack keeps the records it has **(Claude's call)**.

### Rule for adding an app

An app is added only when its state has a home:

1. Postgres, in its own database: covered already.
2. Object storage, when the app supports it: its own bucket, with a lock if the app never overwrites files. R2 keeps no older versions, so an app that does overwrite needs a separate backup.
3. Local disk only: add restic for it first, and accept about 15 minutes of loss.

n8n fits 1 with its binary data mode set to `database`. Its encryption key goes into the encrypted secrets.

## Done when

1. The wiki is served over HTTPS, and a signed-out visitor sees only the login page.
2. An account without 2FA cannot use the wiki.
3. Claude Code and claude.ai each find, create and update a page.
4. A page edited, then followed by the loss of the server two minutes later, is present after a restore.
5. The server's R2 token fails to delete, overwrite or unlock a backup, and a restore to an earlier time works after that token has added a false newer backup.
6. The weekly restore check has passed, and stopping the log archiving triggers an email.
7. The manual rebuild has been done once by following the runbook.
8. A merged change reaches the server without anyone logging in, and a manual change to a managed file is reverted within the hour.
9. A Renovate update is merged and deployed without anyone's help.

## Left to the builder

Script languages, file layout, nginx configuration, Postgres tuning for 4 GB, timer schedules, the repository's checks, and how the checks are written.
