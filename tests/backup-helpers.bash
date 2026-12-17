# shellcheck shell=bash
# Helpers for tests that back up to a throwaway SeaweedFS, or to the bucket named by TEST_S3_ENDPOINT,
# TEST_S3_BUCKET, TEST_S3_KEY_ID and TEST_S3_KEY.

# lose_a_server: back up a server holding one row, add a second row, then delete the server.
lose_a_server() {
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

# clean_up: remove every container, volume and network of this run.
clean_up() {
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
      s3_python 'client.put_bucket_versioning(Bucket=bucket, VersioningConfiguration={"Status": "Enabled"})'
      return
    fi
    sleep 1
  done
  return 1
}

# s3_python CODE: run Python with an S3 client named client and the bucket's name in bucket.
s3_python() {
  docker run --rm -i --network "$RUN" -e AWS_ACCESS_KEY_ID="$KEY_ID" -e AWS_SECRET_ACCESS_KEY="$KEY" \
    -e AWS_DEFAULT_REGION=auto -e ENDPOINT="$ENDPOINT" -e BUCKET="$BUCKET" "$IMAGE" python3 - <<PY
import os, boto3
client = boto3.client("s3", endpoint_url=os.environ["ENDPOINT"])
bucket = os.environ["BUCKET"]
$1
PY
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
