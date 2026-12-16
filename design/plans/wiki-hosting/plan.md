# Wiki hosting Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wiki.js at `https://wiki.ahm3dhisham.com` on one self-updating Fedora VPS that applies this repository to itself and loses at most about 1 minute of data.

**Architecture:** `ansible-pull` applies one playbook to the server it runs on. Docker Compose runs Caddy, Wiki.js and a shared PostgreSQL whose image carries Barman's cloud scripts and ships its log to a locked Backblaze B2 bucket. Pulumi, run from the workstation, owns the bucket, its keys and the DNS record.

**Tech Stack:** Fedora 45, Ansible, Docker (`moby-engine`, `docker-compose`), PostgreSQL 18, Barman 3.21, Caddy 2, Wiki.js 3.10, Pulumi (TypeScript), SOPS with age, mise, bats, Renovate.

**Spec:** `design/plans/wiki-hosting/design.md`

## Global Constraints

- Every secret is committed, encrypted with SOPS. `secrets/admin.sops.env` is encrypted to Ahmed's age key only; `ansible/secrets.sops.yaml` to Ahmed's and the server's keys.
- Only Caddy publishes ports (80, 443/tcp, 443/udp). Host ports open: 22, 80, 443.
- `archive_timeout = 60`. B2: governance lock 14 days, hide at 15 days, delete 1 day after hiding.
- The server's B2 key has exactly `listBuckets`, `listFiles`, `readFiles`, `writeFiles`, plus `readBucketEncryption` if Barman proves to need it. Never `deleteFiles` or `bypassGovernance`.
- Barman runs with `AWS_REQUEST_CHECKSUM_CALCULATION=when_required` and `AWS_RESPONSE_CHECKSUM_VALIDATION=when_required`, and never with tag options.
- Images are pinned to an exact version and digest. No `latest`, no floating major tag.
- SELinux stays enforcing; bind mounts carry `:Z`.
- Comments are one line, describing the code as it is. Commits follow Conventional Commits and are pushed; nothing is committed on `main`.
- Server paths: checkout `/var/lib/my-cloud/repo`, state `/var/lib/my-cloud`, data and rendered files `/srv/my-cloud`, server age key `/etc/my-cloud/age.key`, deploy key `/etc/my-cloud/deploy_key`.

## Review Focus

1. B2 rejects uploads (wrong key, outage): Postgres keeps serving, and an alert goes out before the disk fills. Pinned in Task 6.
2. A merged commit breaks the playbook: the apps keep running, an alert goes out, and the next good commit applies by itself. Pinned in Task 7.
3. A rebuilt server still has the old backup name: it refuses to start archiving instead of mixing two histories. Pinned in Task 2.
4. A new Wiki.js version never becomes ready: the run fails and alerts, and a dump from just before the update exists. Pinned in Task 5.
5. The server reboots on its own at night: every container and timer comes back without a login. Pinned in Task 5.

## Needed from Ahmed

| Before task | What |
|---|---|
| 1 | Run `age-keygen -o ~/.config/sops/age/my-cloud.txt` for a new personal key and save the file's content in the password manager. The key now in `~/.config/sops/age/keys.txt` is in `apadua-gitops`, so this plan doesn't use it. |
| 3 | A Backblaze account **created in the EU Central region** (the region is fixed at sign-up), its master key, and an AWS access key limited to the `ahm3dhisham.com` zone |
| 6 | A Healthchecks.io account and its ping key |
| 8 | The Renovate GitHub App from autark8s installed on `my-cloud`, and its private key |
| 9 | The OVH VPS-1 ordered with Fedora 44 and an SSH key |

## Files

| Path | Responsibility |
|---|---|
| `mise.toml`, `scripts/check`, `.github/workflows/check.yaml` | pinned tools and the one check command, locally and in CI |
| `.sops.yaml`, `scripts/check-recipients` | who can decrypt what, and the check that enforces it |
| `infra/` | Pulumi: B2 buckets and keys, DNS record |
| `stack/compose.yaml`, `stack/Caddyfile` | the containers |
| `stack/postgres/` | Postgres image, its configuration, backup and restore commands |
| `ansible/site.yml`, `ansible/vars.yml`, `ansible/roles/{base,stack,jobs,gitops}` | the server |
| `scripts/bootstrap`, `scripts/recover-versions` | first run on a new server; recovery from hidden or overwritten backups |
| `tests/` | bats tests, backup round trip, local Fedora VM |
| `docs/runbooks/` | bootstrap, rebuild, rollback, wiki settings |

Pull requests: Tasks 1-3 (backups proven), 4-7 (the server), 8 (Renovate), 9-10 (runbooks and fixes from going live). Each is merged before the next starts.

---

### Task 1: Repository checks and secrets

**Files:**
- Create: `mise.toml`, `.sops.yaml`, `scripts/check`, `scripts/check-recipients`, `.github/workflows/check.yaml`, `secrets/admin.sops.env`, `ansible/secrets.sops.yaml`
- Test: `tests/check-recipients.bats`

**Interfaces:**
- Produces: `mise run check` (runs `scripts/check`); `scripts/check-recipients [ROOT]`, exit 1 with one line per problem.

- [ ] **Step 1: Write the failing tests** in `tests/check-recipients.bats`, each building a fixture root with throwaway age keys:
  - `admin file encrypted to the server key fails`: status 1, output contains `secrets/admin.sops.env: encrypted to the server key`
  - `unencrypted *.sops.* file fails`: status 1, output contains `not encrypted`
  - `server file missing Ahmed's key fails`: status 1
  - `correct recipients pass`: status 0, no output
- [ ] **Step 2:** `bats tests/check-recipients.bats`. Expected: 4 failures, command not found.
- [ ] **Step 3:** Generate the server's age key; save it in the password manager. Write `.sops.yaml` with the two rules from Global Constraints, and `scripts/check-recipients`, which reads the expected keys from `.sops.yaml` and the actual ones from each tracked `*.sops.*` file. Everything under `secrets/` is admin.
- [ ] **Step 4:** `bats tests/check-recipients.bats`. Expected: 4 passes.
- [ ] **Step 5:** Set `SOPS_AGE_KEY_FILE` to `~/.config/sops/age/my-cloud.txt` in `mise.toml`. Write `scripts/check`: shellcheck, hadolint, ansible-lint, actionlint, `docker compose config -q`, `check-recipients` and bats, each skipped when its files don't exist yet. `check.yaml` runs it on pull requests, with actions pinned by SHA.
- [ ] **Step 6:** `mise run check`. Expected: exit 0. Commit: `chore: add checks and encrypted secrets`.

### Task 2: Postgres image that backs up and restores

**Files:**
- Create: `stack/postgres/Dockerfile`, `stack/postgres/postgresql.conf`, `stack/postgres/bin/{archive-wal,restore-wal,base-backup,restore-into,assert-empty-archive,ensure-db}`
- Test: `tests/backup-roundtrip.bats`, `tests/compose.backup.yaml`

**Interfaces:**
- Consumes: environment `BACKUP_ENDPOINT`, `BACKUP_BUCKET`, `BACKUP_SERVER`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`.
- Produces, all on the image's `PATH`:
  - `archive-wal PATH` and `restore-wal NAME DEST`, used as `archive_command` and `restore_command`
  - `base-backup`
  - `restore-into DIR SOURCE_SERVER [TARGET_TIME]`: restores the newest backup usable for that time and sets up replay; refuses a non-empty `DIR`
  - `assert-empty-archive`: exit 1 when `BACKUP_SERVER` already has data
  - `ensure-db NAME`: creates role and database `NAME`, owner `NAME`, password from stdin; safe to repeat

- [ ] **Step 1: Write the failing tests**, run against SeaweedFS (`chrislusf/seaweedfs:4.55`) with `tests/compose.backup.yaml`:
  - `a row written after the base backup survives losing the server`: insert `before`, run `base-backup`, insert `after`, wait 70 s, `docker kill` Postgres and delete its volume, run `restore-into`, start; `select v from t order by v` returns `after` and `before`
  - `restore to a time leaves out later rows`
  - `restore-into refuses a non-empty directory`: status 1
  - `assert-empty-archive fails for a name that has backups`: status 1, output names the server
  - `ensure-db twice keeps one role, and the owner can create ltree and pg_trgm`
- [ ] **Step 2:** `bats tests/backup-roundtrip.bats`. Expected: 5 failures, image missing.
- [ ] **Step 3:** Write the image from `postgres:18.4-trixie` with `barman-cli-cloud` and `python3-zstandard` from PGDG (already configured in the base image), Barman pinned to `3.21.0-1.pgdg13+1`. Backups and log files use `--zstd`. `postgresql.conf`: `archive_mode=on`, `archive_timeout=60`, `shared_buffers=256MB`, `max_connections=60`.
- [ ] **Step 4:** `bats tests/backup-roundtrip.bats`. Expected: 5 passes.
- [ ] **Step 5:** Commit: `feat(postgres): back up to and restore from object storage`.

### Task 3: B2, and the proof that backups work there

This is the gate from the design. If Steps 4 to 6 can't be made to pass with Barman, stop and tell Ahmed before switching to pgBackRest.

**Files:**
- Create: `infra/{Pulumi.yaml,Pulumi.production.yaml,index.ts,package.json}`, `scripts/recover-versions`
- Modify: `ansible/secrets.sops.yaml`, `secrets/admin.sops.env`
- Test: `tests/b2-lock.bats`

**Interfaces:**
- Produces: stack outputs `bucket`, `testBucket`, `serverKeyId`, `serverKey`, `recoveryKeyId`, `recoveryKey` (keys as secrets); `scripts/recover-versions SOURCE_SERVER BEFORE_TIME DEST_SERVER`, which copies each object's newest version from before that time to the prefix `DEST_SERVER`.

- [ ] **Step 1:** Put the B2 master key, AWS key and Pulumi token in `secrets/admin.sops.env` under the variable names their tools read, so every run is `sops exec-env secrets/admin.sops.env 'pulumi -C infra up'`.
- [ ] **Step 2:** Add the provider with `pulumi package add terraform-provider backblaze/b2 0.15.0` and write `index.ts`:
  - `a-h-i-cloud-backup`: private, SSE-B2, lock and lifecycle from Global Constraints, unfinished uploads cancelled after 1 day
  - `a-h-i-cloud-backup-test`: the same with a 1-day lock, hide at 2 days
  - a server key and a recovery key per bucket; the recovery key adds `readFileRetentions` and still lacks `deleteFiles`
  - the `A` record `wiki`, only when config `serverIpv4` is set
- [ ] **Step 3:** `pulumi preview` shows 2 buckets and 4 keys and no DNS change; then `pulumi up`. Copy the production server key to `ansible/secrets.sops.yaml` and the recovery key to `secrets/admin.sops.env`.
- [ ] **Step 4:** Run `tests/backup-roundtrip.bats` with the test bucket's endpoint and server key. Expected: 5 passes.
- [ ] **Step 5: Write** `tests/b2-lock.bats`, against the test bucket:
  - `the server key cannot delete a locked version`: `delete-object --version-id` is refused and the version is still listed
  - `the server key cannot shorten the lock`
  - `a backup hidden and overwritten by the server key is recovered`: hide the newest base backup, overwrite one log file with garbage, run `recover-versions` with the recovery key, `restore-into` from the recovered name, and find the expected row
- [ ] **Step 6:** Implement `recover-versions` and run the file. Expected: 3 passes.
- [ ] **Step 7:** Record the results in `design/plans/wiki-hosting/reports/b2-proof.md`. Commit: `feat(infra): add locked backup buckets and their keys`.

### Task 4: A Fedora server that updates itself

**Files:**
- Create: `ansible/site.yml`, `ansible/vars.yml`, `ansible/roles/base/`, `tests/vm/{up,down,ssh,apply}`
- Test: `tests/vm/base.bats`

**Interfaces:**
- Produces: `ansible/vars.yml` with `fedora_release: 45`, `wiki_host`, `backup_server_name: cloud-1`, `apps: [wiki]`; `tests/vm/apply [ANSIBLE_ARGS]`, which copies the working tree into a fresh Fedora Cloud VM (2 vCPU, 4 GB, libvirt; release 45, or 44 with `tests/vm/up 44`) and runs the playbook there against the test bucket. `site.yml` loads `ansible/secrets.sops.yaml` with `community.sops.load_vars`, or the file in `secrets_file`.

- [ ] **Step 1: Write the failing tests** in `tests/vm/base.bats`:
  - `a second run changes nothing`: the recap says `changed=0`
  - `password and root logins are off`: `sshd -T` shows `passwordauthentication no` and `permitrootlogin no`
  - `updates install and reboot when needed`: `/etc/dnf/automatic.conf` has `apply_updates = yes` and `reboot = when-needed`, and `dnf5-automatic.timer` is enabled
  - `SELinux is enforcing`
  - `only ssh, http and https are open in firewalld`
- [ ] **Step 2:** `tests/vm/up && bats tests/vm/base.bats`. Expected: failures.
- [ ] **Step 3:** Write the `base` role: packages `moby-engine`, `docker-compose`, `docker-buildx`, `age`, `ansible`, `dnf5-plugin-automatic` from Fedora; `sops` 3.13.3 from its GitHub release, checked against the published checksums; an sshd drop-in validated with `sshd -t`; firewalld; `dnf5-automatic.timer` at 03:00 UTC; Docker enabled, with logs capped at 3 files of 10 MB per container.
- [ ] **Step 4:** Add the release upgrade as the playbook's first task: when the running release is lower than `fedora_release`, `dnf5 system-upgrade download` to it and reboot into the upgrade, which ends that run. Skipping a release, or a lower number, fails with a message.
- [ ] **Step 5:** `bats tests/vm/base.bats`. Expected: passes. Then `tests/vm/up 44` and apply twice. Expected: the first run brings the VM back on Fedora 45, the second sets it up, and the tests pass.
- [ ] **Step 6:** Commit: `feat(server): set up Fedora with automatic updates and reboots`.

### Task 5: The wiki stack

**Files:**
- Create: `stack/compose.yaml`, `stack/Caddyfile`, `ansible/roles/stack/`
- Test: `tests/vm/stack.bats`

**Interfaces:**
- Consumes: the image commands from Task 2; `apps` and `backup_server_name` from Task 4.
- Produces: compose project `my-cloud` with services `caddy`, `postgres`, `wiki`; Postgres data in `/srv/my-cloud/postgres`; dumps in `/srv/my-cloud/dumps/APP-OLDVERSION-TIME.dump`, newest 5 kept per app. Playbook variable `database_init`, unset by default: `fresh`, or `restore` with `restore_from=SERVER_NAME` and optional `restore_time`.

- [ ] **Step 1: Write the failing tests** in `tests/vm/stack.bats`, with `wiki_host=wiki.test` and Caddy's internal certificates:
  - `no data and no database_init stops the playbook`: fails with a message naming both choices; no container running, no data directory
  - `fresh starts the wiki`: `https://wiki.test/_ready` returns 200
  - `fresh refuses a backup name already in use`
  - `restore brings back a page after the VM is destroyed`
  - `only Caddy publishes ports`
  - `everything is back after a reboot`: reboot, then `/_ready` returns 200 within 3 minutes without a login
  - `an app update dumps its database first`: change the wiki from 3.9.0 to 3.10.0; a `wiki-3.9.0-*.dump` exists and `pg_restore -l` reads it
  - `a wiki that never becomes ready fails the run`: use a bad image command; the playbook fails and the dump exists
- [ ] **Step 2:** `bats tests/vm/stack.bats`. Expected: failures.
- [ ] **Step 3:** Write `compose.yaml`: `restart: unless-stopped` everywhere; health checks with `pg_isready` and `/_ready`; Wiki.js gets `DB_PASS_FILE`, and `ADMIN_EMAIL` and `ADMIN_PASS` for its first start. The Caddyfile proxies `{$WIKI_HOST}` to `wiki:3000` and sets HSTS.
- [ ] **Step 4:** Write the `stack` role in this order: database guard, `assert-empty-archive` or `restore-into`, build the image, start Postgres, `ensure-db` for each app, then per app whose image changed: stop it, dump it, start the new version and wait until healthy (5 minutes at most).
- [ ] **Step 5:** `bats tests/vm/stack.bats`. Expected: 8 passes. Record memory use with the wiki idle and during an MCP page write in `reports/memory.md`; tell Ahmed if less than 500 MB is free.
- [ ] **Step 6:** Commit: `feat(stack): run Wiki.js behind Caddy on a shared Postgres`.

### Task 6: Scheduled backups, restore checks and alerts

**Files:**
- Create: `ansible/roles/jobs/`, with `with-ping`, `check-archiving`, `restore-check`, `check-os` and their systemd units
- Test: `tests/with-ping.bats`, `tests/vm/jobs.bats`

**Interfaces:**
- Produces: `with-ping SLUG COMMAND...`: runs the command, pings `https://hc-ping.com/$PING_KEY/SLUG` on success or `SLUG/fail` with the last output lines, and returns the command's status. A failed ping never changes that status.
- Healthchecks, created by hand with these values:

| Slug | Runs | Grace | Fails when |
|---|---|---|---|
| `archiving` | every 5 min | 10 min | a log file has waited over 3 min, the last archive attempt failed, or the disk is over 80% full |
| `base-backup` | daily 02:00 UTC | 2 h | the backup fails |
| `restore-check` | Sunday 04:30 UTC | 3 h | see Step 3 |
| `os` | daily 12:00 UTC | 2 h | the last `dnf5-automatic` run failed, or `SUPPORT_END` in `/etc/os-release` is under 60 days away |
| `apply` | every run of Task 7 | 2 h | the playbook fails |

- [ ] **Step 1: Write the failing tests.** `with-ping.bats`, with a stub `curl`: success pings the slug; failure pings `/fail` and returns the command's status; an unreachable service keeps status 0. `jobs.bats`:
  - `a blocked bucket fails the archiving check within 10 minutes while the wiki still answers`
  - `the restore check passes on good backups and leaves no container or files behind`
  - `the restore check fails when the newest data is over 15 minutes old`
  - `the os check fails 59 days before support ends and passes at 61`
- [ ] **Step 2:** Run both files. Expected: failures.
- [ ] **Step 3:** Implement. `check-archiving` also writes the current time to a one-row table in a database named `ops`. `restore-check` restores the newest backup into a throwaway container with archiving off, then requires every database in `apps` to exist, `wiki.pages` in the `wiki` database to be readable, and the time in `ops` to be under 15 minutes old.
- [ ] **Step 4:** Run both files. Expected: passes. Commit: `feat(jobs): schedule backups and restore checks with alerts`.

### Task 7: The server applies this repository

**Files:**
- Create: `ansible/roles/gitops/` with `my-cloud-apply`, its service and timer; `scripts/bootstrap`
- Test: `tests/my-cloud-apply.bats`, `tests/vm/gitops.bats`

**Interfaces:**
- Produces: `my-cloud-apply [ANSIBLE_ARGS]`, run every 5 minutes under a lock. It compares `main` on GitHub with `/var/lib/my-cloud/applied`, the last commit that succeeded. It runs `ansible-pull --clean` through `with-ping apply` when they differ or the last success is over 55 minutes old. `scripts/bootstrap HOST [ANSIBLE_ARGS]`, run from the workstation, installs Ansible, git, age and sops, places the two keys and runs the first apply. When that run ends in a release upgrade, it waits for the server to come back and applies again with the same arguments.

- [ ] **Step 1: Write the failing tests.** `my-cloud-apply.bats`, with stub `git` and `ansible-pull`:
  - `nothing new within the hour does not run Ansible`
  - `a new commit runs it and records the commit`
  - `a failed run is not recorded and runs again next time`
  - `an hour without changes runs it again`
  - `a second copy exits while the first runs`

  `gitops.bats`, with a local bare repository as origin:
  - `a pushed change arrives within 6 minutes`
  - `a hand-edited managed file is put back by the hourly run`
  - `a broken commit leaves the wiki answering, and the next good commit applies`
- [ ] **Step 2:** Run both files. Expected: failures.
- [ ] **Step 3:** Implement. GitHub's SSH host keys are pinned in a `known_hosts` file from the repository.
- [ ] **Step 4:** Run both files. Expected: passes. Commit: `feat(gitops): apply main to the server every five minutes`.

### Task 8: Renovate

**Files:**
- Create: `renovate.json`, `.github/workflows/renovate.yaml`

- [ ] **Step 1:** Write `renovate.yaml` after autark8s's: every 3 hours and on demand, acting as the GitHub App. Keep the app's private key in `secrets/admin.sops.env` and copy it to the Actions secret with `gh secret set`.
- [ ] **Step 2:** Write `renovate.json`: digests pinned; minor, patch and digest updates merged by Renovate itself once checks pass (`automerge: true`, `platformAutomerge: false`, because GitHub's own auto-merge needs branch protection, which a free private repository lacks); majors left open; a 3-day minimum release age, except for `ghcr.io/requarks/wiki`, which has none. Custom managers cover the Barman package, the `sops` version and `fedora_release` (datasource `endoflife-date`, never merged automatically).
- [ ] **Step 3:** `npx --yes --package renovate renovate-config-validator`. Expected: valid.
- [ ] **Step 4:** Merge, run the workflow by hand, and check that the dashboard issue lists the three images, Barman, sops and Fedora. Commit: `ci: update pinned versions with Renovate`.

A merge waits for the Renovate run after the checks pass, so a wiki release reaches the server within about 6 hours.

### Task 9: Go live

**Files:**
- Create: `docs/runbooks/{bootstrap,wiki-settings}.md`
- Modify: `infra/Pulumi.production.yaml` (`serverIpv4`)

- [ ] **Step 1:** Set `serverIpv4`, run `pulumi up`. Expected: one record created. `dig +short wiki.ahm3dhisham.com` returns the address.
- [ ] **Step 2:** Add the server's read-only deploy key to GitHub, then `scripts/bootstrap HOST -e database_init=fresh`. Expected: the server upgrades from 44 to 45 first, then `https://wiki.ahm3dhisham.com/_ready` returns 200 with a valid certificate.
- [ ] **Step 3:** Set in the admin area, and record in `wiki-settings.md`: Trust X-Forwarded-* on; self-registration off; guests group without read access; 2FA required on every group; API, personal tokens and MCP on, with the asset and destructive MCP tools off; a normal account for daily and AI use.
- [ ] **Step 4:** Check signed out: the home page shows only the login, a known page's URL and `/_mcp` without a token reveal nothing. Check that an account without 2FA is stopped at setup.
- [ ] **Step 5:** Connect Claude Code with `claude mcp add --transport http wiki https://wiki.ahm3dhisham.com/_mcp` and a token limited to MCP and page read/write, and claude.ai as a custom connector. From each: find, create and update a page.
- [ ] **Step 6:** Run every job once by hand. Expected: all five Healthchecks green. Commit: `docs: add the bootstrap and wiki settings runbooks`.

### Task 10: Rebuild drill and acceptance

**Files:**
- Create: `docs/runbooks/{rebuild,rollback}.md`

- [ ] **Step 1:** Write `rebuild.md` (new server, new `backup_server_name` merged first, `database_init=restore`; a section for hidden or overwritten backups using `recover-versions`) and `rollback.md` (revert the version in Git, restore the app's dump).
- [ ] **Step 2:** Edit a page on the live wiki, wait 2 minutes, then follow `rebuild.md` literally on a local VM with only the repository, the password manager and B2. Give the VM its own backup name, so it never writes to the live server's. Expected: the edit is there. Fix every step that was unclear.
- [ ] **Step 3:** Follow `rollback.md` on the VM, from 3.10.0 to 3.9.0. Expected: the pages from before the update are there.
- [ ] **Step 4:** Walk the design's nine "Done when" points and record the evidence for each in `reports/acceptance.md`.
- [ ] **Step 5:** Commit: `docs: add the rebuild and rollback runbooks`.
