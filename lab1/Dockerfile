# RTL simulation environment for the labs: iverilog 12, Python 3, make and a RISC-V GCC.
# Runs natively on amd64 (Windows / x86 Linux / Intel Mac) and arm64 (Apple Silicon).
# Usage (any OS, from this folder):  docker compose run --rm sim
# lab0, lab1 and lab2 share this exact file, because their docker-compose.yml all name the
# image soc-build.
FROM ubuntu:24.04

ARG TARGETARCH
# Pinned toolchain version; the download is checked against these sha256 sums.
ARG XPACK_VERSION=13.3.0-2
ARG XPACK_SHA256_X64=41db92866f351fa1e153d706a4a6275099bc9564c1065db2c9b83b97b512e54c
ARG XPACK_SHA256_ARM64=9f27ba2df26780052ac12b6d9236816814242e6b712a2f4607046b27f2916ae5

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends make python3 ca-certificates curl iverilog \
    && rm -rf /var/lib/apt/lists/*

# xPack GNU RISC-V Embedded GCC (riscv-none-elf-*), bundles newlib + libstdc++.
RUN set -eux; \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    case "$arch" in \
      amd64) xarch=linux-x64;   sha="${XPACK_SHA256_X64}" ;; \
      arm64) xarch=linux-arm64; sha="${XPACK_SHA256_ARM64}" ;; \
      *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    f="xpack-riscv-none-elf-gcc-${XPACK_VERSION}-${xarch}.tar.gz"; \
    curl -fsSL -o "/tmp/$f" \
      "https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases/download/v${XPACK_VERSION}/$f"; \
    echo "$sha  /tmp/$f" | sha256sum -c -; \
    tar -xzf "/tmp/$f" -C /opt; \
    rm "/tmp/$f"; \
    ln -s "/opt/xpack-riscv-none-elf-gcc-${XPACK_VERSION}" /opt/riscv

ENV PATH=/opt/riscv/bin:$PATH
WORKDIR /work/Platform
CMD ["bash"]
