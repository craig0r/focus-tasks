# Deploying the sync server

Target: **your-server** (Ubuntu 24.04), public URL **https://tasks.example.com**, behind the existing TLS reverse proxy. The server itself speaks plain HTTP on port 8080 inside the container, published on `127.0.0.1:8087`.

Sync is optional: the app works fully offline. Each install turns sync on under **Settings → Sync…** and enters the server URL and token.

## 1. Prerequisites on your-server

```bash
sudo apt update
sudo apt install -y docker.io docker-compose-v2 git openssl
sudo usermod -aG docker "$USER"   # then log out and back in
```

## 2. Get the code onto your-server

The repo has no remote yet. Pick one:

- **Push to a private Git host** and `git clone` it on your-server.
- **Copy a bundle.** On the Windows PC run `git bundle create focus-tasks.bundle --all`, copy the file over, then on your-server run `git clone focus-tasks.bundle focus-tasks`.

## 3. Configure and start

```bash
cd focus-tasks
cp deploy/.env.example deploy/.env
sed -i "s|^SYNC_TOKEN=.*|SYNC_TOKEN=$(openssl rand -base64 32)|" deploy/.env
chmod 600 deploy/.env
cat deploy/.env          # copy the token; each app install needs it

docker compose -f deploy/docker-compose.yml --env-file deploy/.env up -d --build
docker compose -f deploy/docker-compose.yml logs -f    # expect "sync server on :8080"
curl -s http://127.0.0.1:8087/health                   # {"ok":true,"version":"1"}
```

The first build downloads the Dart SDK image and takes a few minutes.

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

If the proxy runs on a different machine, change the port mapping in `deploy/docker-compose.yml` to your-server's LAN IP (see the comment there). Then allow only the proxy through the firewall, for example `sudo ufw allow from <proxy-ip> to any port 8087 proto tcp`.

Check from outside:

```bash
curl -s https://tasks.example.com/health
curl -s -o /dev/null -w '%{http_code}\n' https://tasks.example.com/sync   # 401 without the token
```

## 5. Connect the apps

In each Focus Tasks install, open **Settings → Sync…** and fill in:

- **Sync with a server:** on.
- **Server URL:** `https://tasks.example.com` (the default).
- **Token:** the value from `deploy/.env`. It is stored in Windows Credential Manager, not in the app database.

Press **Test connection**, then **Save**. The status line shows the last sync. The first sync uploads everything on that PC; a second install then downloads it.

## Backups

The server writes `VACUUM INTO` copies to `/data/backups` inside the volume every 24 h, plus one at start-up, keeping 14. Copy them off the machine regularly, for example from cron:

```bash
docker cp focus-tasks-sync:/data/backups ./focus-tasks-backups
```

Restore: stop the container, replace `/data/focus-tasks.db` in the volume with a backup copy, start it again. Clients pull anything newer than their last `server_seq`. If the restored database is *older* than what clients have seen, run **Sync → Re-upload everything** on one up-to-date client so the server catches up.

## Updating

```bash
git pull   # or re-clone the bundle
docker compose -f deploy/docker-compose.yml --env-file deploy/.env up -d --build
```

The database and backups live in the `focus-tasks-data` volume and survive rebuilds.

## Rotating the token

Put a new value in `deploy/.env`, run `docker compose ... up -d`, and update the token in each app's Sync settings.
