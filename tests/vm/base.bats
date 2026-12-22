#!/usr/bin/env bats
# The operating system setup on a fresh VM.
# Run with: mise exec -- sops exec-env secrets/admin.sops.env 'bats tests/vm/base.bats'

bats_require_minimum_version 1.5.0

vm() { "$BATS_TEST_DIRNAME/ssh" "$@" </dev/null; }

setup_file() {
  "$BATS_TEST_DIRNAME/up"
  # shellcheck disable=SC2016
  vm 'for user in root fedora; do echo "$user:a-password" | sudo chpasswd; done'
  # Hetzner's image starts permissive.
  vm "sudo sed -i 's/^SELINUX=.*/SELINUX=permissive/' /etc/selinux/config && sudo setenforce 0"
  # Without a database the playbook stops after the base setup.
  "$BATS_TEST_DIRNAME/apply" || true
}

teardown_file() { "$BATS_TEST_DIRNAME/down"; }

@test "a Fedora release that is not the next one is refused, and nothing is changed" {
  for release in 44 47; do
    run "$BATS_TEST_DIRNAME/apply" -e "{\"fedora_release\": $release}"
    [ "$status" -ne 0 ]
    [[ "$output" == *"only the next release can be installed"* ]]
    [[ "$output" == *"changed=0 "* ]]
  done
}

@test "a Fedora upgrade that did not work is not started again" {
  vm 'sudo mkdir -p /var/lib/my-cloud && sudo touch /var/lib/my-cloud/upgrading-to-46'
  run "$BATS_TEST_DIRNAME/apply" -e '{"fedora_release": 46}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"was started, but the server still runs"* ]]
  [[ "$output" == *"changed=0 "* ]]
}

@test "password logins are off, and root logs in with a key only" {
  run vm sudo sshd -T
  [[ "${output,,}" == *"passwordauthentication no"* ]]
  [[ "${output,,}" == *"kbdinteractiveauthentication no"* ]]
  [[ "${output,,}" =~ permitrootlogin\ (prohibit|without)-password ]]
  [ "$(VM_USER=root vm id -un)" = root ]
}

@test "no account has a usable password, and sudo still works" {
  [ -z "$(vm "sudo getent shadow | cut -d: -f2 | grep '^[$]'")" ]
  vm sudo -n true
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
  vm grep -qx SELINUX=enforcing /etc/selinux/config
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
