# Rebuild a lost server

Restores everything up to about a minute before the server was lost. You need this repository, your age key and the R2 bucket. Nothing from the old server is needed.

If the old server is still running, shut it down first, so that two servers never write at once.

1. Find the name of the last backup: `backup_server_name` in `ansible/vars.yml`, for example `cloud-1`. This is the **old name**.

2. Change `backup_server_name` to a name that was never used, for example `cloud-2`, and merge that. A server refuses to write into another server's backups.

3. Do steps 1 to 3 of [bootstrap](bootstrap.md): install the server, change `server_ipv4`, and wait for DNS.

4. Restore, with the old name in `restore_from`:

   ```sh
   mise exec -- sops exec-env secrets/admin.sops.env \
     'scripts/bootstrap fedora@ADDRESS -e database_init=restore -e restore_from=cloud-1'
   ```

5. Check the newest pages, and that all checks in Healthchecks.io turn green.

If the run stops, run step 4 again. A restore that was cut off starts over; a finished one is kept.

## When the old server was broken into

The thief could not delete or change backups from the last 14 days, but could add false ones.

1. Make a new server key and new database passwords, replace the server's R2 token, and change the old `backup_server_name` as above.
2. Choose a time before the break-in. It must be within the last 14 days.
3. In step 4, add the time. It is in UTC and needs the inner quotes:

   ```sh
   mise exec -- sops exec-env secrets/admin.sops.env \
     'scripts/bootstrap fedora@ADDRESS -e database_init=restore -e restore_from=cloud-1 -e "restore_time=\"2026-12-16 09:00:00+00:00\""'
   ```

4. In the Cloudflare dashboard, check that the restored backup was uploaded before that time too. Its folder is `OLD_NAME/base/`.
