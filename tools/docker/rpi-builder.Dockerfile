FROM debian:bookworm

ARG DEBIAN_MIRROR=
ARG RUSTUP_DIST_SERVER=
ARG RUSTUP_UPDATE_ROOT=
ARG CARGO_REGISTRY=

ENV DEBIAN_FRONTEND=noninteractive
ENV RUSTUP_HOME=/opt/rustup
ENV CARGO_HOME=/opt/cargo
ENV PATH="/opt/cargo/bin:${PATH}"
ENV CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc

RUN if [ -n "$DEBIAN_MIRROR" ]; then \
        DEBIAN_MIRROR="${DEBIAN_MIRROR%/}"; \
        case "$DEBIAN_MIRROR" in \
          https://*) DEBIAN_MIRROR="http://${DEBIAN_MIRROR#https://}" ;; \
        esac; \
        sed -i \
          -e "s|https://deb.debian.org/debian-security|${DEBIAN_MIRROR}-security|g" \
          -e "s|http://deb.debian.org/debian-security|${DEBIAN_MIRROR}-security|g" \
          -e "s|https://security.debian.org/debian-security|${DEBIAN_MIRROR}-security|g" \
          -e "s|http://security.debian.org/debian-security|${DEBIAN_MIRROR}-security|g" \
          -e "s|https://deb.debian.org/debian|$DEBIAN_MIRROR|g" \
          -e "s|http://deb.debian.org/debian|$DEBIAN_MIRROR|g" \
          /etc/apt/sources.list.d/debian.sources; \
    fi

RUN apt-get update -o Acquire::Retries=5 \
    && apt-get install -y --no-install-recommends \
        bash \
        build-essential \
        ca-certificates \
        cmake \
        curl \
        gcc-aarch64-linux-gnu \
        g++-aarch64-linux-gnu \
        git \
        make \
        ninja-build \
        pkg-config \
    && rm -rf /var/lib/apt/lists/*

RUN if [ -n "$RUSTUP_DIST_SERVER" ]; then export RUSTUP_DIST_SERVER="$RUSTUP_DIST_SERVER"; fi; \
    if [ -n "$RUSTUP_UPDATE_ROOT" ]; then export RUSTUP_UPDATE_ROOT="$RUSTUP_UPDATE_ROOT"; fi; \
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --profile minimal --default-toolchain stable \
    && rustup target add aarch64-unknown-linux-gnu \
    && chmod -R a+rwx /opt/rustup /opt/cargo

RUN if [ -n "$CARGO_REGISTRY" ]; then \
        mkdir -p /opt/cargo; \
        { \
          echo "[source.crates-io]"; \
          echo "replace-with = 'minidaq-mirror'"; \
          echo; \
          echo "[source.minidaq-mirror]"; \
          echo "registry = \"$CARGO_REGISTRY\""; \
          echo; \
          echo "[registries.minidaq-mirror]"; \
          echo "index = \"$CARGO_REGISTRY\""; \
          echo; \
          echo "[net]"; \
          echo "git-fetch-with-cli = true"; \
        } > /opt/cargo/config.toml; \
    fi

WORKDIR /workspace
CMD ["bash"]
