FROM ghcr.io/actions/actions-runner:latest

USER root

ENV RUSTUP_HOME=/opt/rustup \
    CARGO_HOME=/opt/cargo \
    CARGO_CACHE_MAX_BYTES=5368709120 \
    CARGO_CACHE_CHECK_SECONDS=3600 \
    PATH=/opt/cargo/bin:${PATH}

# System dependencies, GitHub CLI and Node.js
RUN set -eux; \
    install -d -m 0755 /etc/apt/keyrings; \
    curl -fsSL \
        https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o /etc/apt/keyrings/githubcli.gpg; \
    curl -fsSL \
        https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
        -o /etc/apt/keyrings/nodesource.asc; \
    chmod 644 \
        /etc/apt/keyrings/githubcli.gpg \
        /etc/apt/keyrings/nodesource.asc; \
    arch="$(dpkg --print-architecture)"; \
    echo "deb [arch=${arch} signed-by=/etc/apt/keyrings/githubcli.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list; \
    echo "deb [arch=${arch} signed-by=/etc/apt/keyrings/nodesource.asc] https://deb.nodesource.com/node_24.x nodistro main" \
        > /etc/apt/sources.list.d/nodesource.list; \
    printf 'Package: nodejs\nPin: origin deb.nodesource.com\nPin-Priority: 600\n' \
        > /etc/apt/preferences.d/nodejs; \
    \
    # Install dependencies
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive \
        apt-get install -y --no-install-recommends \
            ca-certificates \
            curl \
            gnupg \
            python3 \
            python3-pip \
            python3-venv \
            python-is-python3 \
            build-essential \
            pkg-config \
            libssl-dev \
            gosu \
            gh \
            nodejs; \
    \
    # Verify installed dependencies
    python --version; \
    pip3 --version; \
    gh --version; \
    node --version | grep -E '^v24\.'; \
    npm --version; \
    \
    # Clean package manager caches and installation logs
    apt-get clean; \
    rm -rf \
        /var/lib/apt/lists/* \
        /var/lib/apt/periodic/* \
        /var/cache/apt/archives/* \
        /var/cache/apt/*.bin \
        /var/log/apt/* \
        /root/.cache/pip \
        /root/.npm/_cacache \
        /root/.npm/_logs; \
    rm -f \
        /var/log/dpkg.log \
        /var/log/alternatives.log

# Rust toolchains
ARG RUST_TOOLCHAIN=1.100.1

RUN set -eux; \
    \
    # Initialize Rust directories with correct ownership
    install -d -m 0755 -o runner -g runner \
        "$RUSTUP_HOME" \
        "$CARGO_HOME"; \
    \
    # Isolate temporary build artifacts
    build_tmp="$(mktemp -d)"; \
    trap 'rm -rf "$build_tmp"' EXIT; \
    chown runner:runner "$build_tmp"; \
    \
    # Download Rustup installer
    curl --proto '=https' --tlsv1.2 -fsSL \
        https://sh.rustup.rs \
        -o "$build_tmp/rustup-init.sh"; \
    chmod 0644 "$build_tmp/rustup-init.sh"; \
    \
    # Install and verify Rust toolchains as runner
    gosu runner env \
        HOME=/home/runner \
        USER=runner \
        LOGNAME=runner \
        TMPDIR="$build_tmp" \
        sh -eux -c ' \
            sh "$TMPDIR/rustup-init.sh" \
                -y \
                --no-modify-path \
                --profile minimal \
                --default-toolchain none; \
            \
            rustup toolchain install stable \
                --profile minimal \
                --component rustfmt \
                --component clippy; \
            \
            rustup toolchain install "$1" \
                --profile minimal \
                --component rustfmt \
                --component clippy; \
            \
            rustup default stable; \
            \
            rustc --version; \
            cargo --version; \
            rustfmt --version; \
            cargo clippy --version; \
            rustc "+$1" --version; \
            cargo "+$1" --version; \
            rustfmt "+$1" --version; \
            cargo "+$1" clippy --version; \
        ' sh "$RUST_TOOLCHAIN"; \
    \
    # Clean Rustup download caches and temporary artifacts
    for cache_dir in \
        "$RUSTUP_HOME/downloads" \
        "$RUSTUP_HOME/tmp"; \
    do \
        if [ -d "$cache_dir" ]; then \
            find "$cache_dir" -mindepth 1 -delete; \
        fi; \
    done; \
    rm -rf "$build_tmp"; \
    trap - EXIT

# Runner lifecycle and runtime cache management
COPY --chmod=0755 docker/cargo-cache-gc.py /usr/local/bin/cargo-cache-gc
COPY --chmod=0755 docker/runner-entrypoint.sh /usr/local/bin/runner-entrypoint
COPY --chmod=0755 docker/runner-service.sh /usr/local/bin/runner-service

WORKDIR /home/runner

ENTRYPOINT ["/usr/local/bin/runner-entrypoint"]
