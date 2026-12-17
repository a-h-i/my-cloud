#!/usr/bin/env bats
# Bootstrapping a server and keeping it at main, with a repository on the VM as origin.
# Run with: mise exec -- sops exec-env secrets/admin.sops.env 'bats tests/vm/gitops.bats'

load common

setup_file() {
  fresh_vm
  git -C "$VM_DIR" ls-files -z --cached --others --exclude-standard :/ --full-name |
    tar -C "$VM_DIR/../.." -cz --null --files-from=- | vm_ssh 'sudo mkdir -p /srv/origin && sudo tar --no-same-owner -xz -C /srv/origin'
  vm 'sudo dnf5 -q -y install git-core && sudo git -C /srv/origin init -q -b main'
  push "first version"
  { cat "$VM_STATE/vars.yaml" && echo 'repository: /srv/origin' && echo 'apply_options: -e @/etc/my-cloud/test.yaml'; } |
    vm_ssh 'sudo install -D -m 600 /dev/stdin /etc/my-cloud/test.yaml'

  # bootstrap reaches the VM by name, through an ssh that knows the VM's key and jump host.
  mkdir "$BATS_FILE_TMPDIR/bin"
  cat >"$BATS_FILE_TMPDIR/bin/ssh" <<STUB
#!/usr/bin/env bash
exec $(command -v ssh) -i "$VM_STATE/key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -J "$VM_HOST" -p "$VM_PORT" "\$@"
STUB
  chmod +x "$BATS_FILE_TMPDIR/bin/ssh"
  PATH="$BATS_FILE_TMPDIR/bin:$PATH" REPOSITORY=/srv/origin SERVER_AGE_KEY=unused \
    "$VM_DIR/../../scripts/bootstrap" fedora@127.0.0.1 -e @/etc/my-cloud/test.yaml -e database_init=fresh
}

teardown_file() { "$BATS_TEST_DIRNAME/down"; }

# push MESSAGE: commit everything in the origin.
push() { vm "sudo git -C /srv/origin add -A && sudo git -C /srv/origin -c user.name=test -c user.email=test@test commit -qm '$1'"; }

head_commit() { vm sudo git -C /srv/origin rev-parse HEAD; }

# applied_within SECONDS: wait until the server has applied the newest commit.
applied_within() {
  local wanted
  wanted=$(head_commit)
  for _ in $(seq $(($1 / 10))); do
    if vm "sudo grep -q $wanted /var/lib/my-cloud/applied"; then return; fi
    sleep 10
  done
  vm 'sudo journalctl -u my-cloud-apply.service -n 40 --no-pager -o cat'
  return 1
}

wiki_answers() { vm 'curl -fsSk --resolve wiki.test:443:127.0.0.1 https://wiki.test/_ready'; }

@test "a bootstrapped server runs the wiki and applies main by itself" {
  wiki_answers
  applied_within 600
}

@test "a pushed change arrives within 6 minutes" {
  vm 'echo "# pushed" | sudo tee -a /srv/origin/ansible/roles/base/files/automatic.conf'
  push "change a file"
  applied_within 480
  vm grep -q pushed /etc/dnf/automatic.conf
}

@test "a hand-edited managed file is put back by the hourly run" {
  vm 'echo "# by hand" | sudo tee -a /etc/dnf/automatic.conf'
  vm "sudo touch -d '56 minutes ago' /var/lib/my-cloud/applied"
  for _ in $(seq 48); do
    if ! vm 'grep -q "by hand" /etc/dnf/automatic.conf'; then break; fi
    sleep 10
  done
  [ "$(vm 'grep -c "by hand" /etc/dnf/automatic.conf || true')" -eq 0 ]
}

@test "a broken commit leaves the wiki answering, and the next good commit applies" {
  vm 'echo "not: [valid" | sudo tee -a /srv/origin/stack/compose.yaml'
  push "break the stack"
  broken=$(head_commit)
  sleep 420
  run vm "sudo grep -q $broken /var/lib/my-cloud/applied"
  [ "$status" -ne 0 ]
  wiki_answers
  vm "sudo sed -i '\$d' /srv/origin/stack/compose.yaml"
  push "fix the stack"
  applied_within 480
  wiki_answers
}
