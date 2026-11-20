# Persistent GitHub self-hosted Runner (Docker)

## Operations

```bash
cp .env.example .env     # First installation only: fill RUNNER_URL and RUNNER_TOKEN
bash runner.sh build     # Builds image with Node 24 / Python / Rust stable + 1.100.0-beta
bash runner.sh start     # Auto-migrates registered old container, or registers once
bash runner.sh stop      # Stops, does not unregister
```

After the first successful registration, `RUNNER_TOKEN` is not needed for routine starts or image upgrades. A token is required only if the state is missing or the GitHub-side registration was removed. Do not run `config.sh remove` when stopping the container.

## Persistent state

- `./data/runner-identity/`: only `.runner`, `.credentials`, and optionally `.credentials_rsaparams`. The Runner **binary is not persisted**; image upgrades take effect. This directory contains secrets; do not commit, back up unencrypted, or share it.
- `cargo-registry` and `cargo-git` named volumes: Cargo dependency caches. Cargo binaries / Rust toolchains stay in the image. No shared `target/` volume.
- Cargo maintenance runs inside the container every 3600 seconds, when no `Runner.Worker` is detected. When cache total exceeds 5 GiB, it attempts to evict older entries to 90% of 5 GiB. This is a **soft target**: there is no strict disk quota and a job starting simultaneously may race with maintenance. Only use with a trusted single-job runner, and do not share these volumes across multiple containers.

## Migration from an already-registered container

`bash runner.sh start` detects a container named `github-runner`. If persistent identity is absent, it stops that container, copies identity files to a protected host directory, validates required files, removes the legacy container, then starts the new Compose service. No manual `docker cp` commands are required.

If migration fails, the old container is retained (stopped) and the script exits with an error. It does not silently re-register. If the old container is missing and the identity directory is empty, use a fresh registration token.

## Restart and upgrade

- `bash runner.sh stop` then `bash runner.sh start`: preserves credentials.
- `bash runner.sh build` then `bash runner.sh start`: upgrades the image while preserving credentials.
- `docker restart github-runner` and host reboot: Compose's `restart: unless-stopped` reconnects with existing credentials.

For credentials invalidated/deleted on GitHub, an operator must deliberately reset/re-register. Avoid automatically deleting identity or repeatedly calling `--replace` on every restart.

## Notes

Registration uses the fixed label `docker-local`; change only if your workflow requires it. A runner that is actively running a job will be stopped before migration. Coordinate a maintenance window for the one-time migration. The cache cleaner is deliberately best-effort, not a guarantee against an out-of-disk condition.
