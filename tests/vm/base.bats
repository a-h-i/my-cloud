#!/usr/bin/env bats
# The base setup of a server that tests/vm/apply has set up.

bats_require_minimum_version 1.5.0

vm() { "$BATS_TEST_DIRNAME/ssh" "$@" </dev/null; }

@test "a second run changes nothing" {
  "$BATS_TEST_DIRNAME/apply"
  run "$BATS_TEST_DIRNAME/apply"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"changed=0 "* ]]
}

@test "a Fedora release that is not the next one is refused, and nothing is changed" {
  for release in 44 47; do
    run "$BATS_TEST_DIRNAME/apply" -e "{\"fedora_release\": $release}"
    [ "$status" -ne 0 ]
    [[ "$output" == *"only the next release can be installed"* ]]
    [[ "$output" == *"changed=0 "* ]]
  done
}

@test "password and root logins are off" {
  run vm sudo sshd -T
  [[ "${output,,}" == *"passwordauthentication no"* ]]
  [[ "${output,,}" == *"kbdinteractiveauthentication no"* ]]
  [[ "${output,,}" == *"permitrootlogin no"* ]]
}

@test "updates install and reboot when needed, every night at 03:00 UTC" {
  run vm cat /etc/dnf/automatic.conf
  [[ "$output" == *"apply_updates = yes"* ]]
  [[ "$output" == *"reboot = when-needed"* ]]
  vm systemctl is-enabled dnf5-automatic.timer
  run vm systemctl show dnf5-automatic.timer -p TimersCalendar
  [[ "$output" == *"OnCalendar=*-*-* 03:00:00 UTC"* ]]
  [ "$(grep -o OnCalendar <<<"$output" | wc -l)" -eq 1 ]
}

@test "SELinux is enforcing, for containers too" {
  [ "$(vm getenforce)" = Enforcing ]
  run vm sudo docker info -f '{{.SecurityOptions}}'
  [[ "$output" == *"name=selinux"* ]]
}

@test "only ssh, http and https are open in firewalld" {
  [ "$(vm sudo firewall-cmd --list-services)" = "http https ssh" ]
  [ -z "$(vm sudo firewall-cmd --list-ports)" ]
}

@test "container logs are capped" {
  run vm 'sudo docker info -f "{{.LoggingDriver}}"; sudo cat /etc/docker/daemon.json'
  [[ "$output" == json-file* ]]
  [[ "$output" == *'"max-size": "10m"'* ]]
  [[ "$output" == *'"max-file": "3"'* ]]
}

@test "sops, age and docker compose are installed" {
  vm 'sops --version --disable-version-check && age --version && docker compose version'
}
