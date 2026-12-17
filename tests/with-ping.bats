#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  with_ping="$BATS_TEST_DIRNAME/../ansible/roles/jobs/files/with-ping"
  export PING_URL=https://ping.test PING_KEY=key SENT="$BATS_TEST_TMPDIR/sent"
  mkdir "$BATS_TEST_TMPDIR/bin"
  # A stand-in for curl that records the URL from its config file and the body.
  cat >"$BATS_TEST_TMPDIR/bin/curl" <<'STUB'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
  if [ "$1" = -K ]; then cat "$2" >>"$SENT"; shift; fi
  shift
done
cat >>"$SENT"
exit "${CURL_STATUS:-0}"
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "success pings the check, without the output" {
  run "$with_ping" job echo hello
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
  grep -qF 'https://ping.test/key/job"' "$SENT"
  run ! grep -q hello "$SENT"
}

@test "failure pings /fail with the output and keeps the command's status" {
  run "$with_ping" job sh -c 'echo broken; exit 7'
  [ "$status" -eq 7 ]
  grep -qF 'https://ping.test/key/job/fail"' "$SENT"
  grep -q broken "$SENT"
}

@test "an unreachable ping service does not fail the job" {
  CURL_STATUS=7 run "$with_ping" job true
  [ "$status" -eq 0 ]
}
