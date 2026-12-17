# Go back to an older app version

Each version change first saves the app's database in `/srv/my-cloud/dumps`. The last 5 are kept. Going back loses what was written after the update.

On the server:

1. Stop automatic changes and the app:

   ```sh
   sudo systemctl stop my-cloud-apply.timer my-cloud-apply.service
   cd /srv/my-cloud/stack && sudo docker compose stop wiki
   ```

2. Find the dump named after the old version, for example `wiki-3.9.0-20261217T050000Z.dump`:

   ```sh
   sudo ls -l /srv/my-cloud/dumps
   ```

3. Put it back, with its name in the first line. Without `</dev/null`, the commands would swallow the lines pasted after them:

   ```sh
   dump=/srv/my-cloud/dumps/wiki-3.9.0-20261217T050000Z.dump
   sudo docker compose exec -T postgres dropdb -U postgres --force wiki </dev/null
   sudo docker compose exec -T postgres createdb -U postgres -O wiki wiki </dev/null
   sudo cat "$dump" | sudo docker compose exec -T postgres pg_restore -U postgres -d wiki --exit-on-error
   ```

4. Revert the version change in `stack/compose.yaml` and merge it.

5. Start automatic changes again. Within five minutes the old version runs on the old data:

   ```sh
   sudo systemctl start my-cloud-apply.timer
   ```
