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

## Automatic runner selection (GitHub Action)

Use the repository's root action from a GitHub-hosted selector job. It queries
runners available to the calling repository and chooses self-hosted labels only
if an online, idle runner matches all of them. Otherwise it emits a hosted label.

```yaml
jobs:
  select-runner:
    runs-on: ubuntu-latest
    permissions: {}
    outputs:
      runs-on: ${{ steps.select.outputs.runs-on }}
    steps:
      - id: select
        uses: swoiow/github-runner@v1 # Pin a reviewed commit SHA in production.
        with:
          token: ${{ secrets.RUNNER_READ_TOKEN }}
          allow-self-hosted: ${{ github.event.repository.private && github.ref_protected }}
          labels: self-hosted,Linux,X64,docker-local
          fallback: ubuntu-latest

  build:
    needs: select-runner
    runs-on: ${{ fromJSON(needs.select-runner.outputs.runs-on) }}
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@v6
      - run: echo "Running on $RUNNER_NAME"
```

- Set `RUNNER_READ_TOKEN` to a fine-grained PAT restricted to the calling
  repository with **Administration: Read**, or use an appropriately scoped
  GitHub App installation token. The built-in GITHUB_TOKEN normally cannot
  list repository runners. Never use the runner registration token here.
- Self-hosted execution is opt-in. The example permits protected refs in
  private repositories. PR and other non-allowlisted events always fall back.
  Allowed events are push, workflow_dispatch, schedule and release. The caller
  must independently verify trusted code and restrict runner access. Do not
  attach this persistent runner to an untrusted public repository: a modified
  workflow can bypass the selector entirely.
- Missing token, disabled opt-in, busy/offline/nonmatching runners, API errors
  and a bounded scan fall back. Labels are AND-matched case-insensitively.
  Use compatible OS, architecture and build tools in both environments.
- This is a pre-dispatch observation, not an atomic reservation. A runner can
  become busy or offline after selection; GitHub may then queue the job rather
  than switch it to hosted. Do not fan out multiple jobs from one observation
  expecting exclusive capacity. No automatic retry or duplicate deployment.
- The selector itself runs on GitHub-hosted in the example.

Run the dependency-free unit tests with Node.js 24:

```bash
node --test action/select-runner.test.cjs
```
