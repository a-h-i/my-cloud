#!/usr/bin/env bats

load backup-helpers

setup_file() { lose_a_server; }

teardown_file() { clean_up; }

@test "a row written after the base backup survives losing the server" {
  restore second
  start_postgres second "$RUN-second"
  [ "$(sql second 'select v from t order by v')" = $'after\nbefore' ]
}

@test "a base backup writes every file once, as a locked bucket requires" {
  [ -z "${TEST_S3_ENDPOINT:-}" ] || skip "R2 keeps no versions to count; its lock refuses a second write"
  run s3_python "
versions = client.list_object_versions(Bucket=bucket, Prefix='$RUN-first/base/')['Versions']
keys = [v['Key'] for v in versions]
print(len(keys) > 1, sorted({k for k in keys if keys.count(k) > 1}))"
  [ "$output" = "True []" ]
}

@test "restore to a time leaves out later rows" {
  restore third "$BETWEEN"
  start_postgres third "$RUN-third"
  [ "$(sql third 'select v from t order by v')" = before ]
}

@test "restore-into refuses a non-empty directory" {
  in_image busy unused --rm -u postgres -- sh -c 'mkdir -p /var/lib/postgresql/18/docker && touch /var/lib/postgresql/18/docker/x'
  run restore busy
  [ "$status" -eq 1 ]
  [[ "$output" == *"/var/lib/postgresql/18/docker is not empty"* ]]
}

@test "assert-empty-archive fails for a name that has backups and passes for a new one" {
  run in_image empty "$RUN-first" --rm -u postgres -- assert-empty-archive
  [ "$status" -eq 1 ]
  [[ "$output" == *"$RUN-first already has backups"* ]]
  in_image empty "$RUN-unused" --rm -u postgres -- assert-empty-archive
}

@test "ensure-db twice keeps one role, and the owner can create ltree and pg_trgm" {
  start_postgres fresh "$RUN-fresh"
  for password in one two; do
    echo "$password" | docker exec -i "$RUN-fresh" ensure-db wiki
  done
  [ "$(sql fresh "select count(*) from pg_roles where rolname = 'wiki' and not rolsuper")" = 1 ]
  docker exec -e PGPASSWORD=two "$RUN-fresh" \
    psql -h "$RUN-fresh" -U wiki -v ON_ERROR_STOP=1 -c 'create extension ltree' -c 'create extension pg_trgm' wiki
}

# archive_when_refused FILE_CONTENT: archive a log file, then archive FILE_CONTENT under its name in a store that refuses overwrites.
archive_when_refused() {
  local server="$RUN-refused-$1"
  # shellcheck disable=SC2016
  in_image refused "$server" --rm -u postgres -- bash -c '
    cd "$(mktemp -d)"
    wal=000000010000000000000001
    echo first >"$wal"
    archive-wal "$PWD/$wal" || exit 99
    echo "$1" >"$wal"
    mkdir bin
    printf "#!/bin/sh\necho ObjectLockedByBucketPolicy >&2\nexit 4\n" >bin/barman-cloud-wal-archive
    chmod +x bin/barman-cloud-wal-archive
    PATH="$PWD/bin:$PATH" archive-wal "$PWD/$wal"
  ' _ "$1"
}

@test "a refused upload counts as archived when the stored file is the same" {
  archive_when_refused first
}

@test "a refused upload fails when the stored file differs" {
  run archive_when_refused second
  [ "$status" -eq 4 ]
}

@test "a refused upload fails when nothing is stored" {
  # shellcheck disable=SC2016
  run in_image refused "$RUN-refused-none" --rm -u postgres -- bash -c '
    cd "$(mktemp -d)"
    echo first >000000010000000000000001
    mkdir bin
    printf "#!/bin/sh\nexit 4\n" >bin/barman-cloud-wal-archive
    chmod +x bin/barman-cloud-wal-archive
    PATH="$PWD/bin:$PATH" archive-wal "$PWD/000000010000000000000001"
  '
  [ "$status" -eq 4 ]
}

@test "restore-wal reports a missing log file with 1, and an unreachable store so that Postgres stops" {
  run in_image wal "$RUN-first" --rm -u postgres -- restore-wal 0000000100000000000000FF /tmp/wal
  [ "$status" -eq 1 ]
  run in_image wal "$RUN-first" --rm -u postgres -e BACKUP_ENDPOINT=http://127.0.0.1:9 -- restore-wal 000000010000000000000001 /tmp/wal
  [ "$status" -eq 255 ]
}

@test "a server restored to a time can itself be restored to its newest data" {
  restore timed "$BETWEEN"
  start_postgres timed "$RUN-timed"
  docker exec -u postgres "$RUN-timed" base-backup
  sql timed "insert into t values ('newest')"
  sql timed "select pg_switch_wal()"
  for _ in $(seq 60); do
    [ "$(sql timed "select count(*) from pg_ls_archive_statusdir() where name like '%.ready'")" != 0 ] || break
    sleep 1
  done
  in_image last "$RUN-last" --rm -u postgres -- restore-into /var/lib/postgresql/18/docker "$RUN-timed"
  start_postgres last "$RUN-last"
  [ "$(sql last 'select v from t order by v')" = $'before\nnewest' ]
}
