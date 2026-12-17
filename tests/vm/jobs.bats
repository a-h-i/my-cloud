#!/usr/bin/env bats
# The scheduled backups and checks on a fresh VM, backed up to the test bucket.
# Run with: mise exec -- sops exec-env secrets/admin.sops.env 'bats tests/vm/jobs.bats'

load common

setup_file() {
  fresh_vm
  # A first run that stops after creating the database, for want of a certificate.
  run apply -e database_init=fresh -e acme_server=https://172.17.0.1:1/dir
  [ "$status" -ne 0 ]
  apply
  # The checks use the wiki's real address and trust, so the VM learns both.
  vm 'echo "127.0.0.1 wiki.test" | sudo tee -a /etc/hosts'
  vm 'curl -fsSk https://127.0.0.1:15000/roots/0 | sudo tee /etc/pki/ca-trust/source/anchors/pebble.pem >/dev/null && sudo update-ca-trust'
}

teardown_file() { "$BATS_TEST_DIRNAME/down"; }

# job NAME: run a job's service now; its log is printed when it fails.
job() { vm "sudo systemctl start my-cloud-$1.service || { sudo journalctl -u my-cloud-$1.service -n 20 --no-pager -o cat; false; }"; }

@test "every job has an active timer" {
  for name in archiving wiki base-backup restore-check os; do
    [ "$(vm systemctl is-active "my-cloud-$name.timer")" = active ]
  done
}

@test "a new server takes its first full backup at once, even when its first run failed" {
  # shellcheck disable=SC2016
  backups=$(compose exec -T -u postgres postgres sh -c 'barman-cloud-backup-list --endpoint-url "$BACKUP_ENDPOINT" --format json "s3://$BACKUP_BUCKET" "$BACKUP_SERVER"')
  [ "$(jq '[.backups_list[] | select(.status == "DONE")] | length' <<<"$backups")" -eq 1 ]
}

@test "all checks pass on a healthy server" {
  job archiving
  job wiki
  job os
}

@test "the archiving check waits for Postgres after a reboot" {
  compose stop postgres
  vm 'sudo systemd-run --quiet --on-active=20 --working-directory=/srv/my-cloud/stack docker compose start postgres'
  job archiving
  compose up -d --wait
}

@test "the restore check passes on good backups and leaves nothing behind" {
  sleep 75
  job restore-check
  vm 'sudo journalctl -u my-cloud-restore-check.service -o cat --no-pager' | grep -q 'restored [0-9]* wiki pages'
  [ -z "$(vm 'sudo docker ps -aq --filter name=my-cloud-restore-check; sudo docker volume ls -q --filter name=my-cloud-restore-check')" ]
}

@test "the restore check fails when the newest data is over 15 minutes old" {
  vm sudo systemctl stop my-cloud-archiving.timer my-cloud-archiving.service
  sql postgres "update heartbeat set at = now() - interval '16 minutes'"
  log_file=$(sql postgres 'select pg_walfile_name(pg_switch_wal())')
  for _ in $(seq 60); do
    if [ "$(sql postgres "select last_archived_wal >= '$log_file' from pg_stat_archiver")" = t ]; then break; fi
    sleep 2
  done
  [ "$(sql postgres "select extract(epoch from now() - at)::int > 900 from heartbeat")" = t ]
  run job restore-check
  [ "$status" -ne 0 ]
  [[ "$output" == *"the newest restored data is"* ]]
  vm sudo systemctl start my-cloud-archiving.timer
}

@test "the wiki check fails while the wiki is stopped and passes once it is back" {
  compose stop wiki
  run job wiki
  [ "$status" -ne 0 ]
  compose up -d --wait wiki
  job wiki
}

@test "the os check fails 59 days before support ends and passes at 61" {
  # shellcheck disable=SC2016
  vm 'for d in 59 61; do echo "SUPPORT_END=$(date -d "+$d days +1 hour" +%F)" >os-$d; done'
  run vm my-cloud-check-os ./os-59
  [ "$status" -ne 0 ]
  [[ "$output" == *"raise fedora_release"* ]]
  vm my-cloud-check-os ./os-61
}

@test "a blocked bucket fails the archiving check while the wiki still answers" {
  vm sudo iptables -I DOCKER-USER -p tcp --dport 443 ! -d 172.16.0.0/12 -j REJECT
  sql postgres 'select pg_switch_wal()'
  sleep 200
  run job archiving
  [ "$status" -ne 0 ]
  [[ "$output" == *"to reach the bucket"* ]]
  job wiki
  vm sudo iptables -D DOCKER-USER 1
  for _ in $(seq 24); do
    if job archiving; then break; fi
    sleep 10
  done
  job archiving
}
