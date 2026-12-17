# my-cloud

A cheap personal cloud on one VPS, managed from this repository. It starts with [Wiki.js](https://js.wiki) as a self-hosted Notion alternative that AI assistants can use over MCP, and is meant to take more apps later.

**Status:** in progress. The backup system is built and tested against Cloudflare R2. The server setup and the wiki come next; see the [plan](design/plans/wiki-hosting/plan.md).

## How it works

| Part | Choice |
|---|---|
| Server | one Fedora VPS that updates and reboots itself |
| Apps | Docker Compose: nginx with Let's Encrypt certificates, Wiki.js and one shared PostgreSQL 18 |
| Changes | the server applies `main` to itself with `ansible-pull` |
| Backups | [Barman](https://pgbarman.org) ships the Postgres log to R2 at least once a minute while there are changes, plus a full backup every day |
| Secrets | committed here, encrypted with [SOPS](https://getsops.io) and [age](https://age-encryption.org) |
| DNS | OpenTofu, with encrypted state in R2 |

High availability is not a goal. Losing the server should cost about a minute of data and some hours of downtime.

The backup bucket is locked for 14 days, and the server's token can't lift the lock. A stolen server can't delete or overwrite its backups. [What was tested on R2](design/plans/wiki-hosting/reports/r2-proof.md) has the details.

## Layout

| Path | Holds |
|---|---|
| `stack/postgres/` | the Postgres image with its backup and restore commands |
| `infra/` | OpenTofu configuration for DNS |
| `ansible/`, `secrets/` | encrypted secrets; the server can read only the one in `ansible/` |
| `scripts/`, `tests/` | repository checks and tests |
| `design/plans/` | designs, plans and decisions |

## Development

You need [mise](https://mise.jdx.dev) and Docker.

```sh
mise install
mise run check
```

The check runs the linters and tests, including a full backup and restore against a local S3 store.

With access to the secrets, the same tests run against a real R2 bucket:

```sh
mise exec -- sops exec-env secrets/admin.sops.env 'bats tests/backup-roundtrip.bats tests/r2-lock.bats'
```

## Using it yourself

This is a personal setup, not a product: the domain, bucket names and keys are mine. To reuse it, put your own age keys in `.sops.yaml`, replace both encrypted files, and change the names in `infra/`.

## License

[GPL-3.0](LICENSE)
