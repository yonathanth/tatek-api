#!/usr/bin/env bash
# Runs on the server: swap in the new build, restart, check it answers, and go back if it doesn't.
# The settings live in ~/apps/tatek-gym-api/.env and are never touched here.
set -euo pipefail
name=tatek-gym-api port=4303 health=/
build="$1"
app="$HOME/apps/$name"
cd "$app"
[ -f .env ] || { echo "Missing $app/.env"; exit 1; }
grep -qE '^DATABASE_URL=.+' .env || { echo "DATABASE_URL is empty in $app/.env"; exit 1; }

rm -rf next && mkdir next
tar -xzf "$build" -C next
[ -f next/dist/main.js ] || { echo "No dist/main.js in the build; the live version is unchanged"; exit 1; }

# A clean environment: other apps' settings in the shell (DATABASE_URL!) must never reach this app.
clean() { env -i HOME="$HOME" PATH="$PATH" USER="${USER:-deploy}" LANG=C.UTF-8 "$@"; }

start() {
  clean pm2 delete "$name" >/dev/null 2>&1 || true
  # node directly, not npm, so the memory limits apply to the real process
  clean NODE_ENV=production PORT="$port" HOST=127.0.0.1 pm2 start current/dist/main.js --name "$name" \
    --cwd "$app" --node-args="--max-old-space-size=256" --max-memory-restart 350M
}
healthy() {
  for _ in $(seq 1 30); do
    curl -fsS -m 3 -o /dev/null "http://127.0.0.1:$port$health" 2>/dev/null && return 0
    sleep 2
  done
  return 1
}

rm -rf previous
[ -d current ] && mv current previous
mv next current
start
if healthy; then
  clean pm2 save >/dev/null
  echo "$name is up"
  exit 0
fi

echo "$name did not answer after the restart:"
pm2 logs "$name" --lines 40 --nostream || true
clean pm2 delete "$name" >/dev/null 2>&1 || true
if [ -d previous ]; then
  rm -rf current && mv previous current
  start
  healthy && echo "Went back to the previous version" || echo "The previous version does not answer either"
fi
clean pm2 save >/dev/null
exit 1
