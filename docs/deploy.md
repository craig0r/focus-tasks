# Deploying the sync server

Target: **your-server** (Ubuntu 24.04), public URL **https://tasks.example.com**, behind the existing TLS reverse proxy. The server itself speaks plain HTTP on port 8080 inside the container, published on `127.0.0.1:8087`.

Sync is optional: the app works fully offline. Each install turns sync on under **Settings → Sync…** and enters the server URL and token.

## 1. Prerequisites on your-server

```bash
sudo apt update
sudo apt install -y docker.io docker-compose-v2 openssl
sudo usermod -aG docker "$USER"   # then log out and back in
```

## 2. Get the image

GitHub Actions builds the server image from `main` and publishes it as a **private** package: `ghcr.io/craig0r/focus-tasks-sync:latest`. your-server needs to log in to GitHub's registry once:

1. Create a **classic** personal access token with only the `read:packages` scope. This link opens the form with that scope already ticked: <https://github.com/settings/tokens/new?scopes=read:packages&description=your-server%20ghcr%20pull>
   - It must be a *classic* token. **Fine-grained tokens** (the page with an "Add permissions" button) don't support GitHub's container registry, so they have no packages permission.
   - Manual route: **Settings → Developer settings → Personal access tokens → Tokens (classic) → Generate new token → Generate new token (classic)**, then under the scope checkboxes tick **`read:packages`** (inside the `write:packages` group) and nothing else.
   - Choose an expiry (or "No expiration"), click **Generate token**, and copy it straight away: GitHub shows it only once.
2. On your-server, run the following and paste the token as the password when asked:

```bash
docker login ghcr.io -u craig0r
```

Docker stores the login in `~/.docker/config.json`. It warns that the credentials are stored unencrypted; that's expected without a credential helper, and this token can only read packages.

## 3. Configure and start

your-server needs only a folder with two files, `docker-compose.yml` and `.env`. No source checkout and no `gh` are required. These steps use `/opt/focus-tasks`.

`/opt` belongs to root, so create the folder **owned by your user**. Otherwise every later command needs `sudo`, and `sudo cmd > file` still fails, because the redirect runs as you:

```bash
sudo install -d -o "$USER" -g "$USER" /opt/focus-tasks
cd /opt/focus-tasks
```

Write the compose file (pull-only; the repo's `deploy/docker-compose.yml` also has a build section for building from source):

```bash
cat > docker-compose.yml <<'EOF'
services:
  focus-tasks-sync:
    image: ghcr.io/craig0r/focus-tasks-sync:latest
    container_name: focus-tasks-sync
    restart: unless-stopped
    environment:
      SYNC_TOKEN: ${SYNC_TOKEN:?Set SYNC_TOKEN in .env}
    volumes:
      - focus-tasks-data:/data
    ports:
      # Loopback only: the reverse proxy on this host forwards here.
      - "127.0.0.1:8087:8080"
volumes:
  focus-tasks-data:
EOF
```

Generate the sync token and start (Compose reads `.env` from this folder automatically):

```bash
printf 'SYNC_TOKEN=%s\n' "$(openssl rand -base64 32)" > .env
chmod 600 .env
cat .env                                    # copy the token; each app install needs it

docker compose pull
docker compose up -d
docker compose logs                         # expect "sync server on :8080"
curl -s http://127.0.0.1:8087/health        # {"ok":true,"version":"1"}
```

**Building from source instead** (no registry login needed): clone the repo, put the `.env` in `deploy/`, and from the repo root run `docker compose -f deploy/docker-compose.yml --env-file deploy/.env up -d --build`. The first build downloads the Dart SDK image and takes a few minutes.

## 4. Reverse proxy

Point `tasks.example.com` at `127.0.0.1:8087`. Requests are small JSON (a push is capped at 1000 rows), so no special body-size or timeout settings are needed.

Caddy:

```
tasks.example.com {
    reverse_proxy 127.0.0.1:8087
}
```

nginx:

```nginx
server {
    server_name tasks.example.com;
    # listen/ssl_* lines as for your other sites
    location / {
        proxy_pass http://127.0.0.1:8087;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

If the proxy runs on a different machine, change the port mapping in `/opt/focus-tasks/docker-compose.yml` to `"<your-server LAN IP>:8087:8080"` and run `docker compose up -d` again. Then allow only the proxy through the firewall, for example `sudo ufw allow from <proxy-ip> to any port 8087 proto tcp`.

Check from outside:

```bash
curl -s https://tasks.example.com/health
curl -s -o /dev/null -w '%{http_code}\n' https://tasks.example.com/sync   # 401 without the token
```

## 5. Connect the apps

In each Focus Tasks install, open **Settings → Sync…** and fill in:

- **Sync with a server:** on.
- **Server URL:** `https://tasks.example.com` (the default).
- **Token:** the `SYNC_TOKEN` value from `/opt/focus-tasks/.env` (`cat /opt/focus-tasks/.env`). It is stored in Windows Credential Manager, not in the app database.

Press **Test connection**, then **Save**. The status line shows the last sync. The first sync uploads everything on that PC; a second install then downloads it.

## Backups

The server writes `VACUUM INTO` copies to `/data/backups` inside the volume every 24 h, plus one at start-up, keeping 14. Copy them off the machine regularly, for example from cron:

```bash
docker cp focus-tasks-sync:/data/backups ./focus-tasks-backups
```

Restore: stop the container, replace `/data/focus-tasks.db` in the volume with a backup copy, start it again. Clients pull anything newer than their last `server_seq`. If the restored database is *older* than what clients have seen, run **Sync → Re-upload everything** on one up-to-date client so the server catches up.

## Updating

Every push to `main` that touches the server publishes a new `latest` image (Actions tab → "Server image"). On your-server:

```bash
cd /opt/focus-tasks
docker compose pull && docker compose up -d
```

Each build is also tagged `sha-<commit>`, so you can pin or roll back by editing the `image:` line.

The database and backups live in the `focus-tasks-data` volume and survive rebuilds.

## Rotating the token

Put a new value in `/opt/focus-tasks/.env`, run `docker compose up -d` in that folder, and update the token in each app's Sync settings.
