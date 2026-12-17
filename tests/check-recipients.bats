#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  export SOPS_AGE_KEY_FILE=/dev/null
  check="$BATS_TEST_DIRNAME/../scripts/check-recipients"
  root="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$root/secrets" "$root/ansible"
  git init -q "$root"
  ahmed=$(new_key)
  server=$(new_key)
  cat >"$root/.sops.yaml" <<YAML
keys:
  ahmed: &ahmed $ahmed
  server: &server $server
creation_rules: []
YAML
}

new_key() { age-keygen 2>/dev/null | age-keygen -y; }

# encrypt RECIPIENTS PATH
encrypt() {
  local plain="$BATS_TEST_TMPDIR/plain.${2##*.}"
  case "$2" in
    *.env) echo 'TOKEN=value' >"$plain" ;;
    *) echo 'token: value' >"$plain" ;;
  esac
  sops --config /dev/null encrypt --age "$1" "$plain" >"$root/$2"
}

@test "correct recipients pass" {
  encrypt "$ahmed" secrets/admin.sops.env
  encrypt "$ahmed,$server" ansible/secrets.sops.yaml
  run "$check" "$root"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an admin file encrypted to the server key fails" {
  encrypt "$ahmed,$server" secrets/admin.sops.env
  run "$check" "$root"
  [ "$status" -eq 1 ]
  [ "$output" = "secrets/admin.sops.env: encrypted to the server key" ]
}

@test "an unencrypted sops file fails" {
  echo 'token: value' >"$root/ansible/secrets.sops.yaml"
  run "$check" "$root"
  [ "$status" -eq 1 ]
  [ "$output" = "ansible/secrets.sops.yaml: not encrypted" ]
}

@test "a server file missing Ahmed's key fails" {
  encrypt "$server" ansible/secrets.sops.yaml
  run "$check" "$root"
  [ "$status" -eq 1 ]
  [ "$output" = "ansible/secrets.sops.yaml: not encrypted to Ahmed's key" ]
}

@test "a file encrypted to an unknown key fails" {
  encrypt "$ahmed,$(new_key)" secrets/admin.sops.env
  run "$check" "$root"
  [ "$status" -eq 1 ]
  [[ "$output" == "secrets/admin.sops.env: encrypted to an unknown key age1"* ]]
}
