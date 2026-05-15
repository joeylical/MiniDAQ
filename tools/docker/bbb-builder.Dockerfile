FROM debian:bookworm

ARG DEBIAN_MIRROR=

ENV DEBIAN_FRONTEND=noninteractive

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
        gcc-arm-linux-gnueabihf \
        g++-arm-linux-gnueabihf \
        git \
        make \
        ninja-build \
        pkg-config \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace
CMD ["bash"]
