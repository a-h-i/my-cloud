# Backups on R2: proof (2026-12-17)

Result: Barman 3.21.0 backs up to, archives to and restores from a locked R2 bucket, with two adaptations.

Run against `my-cloud-backup-test` (EU jurisdiction, 1-day lock) with its own "Object Read & Write" token:

`mise exec -- sops exec-env secrets/admin.sops.env 'bats tests/backup-roundtrip.bats tests/r2-lock.bats'`

| Checked | Result |
|---|---|
| A row written after the base backup survives killing the server and deleting its volume | passes |
| Restore to a chosen time | passes |
| Deleting or overwriting any file of a backup | refused, `ObjectLockedByBucketPolicy`; files unchanged |
| Changing the expiry rules | refused, `AccessDenied` |
| Archiving the same log file twice; a different file under that name | accepted; refused |
| A false newer backup | a plain restore fails; a restore to a time before it works |
| Each token on the other two buckets | refused, `AccessDenied` |
| OpenTofu state in R2 | encrypted; locking and apply work |

Production bucket `my-cloud-backup`: a file `lock-check` can't be deleted or overwritten, and R2 reports that it expires 15 days after upload. The length of the lock can't be read with this token.

## Adaptations

- `backup.info`: Barman uploads it at the start of a backup and again at the end, and the lock refuses the second write. `barman-backup-write-once` skips the first. Barman ignores unfinished backups when restoring, so nothing is lost. It replaces a private Barman method; a local test counts the writes, so an incompatible Barman version fails the repository's checks.
- Repeated log files: `archive-wal` counts a refused upload as archived when the stored file is identical.

pgBackRest is no fallback on R2: it also rewrites its info files. If Barman stops working here, the alternative is a store whose lock keeps versions, such as B2.
