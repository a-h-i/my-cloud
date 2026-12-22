# Set up a new server

For the first server. To replace a lost one, follow [rebuild](rebuild.md) instead.

You need this repository with the admin secrets, `mise install` done, and a fresh x86_64 server running the Fedora release in `ansible/vars.yml` (`fedora_release`) or the one before it.

1. Order the server with a public IPv4 address (GitHub has no IPv6) and your SSH public key, so that no password is ever needed. Check that this works:

   ```sh
   ssh -o PasswordAuthentication=no root@ADDRESS true && echo ok
   ```

2. Set `server_ipv4` in `infra/production.auto.tfvars` to its address and create the DNS record. Check the plan before saying yes:

   ```sh
   mise exec -- sops exec-env secrets/admin.sops.env 'tofu -chdir=infra init && tofu -chdir=infra apply'
   ```

   Commit and merge that file: without it, the next `tofu apply` would delete the record.

3. Wait until `dig +short wiki.ahm3dhisham.com` prints the address. Let's Encrypt needs it.

4. Set up the server. This applies `main` from GitHub, not your local files, so merge first:

   ```sh
   mise exec -- sops exec-env secrets/admin.sops.env 'scripts/bootstrap root@ADDRESS -e database_init=fresh'
   ```

   On an older Fedora release it upgrades and reboots first, which takes a while, and then continues by itself.

5. Open `https://wiki.ahm3dhisham.com` and log in with `wiki_admin_email` and `wiki_admin_password` from `ansible/secrets.sops.yaml`. Then do [the wiki's settings](wiki-settings.md) right away: until then they are Wiki.js's defaults, on the open internet.

From then on the server applies `main` within five minutes of a merge, and again every hour.

Passwords are locked for every account, so SSH keys are the only way in. If SSH breaks, use the provider's rescue mode.

## Looking at a problem

```sh
systemctl list-timers 'my-cloud-*'
sudo journalctl -u my-cloud-apply.service -e
cd /srv/my-cloud/stack && sudo docker compose ps
```
