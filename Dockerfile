FROM ghcr.io/actions/actions-runner:2.338.2

USER root

ARG RUST_TOOLCHAIN=1.100.0-beta
ENV RUSTUP_HOME=/opt/rustup \
    CARGO_HOME=/opt/cargo \
    CARGO_CACHE_MAX_BYTES=5368709120 \
    CARGO_CACHE_CHECK_SECONDS=3600 \
    PATH=/opt/cargo/bin:${PATH}

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg python3 python3-pip \
        python3-venv python-is-python3 build-essential pkg-config libssl-dev gosu \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL https://deb.nodesource.com/setup_24.x -o /tmp/nodesource_setup.sh \
    && bash /tmp/nodesource_setup.sh \
    && apt-get update \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -f /tmp/nodesource_setup.sh \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir -p "$RUSTUP_HOME" "$CARGO_HOME" \
    && curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs -o /tmp/rustup-init.sh \
    && sh /tmp/rustup-init.sh -y --no-modify-path --profile minimal --default-toolchain stable \
    && rm /tmp/rustup-init.sh \
    && rustup toolchain install "$RUST_TOOLCHAIN" --profile minimal \
    && rustup component add rustfmt clippy --toolchain stable \
    && rustup component add rustfmt clippy --toolchain "$RUST_TOOLCHAIN" \
    && chown -R runner:runner "$RUSTUP_HOME" "$CARGO_HOME"

COPY --chmod=0755 docker/cargo-cache-gc.py /usr/local/bin/cargo-cache-gc
COPY --chmod=0755 docker/runner-entrypoint.sh /usr/local/bin/runner-entrypoint
COPY --chmod=0755 docker/runner-service.sh /usr/local/bin/runner-service

RUN python --version \
    && pip3 --version \
    && node --version | grep -E '^v24\.' \
    && npm --version \
    && rustc --version \
    && cargo --version \
    && rustc "+${RUST_TOOLCHAIN}" --version \
    && cargo "+${RUST_TOOLCHAIN}" --version

USER root
WORKDIR /home/runner
ENTRYPOINT ["/usr/local/bin/runner-entrypoint"]
