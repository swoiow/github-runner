#!/usr/bin/env bash
set -Eeuo pipefail

BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$BASE_DIR"
COMPOSE=(docker compose -f "$BASE_DIR/compose.yaml")
CONTAINER=github-runner
STATE_DIR="$BASE_DIR/data/runner-identity"

usage() {
  cat <<'USAGE'
Usage: bash runner.sh build|start|stop
  build  Build the image (does not touch existing runner registration).
  start  Auto-migrate existing container identity, then start/recreate if needed.
  stop   Stop runner container without unregistering or deleting state.
USAGE
}

require_docker() {
  command -v docker >/dev/null || { echo 'Docker CLI not found' >&2; exit 1; }
  docker info >/dev/null 2>&1 || { echo 'Docker daemon unavailable' >&2; exit 1; }
  docker compose version >/dev/null 2>&1 || { echo 'Docker Compose v2 required' >&2; exit 1; }
}

exists() { docker container inspect "$CONTAINER" >/dev/null 2>&1; }

migrate_identity() {
  mkdir -p "$STATE_DIR"
  chmod 700 "$STATE_DIR"
  # Never overwrite a persistent identity, even if the prior container still exists.
  if [[ -e "$STATE_DIR/.runner" || -e "$STATE_DIR/.credentials" ]]; then
    echo '[identity] persistent identity already present'
    return
  fi
  if ! exists; then
    echo '[identity] no existing container; first-time registration if needed'
    return
  fi

  echo '[identity] existing container detected; preserving registration before replacement'
  docker stop --time 45 "$CONTAINER" >/dev/null
  tmp="$(mktemp -d "$BASE_DIR/data/.identity-migrate.XXXXXXXX")"
  chmod 700 "$tmp"
  # Keep the original container untouched if any required file cannot be copied.
  if ! docker cp "$CONTAINER:/home/runner/.runner" "$tmp/.runner" \
     || ! docker cp "$CONTAINER:/home/runner/.credentials" "$tmp/.credentials"; then
    rm -rf -- "$tmp"
    echo '[identity] failed to copy .runner/.credentials; old container retained' >&2
    exit 1
  fi
  if docker cp "$CONTAINER:/home/runner/.credentials_rsaparams" "$tmp/.credentials_rsaparams" >/dev/null 2>&1; then
    :
  fi
  [[ -s "$tmp/.runner" && -s "$tmp/.credentials" ]] || {
    rm -rf -- "$tmp"
    echo '[identity] copied registration files are empty; old container retained' >&2
    exit 1
  }
  for name in .runner .credentials .credentials_rsaparams; do
    if [[ -f "$tmp/$name" ]]; then
      mv -- "$tmp/$name" "$STATE_DIR/$name"
      chmod 600 "$STATE_DIR/$name"
    fi
  done
  rmdir "$tmp"
  # Removing this *container* does not remove its named volumes or registration.
  # Required when the previous container belonged to a different Compose project.
  docker rm "$CONTAINER" >/dev/null
  echo '[identity] migration complete; legacy container removed'
}

cmd="${1:-}"
case "$cmd" in
  build)
    require_docker
    "${COMPOSE[@]}" build
    ;;
  start)
    require_docker
    # Build first, so failed builds cannot disrupt the currently running runner.
    if ! docker image inspect local/github-runner:node24-python-rust >/dev/null 2>&1; then
      "${COMPOSE[@]}" build
    fi
    migrate_identity
    "${COMPOSE[@]}" up -d --no-build
    ;;
  stop)
    require_docker
    "${COMPOSE[@]}" stop --timeout 45
    ;;
  *) usage; exit 2 ;;
esac
