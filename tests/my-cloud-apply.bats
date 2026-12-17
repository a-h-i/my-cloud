#!/usr/bin/env bats

setup() {
  apply="$BATS_TEST_DIRNAME/../ansible/roles/gitops/files/my-cloud-apply"
  export STATE_DIRECTORY="$BATS_TEST_TMPDIR/state" REPOSITORY=https://git.test/repo RUNS="$BATS_TEST_TMPDIR/runs"
  export COMMIT=1111111
  mkdir "$STATE_DIRECTORY" "$BATS_TEST_TMPDIR/bin"
  touch "$RUNS"
  # shellcheck disable=SC2016
  stub git 'printf "%s\trefs/heads/main\n" "$COMMIT"'
  # shellcheck disable=SC2016
  stub my-cloud-with-ping 'echo "$@" >>"$RUNS"; sleep "${RUN_SECONDS:-0}"; exit "${RUN_STATUS:-0}"'
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

stub() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$BATS_TEST_TMPDIR/bin/$1"
  chmod +x "$BATS_TEST_TMPDIR/bin/$1"
}

runs() { wc -l <"$RUNS"; }

@test "a new commit runs Ansible at that commit, and is recorded" {
  "$apply" -e extra=1
  grep -q '^apply ansible-pull .*1111111.* -e extra=1' "$RUNS"
  grep -q 1111111 "$STATE_DIRECTORY/applied"
  COMMIT=2222222 "$apply"
  [ "$(runs)" -eq 2 ]
}

@test "nothing new within the hour does not run Ansible" {
  "$apply"
  "$apply"
  [ "$(runs)" -eq 1 ]
}

@test "a failed run is not recorded and runs again next time" {
  RUN_STATUS=2 run "$apply"
  [ "$status" -eq 2 ]
  "$apply"
  [ "$(runs)" -eq 2 ]
}

@test "an hour without changes runs it again" {
  "$apply"
  touch -d '56 minutes ago' "$STATE_DIRECTORY/applied"
  "$apply"
  "$apply"
  [ "$(runs)" -eq 2 ]
}

@test "the same commit runs again after a Fedora upgrade" {
  "$apply"
  echo '1111111 1' >"$STATE_DIRECTORY/applied"
  "$apply"
  [ "$(runs)" -eq 2 ]
}

@test "a second copy exits while the first runs" {
  RUN_SECONDS=3 "$apply" 3>&- &
  for _ in $(seq 50); do [ "$(runs)" -eq 0 ] || break; sleep 0.1; done
  "$apply"
  [ "$(runs)" -eq 1 ]
  wait
}
