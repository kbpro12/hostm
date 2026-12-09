#!/usr/bin/env bash
set -Eeuo pipefail

# HOSTM deploy helper. Expected repository:
#   docker-compose.yml with service "web" listening on container port 3000
#   no public host port mappings in the base compose file
#   app supports the environment variables documented in its .env.example

REPO="${1:-}"
if [[ -z "$REPO" ]]; then
  echo "Usage: sudo bash install-hostm.sh https://github.com/OWNER/HOSTM.git"
  exit 1
fi
if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo bash $0 <GitHub-repo-url>"
  exit 1
fi

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl git nginx openssl
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker nginx

if ! ip link show tailscale0 >/dev/null 2>&1; then
  echo "ERROR: tailscale0 interface not found. Install and connect Tailscale first."
  exit 1
fi
TS_IP="$(ip -4 -o addr show dev tailscale0 | awk '{split($4,a,"/"); print a[1]; exit}')"
if [[ -z "$TS_IP" || "$TS_IP" != 100.* ]]; then
  echo "ERROR: Could not detect a Tailscale IPv4 address on tailscale0."
  exit 1
fi

APP_DIR="/opt/hostm"
if [[ -e "$APP_DIR" ]]; then
  echo "ERROR: $APP_DIR already exists. Back it up or remove it before installing."
  exit 1
fi
git clone --depth 1 "$REPO" "$APP_DIR"
cd "$APP_DIR"

if [[ ! -f docker-compose.yml ]]; then
  echo "ERROR: Repository must contain docker-compose.yml."
  exit 1
fi

# Compose override keeps the web container reachable only from localhost.
# The base compose file must not publish any other web/admin ports.
cat > docker-compose.tailscale.yml <<'YAML'
services:
  web:
    ports:
      - "127.0.0.1:3000:3000"
YAML

if [[ ! -f .env ]]; then
  if [[ -f .env.example ]]; then
    cp .env.example .env
  else
    touch .env
  fi
fi
chmod 600 .env

# Generate deployment secrets and append only if not already present.
set_env_if_missing() {
  local key="$1" value="$2"
  if ! grep -qE "^${key}=" .env; then
    printf '%s=%s\n' "$key" "$value" >> .env
  fi
}
set_env_if_missing APP_URL "http://${TS_IP}:8081"
set_env_if_missing APP_PORT "3000"
set_env_if_missing SESSION_SECRET "$(openssl rand -hex 32)"
set_env_if_missing DB_PASSWORD "$(openssl rand -hex 24)"
set_env_if_missing REDIS_PASSWORD "$(openssl rand -hex 24)"

# Ask for the initial administrator account.
echo
echo "Create the first HOSTM administrator account:"
read -r -p "Admin username: " ADMIN_USERNAME
read -r -p "Admin email: " ADMIN_EMAIL
while true; do
  read -r -s -p "Admin password (minimum 12 characters): " ADMIN_PASSWORD
  echo
  if [[ ${#ADMIN_PASSWORD} -ge 12 ]]; then
    break
  fi
  echo "Password must be at least 12 characters."
done

# Store credentials in the private .env file. The HOSTM app must implement
# one-time bootstrap from these variables, hash the password, create the
# admin account, and then remove/disable these bootstrap variables.
write_env_quoted() {
  local key="$1" value="$2" escaped
  escaped=${value//\\\\/\\\\\\\\}
  escaped=${escaped//\\\"/\\\\\\\"}
  sed -i "/^${key}=/d" .env
  printf '%s="%s"\\n' "$key" "$escaped" >> .env
}
write_env_quoted HOSTM_BOOTSTRAP_ADMIN_USERNAME "$ADMIN_USERNAME"
write_env_quoted HOSTM_BOOTSTRAP_ADMIN_EMAIL "$ADMIN_EMAIL"
write_env_quoted HOSTM_BOOTSTRAP_ADMIN_PASSWORD "$ADMIN_PASSWORD"
unset ADMIN_PASSWORD
chmod 600 .env

# Nginx listens only on the Tailscale address, not on 0.0.0.0.
cat > /etc/nginx/sites-available/hostm <<NGINX
server {
    listen ${TS_IP}:8081;
    server_name _;
    client_max_body_size 100m;

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 300s;
    }
}
NGINX
ln -sfn /etc/nginx/sites-available/hostm /etc/nginx/sites-enabled/hostm
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx

docker compose -f docker-compose.yml -f docker-compose.tailscale.yml config >/dev/null
docker compose -f docker-compose.yml -f docker-compose.tailscale.yml up -d --build

echo
echo "HOSTM deploy started."
echo "Open: http://${TS_IP}:8081 (from a device connected to your Tailscale network)"
echo "Check: cd ${APP_DIR} && docker compose -f docker-compose.yml -f docker-compose.tailscale.yml logs -f"
echo "IMPORTANT: Finish app-specific database migrations and create the first admin using your project's documented commands."
