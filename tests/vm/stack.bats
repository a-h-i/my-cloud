#!/usr/bin/env bats
# The containers on a fresh VM, backed up to the test bucket. The tests build on each other, in order.
# Run with: mise exec -- sops exec-env secrets/admin.sops.env 'bats tests/vm/stack.bats'

bats_require_minimum_version 1.5.0
load common

setup_file() {
  fresh_vm
  # The update test starts from the previous wiki version.
  override 'image: ghcr.io/requarks/wiki:3.9.0'
}

teardown_file() { "$BATS_TEST_DIRNAME/down"; }

vm() { vm_ssh "$@" </dev/null; }
apply() { "$BATS_TEST_DIRNAME/apply" "$@"; }
compose() { vm "cd /srv/my-cloud/stack && sudo docker compose ${*@Q}"; }
sql() { compose exec -T postgres psql -U postgres -Atc "$2" "$1"; }

# override LINE: add LINE to the wiki's container definition.
override() {
  vm "sudo mkdir -p /srv/my-cloud/stack && printf 'services:\n  wiki:\n    %s\n' ${1@Q} | sudo tee /srv/my-cloud/stack/compose.override.yaml"
}

# fresh_vm: a new VM with Docker and Pebble, whose checks reach wiki.test on the VM itself.
fresh_vm() {
  "$BATS_TEST_DIRNAME/up"
  vm 'sudo dnf5 -q -y install moby-engine docker-compose jq && sudo systemctl start docker'
  vm 'echo "{\"pebble\":{\"listenAddress\":\"0.0.0.0:14000\",\"managementListenAddress\":\"0.0.0.0:15000\",\"certificate\":\"test/certs/localhost/cert.pem\",\"privateKey\":\"test/certs/localhost/key.pem\",\"httpPort\":80,\"tlsPort\":443}}" >pebble.json'
  vm 'sudo docker run -d --restart always --name pebble --add-host wiki.test:172.17.0.1 -p 14000:14000 -e PEBBLE_VA_NOSLEEP=1 -v ./pebble.json:/pebble.json:ro,Z ghcr.io/letsencrypt/pebble:2.10.3 -config /pebble.json'
}

# fetch PATH [CURL_ARGS...]: request a page of the wiki over HTTPS from the VM.
fetch() {
  local path="$1"
  shift
  vm "curl -sk --resolve wiki.test:443:127.0.0.1 ${*@Q} https://wiki.test$path"
}
status_of() { fetch "$1" -o /dev/null -w '%{http_code}'; }
certificate() { vm "openssl s_client -connect 127.0.0.1:443 -servername wiki.test </dev/null 2>/dev/null | openssl x509 -noout ${*@Q}"; }

@test "no data and no database_init stops the playbook" {
  run apply
  [ "$status" -ne 0 ]
  [[ "$output" == *"database_init=fresh"*"database_init=restore"* ]]
  [ "$(vm 'sudo docker ps -q --filter label=com.docker.compose.project=my-cloud | wc -l')" = 0 ]
  run ! vm 'sudo test -e /srv/my-cloud/postgres'
}

@test "fresh starts the wiki" {
  apply -e database_init=fresh
  [ "$(status_of /_ready)" = 200 ]
}

@test "a second run changes nothing" {
  run apply
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"changed=0 "* ]]
}

@test "the administrator has the chosen password, not the default one" {
  hash=$(sql wiki "select value->>'password' from wiki.users, jsonb_each(auth) where email = 'admin@wiki.test'")
  password=$(sed -n 's/^wiki_admin_password: //p' "$VM_STATE/vars.yaml")
  check() { compose exec -T wiki node --input-type=module -e "import b from '/wiki/backend/node_modules/bcryptjs/index.js'; console.log(await b.compare('$1', '$hash'))"; }
  [ "$(check "$password")" = true ]
  [ "$(check 12345678)" = false ]
}

@test "only nginx publishes ports" {
  run vm 'sudo docker ps --filter label=com.docker.compose.project=my-cloud --format "{{.Names}} {{.Ports}}" | grep 0.0.0.0 | cut -d" " -f1'
  [ "$output" = my-cloud-nginx-1 ]
}

@test "HTTP is redirected to HTTPS, and other names are refused" {
  [ "$(vm "curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -H 'Host: wiki.test' http://127.0.0.1/some/page")" = "301 https://wiki.test/some/page" ]
  run ! vm 'curl -sk https://127.0.0.1/'
}

@test "the first run ends with a certificate from the ACME server, not the temporary one" {
  [[ "$(certificate -issuer)" == *Pebble* ]]
}

@test "a renewed certificate is served without restarting nginx" {
  before=$(certificate -serial)
  started=$(vm 'sudo docker inspect -f "{{.State.StartedAt}}" my-cloud-nginx-1')
  vm 'sudo my-cloud-renew-certificates --force-renewal'
  sleep 2
  [ "$(certificate -serial)" != "$before" ]
  [ "$(vm 'sudo docker inspect -f "{{.State.StartedAt}}" my-cloud-nginx-1')" = "$started" ]
  [ "$(vm systemctl is-enabled my-cloud-certificates.timer)" = enabled ]
}

@test "a 20 MB upload passes nginx" {
  vm 'head -c 20M /dev/zero >upload'
  run fetch /_api/no-such-upload -X POST --data-binary @upload -o /dev/null -w '%{http_code}'
  [[ "$output" =~ ^[0-9]+$ ]]
  [ "$output" != 502 ]
  [[ "$(compose logs nginx)" != *"client intended to send too large body"* ]]
}

@test "nginx finds the wiki again after its container is replaced" {
  # Another container takes the wiki's old address.
  compose rm -sf wiki
  vm 'sudo docker run -d --name squatter --network my-cloud_default nginx:1.30.9-alpine'
  apply
  sleep 12
  [ "$(status_of /_ready)" = 200 ]
  vm 'sudo docker rm -f squatter'
}

@test "everything is back after a reboot" {
  boot=$(vm cat /proc/sys/kernel/random/boot_id)
  vm 'sudo systemctl reboot' || true
  vm_wait "$boot"
  for _ in $(seq 36); do
    if [ "$(status_of /_ready)" = 200 ]; then break; fi
    sleep 5
  done
  [ "$(status_of /_ready)" = 200 ]
}

@test "an app update dumps its database first" {
  sql wiki "create table marker as select 'kept' as v"
  vm sudo rm /srv/my-cloud/stack/compose.override.yaml
  apply
  [ "$(status_of /_ready)" = 200 ]
  vm 'sudo docker ps --format "{{.Image}}"' | grep -q wiki:3.10.0
  dump=$(vm 'sudo sh -c "ls /srv/my-cloud/dumps/wiki-3.9.0-*.dump"')
  compose cp "$dump" postgres:/tmp/check.dump
  compose exec -T postgres pg_restore -l /tmp/check.dump | grep -q 'TABLE DATA public marker'
}

@test "a wiki that never becomes ready fails the run, after a dump" {
  override $'image: ghcr.io/requarks/wiki:3.9.0\n    command: ["false"]'
  run apply
  [ "$status" -ne 0 ]
  vm 'sudo sh -c "ls /srv/my-cloud/dumps/wiki-3.10.0-*.dump"'
  vm sudo rm /srv/my-cloud/stack/compose.override.yaml
  apply
  [ "$(status_of /_ready)" = 200 ]
}

@test "a new server refuses a used backup name, and restores under a new one" {
  compose exec -T -u postgres postgres base-backup
  sql wiki "insert into marker values ('written after the backup')"
  sleep 75
  old=$(sed -n 's/^backup_server_name: //p' "$VM_STATE/vars.yaml")
  fresh_vm
  run apply -e database_init=fresh -e "backup_server_name=$old"
  [ "$status" -ne 0 ]
  [[ "$output" == *"already has backups"* ]]
  apply -e database_init=restore -e "restore_from=$old"
  [ "$(sql wiki 'select count(*) from marker')" = 2 ]
  [ "$(status_of /_ready)" = 200 ]
}
