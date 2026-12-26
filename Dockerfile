# Reproducible build & verification container for Tang Primer 25K (GW5A-25A).
# Pins the exact YosysHQ oss-cad-suite release so anyone cloning this repo can
# run `make docker-check` independently of their host OS toolchain.
FROM debian:bookworm-slim

ARG OSS_CAD_TAG=2026-12-25
ARG OSS_CAD_DATE=20261225
ARG TARGETARCH

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        g++ \
        liblz4-dev \
        make \
        python3 \
        python3-serial \
        xz-utils \
        zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

RUN case "${TARGETARCH}" in \
        amd64|"") ARCH="x64" ;; \
        arm64)    ARCH="arm64" ;; \
        *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
    && URL="https://github.com/YosysHQ/oss-cad-suite-build/releases/download/${OSS_CAD_TAG}/oss-cad-suite-linux-${ARCH}-${OSS_CAD_DATE}.tgz" \
    && echo "Downloading ${URL}" \
    && curl -fsSL "${URL}" | tar -xz -C /opt

ENV PATH="/opt/oss-cad-suite/bin:${PATH}"

WORKDIR /work

CMD ["make", "check"]
