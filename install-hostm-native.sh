#!/usr/bin/env bash
set -Eeuo pipefail

# HOSTM native installer for restricted containers without Docker.
# Expects the HOSTM source repository to contain package.json and server.js.

REPO="https://github.com/kbpro12/hostm.git"
APP_DIR="/opt/hostm"
PORT="8081"

say() { printf '\n[HOSTM] %s\n' "$*"; }
fail() { printf '\n[HOSTM ERROR] %s\n' "$*" >&2; exit 1; }

if [[ "$(id -u)" -ne 0 ]]; then
  fail "Run this script as root (sudo bash install-hostm-native.sh)."
fi

for cmd in git node npm; do
  command -v "$cmd" >/dev/null 2>&1 || fail "$cmd is missing. Install it in this container first, then rerun."
done

node_major="$(node -p 'process.versions.node.split(".")[0]')"
[[ "$node_major" -ge 18 ]] || fail "Node.js 18 or newer is required. Current: $(node --version)"

if [[ -d "$APP_DIR/.git" ]]; then
  say "Updating existing source in $APP_DIR"
  git -C "$APP_DIR" pull --ff-only || fail "Could not update repo. Resolve local changes or check network access."
else
  [[ ! -e "$APP_DIR" ]] || fail "$APP_DIR already exists but is not a Git repo. Move it aside before installing."
  say "Cloning HOSTM source"
  git clone "$REPO" "$APP_DIR" || fail "Clone failed. Check that the repo contains the HOSTM application source."
fi

[[ -f "$APP_DIR/package.json" ]] || fail "Repo has no package.json. Upload/extract the HOSTM application source to the GitHub repo root first."
[[ -f "$APP_DIR/server.js" ]] || fail "Repo has no server.js. This native installer expects the starter app's server.js entry point."

cd "$APP_DIR"
say "Installing Node dependencies"
npm install --omit=dev || fail "npm install failed. Review the output above."

if [[ ! -f .env ]]; then
  session_secret="$(node -e 'process.stdout.write(require("crypto").randomBytes(48).toString("hex"))')"
  printf 'PORT=%s\nHOST=0.0.0.0\nSESSION_SECRET=%s\n' "$PORT" "$session_secret" > .env
  chmod 600 .env
  say "Created $APP_DIR/.env with a generated session secret"
else
  say "Existing .env found; leaving it unchanged"
fi

cat > "$APP_DIR/run-hostm.sh" <<'RUNNER'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /opt/hostm
set -a
[[ -f .env ]] && source .env
set +a
export PORT="${PORT:-8081}"
export HOST="${HOST:-0.0.0.0}"
exec npm start
RUNNER
chmod 750 "$APP_DIR/run-hostm.sh"

cat > "$APP_DIR/start-hostm-background.sh" <<'STARTER'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /opt/hostm
if [[ -f hostm.pid ]] && kill -0 "$(cat hostm.pid)" 2>/dev/null; then
  echo "HOSTM already running (PID $(cat hostm.pid))"
  exit 0
fi
nohup ./run-hostm.sh >> hostm.log 2>&1 &
echo $! > hostm.pid
sleep 2
if kill -0 "$(cat hostm.pid)" 2>/dev/null; then
  echo "HOSTM started. PID $(cat hostm.pid). Log: /opt/hostm/hostm.log"
else
  echo "HOSTM did not stay running. Check /opt/hostm/hostm.log"
  exit 1
fi
STARTER
chmod 750 "$APP_DIR/start-hostm-background.sh"

cat > "$APP_DIR/stop-hostm.sh" <<'STOPPER'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /opt/hostm
if [[ -f hostm.pid ]] && kill -0 "$(cat hostm.pid)" 2>/dev/null; then
  kill "$(cat hostm.pid)"
  rm -f hostm.pid
  echo "HOSTM stop signal sent."
else
  echo "HOSTM is not running according to hostm.pid."
  rm -f hostm.pid
fi
STOPPER
chmod 750 "$APP_DIR/stop-hostm.sh"

say "Starting HOSTM on port $PORT"
"$APP_DIR/start-hostm-background.sh"
say "Install step complete. Test from inside the container: curl -I http://127.0.0.1:$PORT"
say "View logs: tail -f $APP_DIR/hostm.log"
say "Start later: $APP_DIR/start-hostm-background.sh"
say "Stop: $APP_DIR/stop-hostm.sh"
say "The container/provider must publish or proxy TCP port $PORT for access from outside."
