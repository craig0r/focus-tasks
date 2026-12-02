#!/usr/bin/env bash
# Focus Tasks sync server: install, update and check on Ubuntu (your-server).
#
#   ./docker-install.sh            install or update, then run the checks
#   ./docker-install.sh --check    only run the checks
#   ./docker-install.sh --help
#
# Safe to re-run: it never overwrites an existing .env (your sync token), it
# pulls the latest image and restarts the container. Settings can be
# overridden with environment variables:
#   INSTALL_DIR  (default /opt/focus-tasks)
#   IMAGE        (default ghcr.io/craig0r/focus-tasks-sync:latest)
#   BIND         (default 127.0.0.1; use the LAN IP if the proxy is elsewhere)
#   PORT         (default 8087)
#   PUBLIC_URL   (default https://tasks.example.com; empty to skip)
#   GHCR_USER    (default craig0r)
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/opt/focus-tasks}"
IMAGE="${IMAGE:-ghcr.io/craig0r/focus-tasks-sync:latest}"
BIND="${BIND:-127.0.0.1}"
PORT="${PORT:-8087}"
PUBLIC_URL="${PUBLIC_URL-https://tasks.example.com}"
GHCR_USER="${GHCR_USER:-craig0r}"
CONTAINER=focus-tasks-sync

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$*"; FAILED=1; }
info() { printf '  %s\n' "$*"; }
die()  { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; }

# Docker without sudo if the user is already in the docker group (and the
# group is active in this login), otherwise via sudo.
DOCKER=(docker)
pick_docker() {
  if docker info >/dev/null 2>&1; then
    DOCKER=(docker)
  elif sudo -n true 2>/dev/null || [ -t 0 ]; then
    DOCKER=(sudo docker)
  else
    die "cannot run docker (not in the docker group and no sudo)"
  fi
}

install_prereqs() {
  bold "1. Prerequisites"
  local missing=()
  command -v docker >/dev/null || missing+=(docker.io)
  docker compose version >/dev/null 2>&1 || sudo docker compose version >/dev/null 2>&1 \
    || missing+=(docker-compose-v2)
  command -v openssl >/dev/null || missing+=(openssl)
  command -v curl >/dev/null || missing+=(curl)
  if [ ${#missing[@]} -gt 0 ]; then
    info "Installing: ${missing[*]}"
    sudo apt-get update -qq
    sudo apt-get install -y -qq "${missing[@]}"
  fi
  ok "docker, compose, openssl and curl present"
  if ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
    sudo usermod -aG docker "$USER"
    info "Added $USER to the docker group (takes effect at next login; using sudo for now)."
  fi
  sudo systemctl enable --now docker >/dev/null 2>&1 || true
  pick_docker
}

ghcr_login() {
  bold "2. GitHub Container Registry login"
  local registry="${IMAGE%%/*}"
  if [ "$registry" != "ghcr.io" ]; then
    ok "image is not on ghcr.io, skipping login"
    return
  fi
  # Logged in already if pulling the manifest works.
  if "${DOCKER[@]}" manifest inspect "$IMAGE" >/dev/null 2>&1; then
    ok "already able to pull $IMAGE"
    return
  fi
  info "Paste a CLASSIC GitHub token with only the read:packages scope."
  info "Create one at: https://github.com/settings/tokens/new?scopes=read:packages&description=your-server%20ghcr%20pull"
  local token
  read -r -s -p "  Token (input hidden): " token
  echo
  [ -n "$token" ] || die "no token entered"
  printf '%s' "$token" | "${DOCKER[@]}" login ghcr.io -u "$GHCR_USER" --password-stdin >/dev/null \
    || die "login failed: check the token is classic and has read:packages"
  ok "logged in to ghcr.io as $GHCR_USER"
}

write_files() {
  bold "3. Files in $INSTALL_DIR"
  if [ ! -d "$INSTALL_DIR" ]; then
    sudo install -d -o "$USER" -g "$(id -gn)" "$INSTALL_DIR"
  elif [ ! -w "$INSTALL_DIR" ]; then
    sudo chown "$USER:$(id -gn)" "$INSTALL_DIR"
  fi
  cat > "$INSTALL_DIR/docker-compose.yml" <<EOF
# Written by docker-install.sh; re-running the script rewrites this file.
services:
  $CONTAINER:
    image: $IMAGE
    container_name: $CONTAINER
    restart: unless-stopped
    environment:
      SYNC_TOKEN: \${SYNC_TOKEN:?Set SYNC_TOKEN in .env}
    volumes:
      - focus-tasks-data:/data
    ports:
      - "$BIND:$PORT:8080"
volumes:
  focus-tasks-data:
EOF
  ok "docker-compose.yml written (image $IMAGE, port $BIND:$PORT)"
  if [ -f "$INSTALL_DIR/.env" ] && grep -q '^SYNC_TOKEN=..' "$INSTALL_DIR/.env"; then
    ok ".env exists, keeping the current sync token"
  else
    ( umask 077; printf 'SYNC_TOKEN=%s\n' "$(openssl rand -base64 32 | tr -d '\n')" > "$INSTALL_DIR/.env" )
    ok ".env created with a new sync token"
  fi
  chmod 600 "$INSTALL_DIR/.env"
}

start() {
  bold "4. Start"
  (cd "$INSTALL_DIR" && "${DOCKER[@]}" compose pull -q && "${DOCKER[@]}" compose up -d --remove-orphans)
  ok "container started"
  info "Waiting for the server to answer..."
  for _ in $(seq 1 30); do
    if curl -fsS "http://$BIND:$PORT/health" >/dev/null 2>&1; then
      ok "server is up"
      return
    fi
    sleep 1
  done
  bad "server did not answer within 30 s; recent logs:"
  (cd "$INSTALL_DIR" && "${DOCKER[@]}" compose logs --tail 30) || true
}

sync_token() {
  sed -n 's/^SYNC_TOKEN=//p' "$INSTALL_DIR/.env" 2>/dev/null | head -n1
}

status_code() { curl -s -o /dev/null -w '%{http_code}' "$@" || true; }

check() {
  FAILED=0
  bold "Checks"
  [ -f "$INSTALL_DIR/docker-compose.yml" ] && ok "compose file present" || bad "no $INSTALL_DIR/docker-compose.yml"
  local token
  token="$(sync_token)"
  [ -n "$token" ] && ok ".env has a sync token" || bad "no SYNC_TOKEN in $INSTALL_DIR/.env"

  local state health
  state="$("${DOCKER[@]}" inspect -f '{{.State.Status}}' "$CONTAINER" 2>/dev/null || echo missing)"
  health="$("${DOCKER[@]}" inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$CONTAINER" 2>/dev/null || echo none)"
  [ "$state" = running ] && ok "container running" || bad "container state: $state"
  case "$health" in
    healthy) ok "Docker healthcheck: healthy" ;;
    starting) info "Docker healthcheck: starting (give it 30 s and re-run --check)" ;;
    *) bad "Docker healthcheck: $health" ;;
  esac
  local policy
  policy="$("${DOCKER[@]}" inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$CONTAINER" 2>/dev/null || echo none)"
  [ "$policy" = unless-stopped ] && ok "restarts automatically (unless-stopped)" || bad "restart policy: $policy"

  local base="http://$BIND:$PORT"
  local body
  body="$(curl -fsS "$base/health" 2>/dev/null || true)"
  [[ "$body" == *'"ok":true'* ]] && ok "local /health: $body" || bad "local /health did not answer ($base/health)"
  [ "$(status_code "$base/sync")" = 401 ] && ok "local /sync refuses requests without the token (401)" \
    || bad "local /sync without token did not return 401"
  if [ -n "$token" ]; then
    [ "$(status_code -H "Authorization: Bearer $token" "$base/sync?since=0&limit=1")" = 200 ] \
      && ok "local /sync accepts the token from .env (200)" \
      || bad "local /sync rejected the token from .env"
  fi

  if "${DOCKER[@]}" exec "$CONTAINER" sh -c 'ls /data/backups/*.db' >/dev/null 2>&1; then
    ok "backup present in /data/backups"
  else
    info "no backup file seen yet (one is written at start-up)"
  fi

  if [ -n "$PUBLIC_URL" ]; then
    body="$(curl -fsS --max-time 10 "$PUBLIC_URL/health" 2>/dev/null || true)"
    if [[ "$body" == *'"ok":true'* ]]; then
      ok "public $PUBLIC_URL/health: $body"
      [ "$(status_code --max-time 10 "$PUBLIC_URL/sync")" = 401 ] && ok "public /sync needs the token (401)" \
        || bad "public /sync without token did not return 401"
      if [ -n "$token" ]; then
        [ "$(status_code --max-time 10 -H "Authorization: Bearer $token" "$PUBLIC_URL/sync?since=0&limit=1")" = 200 ] \
          && ok "public /sync accepts the token (200): ready for the app" \
          || bad "public /sync rejected the token (proxy stripping the Authorization header?)"
      fi
    else
      info "public $PUBLIC_URL not reachable yet: set up the reverse proxy (docs/deploy.md step 4), then re-run --check"
    fi
  fi

  echo
  if [ "$FAILED" = 0 ]; then
    bold "All checks passed."
  else
    bold "Some checks failed (see ✗ above). Logs: cd $INSTALL_DIR && docker compose logs"
  fi
  return "$FAILED"
}

summary() {
  echo
  bold "Sync token (enter this in Focus Tasks → Settings → Sync…):"
  printf '  %s\n' "$(sync_token)"
  echo
  info "Server URL in the app: ${PUBLIC_URL:-http://$BIND:$PORT}"
  info "Update later:          re-run this script"
  info "Check any time:        $0 --check"
}

main() {
  case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    --check) pick_docker; check; exit $? ;;
    "") ;;
    *) usage; exit 64 ;;
  esac
  [ "$(id -u)" -ne 0 ] || die "run as your normal user (it uses sudo where needed), not as root"
  install_prereqs
  ghcr_login
  write_files
  start
  echo
  check || true
  summary
}

# Run main unless sourced (sourcing lets the steps be tested on their own).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
