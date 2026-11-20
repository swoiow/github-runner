#!/usr/bin/env bash
set -Eeuo pipefail

cd /home/runner
STATE=/runner-state
FILES=(.runner .credentials .credentials_rsaparams)

# Config files are shared as symlinks: the runner binaries remain in the image.
for name in "${FILES[@]}"; do
  if [[ -L "$name" ]]; then
    rm "$name"
  elif [[ -e "$name" ]]; then
    # Do not silently discard an existing identity in the image/workdir.
    if [[ -e "$STATE/$name" ]]; then
      echo "[identity] refusing to overwrite both $name and $STATE/$name" >&2
      exit 1
    fi
    mv "$name" "$STATE/$name"
  fi
  if [[ -f "$STATE/$name" ]]; then
    ln -s "$STATE/$name" "$name"
  fi
done

if [[ -f "$STATE/.runner" ]]; then
  if [[ ! -s "$STATE/.credentials" ]]; then
    echo '[identity] .runner exists but .credentials is missing: refusing to re-register' >&2
    exit 1
  fi
  echo '[identity] existing GitHub runner registration restored'
else
  if [[ -f "$STATE/.credentials" ]]; then
    echo '[identity] incomplete registration state: refusing to overwrite credentials' >&2
    exit 1
  fi
  : "${RUNNER_URL:?RUNNER_URL is required for first registration}"
  : "${RUNNER_TOKEN:?RUNNER_TOKEN is required for first registration}"
  : "${RUNNER_NAME:=docker-runner-01}"
  echo '[identity] first registration'
  ./config.sh \
    --url "$RUNNER_URL" \
    --token "$RUNNER_TOKEN" \
    --name "$RUNNER_NAME" \
    --labels docker-local \
    --unattended \
    --replace
  # On the first run, config.sh writes normal files. Move them to state and
  # link them back before starting the listener.
  for name in "${FILES[@]}"; do
    if [[ -f "$name" && ! -L "$name" ]]; then
      mv "$name" "$STATE/$name"
      chmod 600 "$STATE/$name"
      ln -s "$STATE/$name" "$name"
    fi
  done
  [[ -s "$STATE/.runner" && -s "$STATE/.credentials" ]] || {
    echo '[identity] registration did not produce required identity files' >&2
    exit 1
  }
fi

# Background cache maintenance is independent of workflow scheduling.
cache_loop() {
  while :; do
    sleep "${CARGO_CACHE_CHECK_SECONDS:-3600}"
    /usr/local/bin/cargo-cache-gc || echo '[cargo-gc] error; retry next interval' >&2
  done
}
cache_loop &
gc_pid=$!

./run.sh &
runner_pid=$!

terminate() {
  trap - TERM INT
  kill -TERM "$runner_pid" 2>/dev/null || true
  kill -TERM "$gc_pid" 2>/dev/null || true
  wait "$runner_pid" 2>/dev/null || true
  wait "$gc_pid" 2>/dev/null || true
}
trap terminate TERM INT
set +e
wait "$runner_pid"
status=$?
set -e
kill -TERM "$gc_pid" 2>/dev/null || true
wait "$gc_pid" 2>/dev/null || true
exit "$status"
