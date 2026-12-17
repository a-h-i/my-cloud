#!/usr/bin/env bats
# Runs against a throwaway SeaweedFS, or against the bucket named by TEST_S3_ENDPOINT, TEST_S3_BUCKET,
# TEST_S3_KEY_ID and TEST_S3_KEY.

setup_file() {
  export RUN="my-cloud-test-$RANDOM$RANDOM"
  export IMAGE="my-cloud-postgres:test"
  docker network create "$RUN" >/dev/null
  docker build -q -t "$IMAGE" "$BATS_TEST_DIRNAME/../stack/postgres" >/dev/null || return 0

  export ENDPOINT="${TEST_S3_ENDPOINT:-http://s3:8333}" BUCKET="${TEST_S3_BUCKET:-cloud}"
  export KEY_ID="${TEST_S3_KEY_ID:-test}" KEY="${TEST_S3_KEY:-testsecret}"
  if [ -z "${TEST_S3_ENDPOINT:-}" ]; then start_s3; fi

  start_postgres first "$RUN-first"
  sql first "create table t (v text); insert into t values ('before')"
  docker exec -u postgres "$RUN-first" base-backup
  sleep 2
  export BETWEEN
  BETWEEN=$(sql first "select now()")
  sleep 2
  sql first "insert into t values ('after')"
  sleep 70
  docker kill "$RUN-first" >/dev/null
  docker rm "$RUN-first" >/dev/null
  docker volume rm "$RUN-first" >/dev/null
}

teardown_file() {
  docker ps -aq --filter "name=^$RUN" | xargs -r docker rm -f >/dev/null
  docker volume ls -q --filter "name=^$RUN" | xargs -r docker volume rm >/dev/null
  docker network rm "$RUN" >/dev/null
}

start_s3() {
  docker run -d --name "$RUN-s3" --network "$RUN" --network-alias s3 \
    -e AWS_ACCESS_KEY_ID="$KEY_ID" -e AWS_SECRET_ACCESS_KEY="$KEY" \
    chrislusf/seaweedfs:4.55 server -s3 -dir=/data >/dev/null
  for _ in $(seq 60); do
    if docker exec "$RUN-s3" sh -c "echo 's3.bucket.create -name $BUCKET' | weed shell" 2>&1 | grep -q 'created bucket'; then
      return
    fi
    sleep 1
  done
  return 1
}

# in_image VOLUME BACKUP_SERVER [DOCKER_ARGS...] -- COMMAND...
in_image() {
  local volume="$RUN-$1" server="$2" args=()
  shift 2
  while [ "$1" != -- ]; do args+=("$1") && shift; done
  shift
  docker run --network "$RUN" -v "$volume:/var/lib/postgresql" \
    -e POSTGRES_PASSWORD=test -e BACKUP_SERVER="$server" \
    -e BACKUP_ENDPOINT="$ENDPOINT" -e BACKUP_BUCKET="$BUCKET" \
    -e AWS_ACCESS_KEY_ID="$KEY_ID" -e AWS_SECRET_ACCESS_KEY="$KEY" \
    "${args[@]}" "$IMAGE" "$@"
}

# start_postgres NAME BACKUP_SERVER
start_postgres() {
  in_image "$1" "$2" -d --name "$RUN-$1" -- >/dev/null
  for _ in $(seq 60); do
    if [ "$(docker exec "$RUN-$1" psql -h 127.0.0.1 -U postgres -Atc 'select pg_is_in_recovery()' 2>/dev/null)" = f ]; then
      return
    fi
    sleep 1
  done
  docker logs "$RUN-$1" >&2
  return 1
}

# sql NAME STATEMENT
sql() { docker exec "$RUN-$1" psql -U postgres -v ON_ERROR_STOP=1 -qAtc "$2"; }

restore() {
  local volume="$1"
  shift
  in_image "$volume" "$RUN-$volume" --rm -u postgres -- restore-into /var/lib/postgresql/18/docker "$RUN-first" "$@"
}

@test "a row written after the base backup survives losing the server" {
  restore second
  start_postgres second "$RUN-second"
  [ "$(sql second 'select v from t order by v')" = $'after\nbefore' ]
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
