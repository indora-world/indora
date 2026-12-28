# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Indora server image: build in a full Rust image, run in a distroless
# image as a non-root user (no shell, no package manager).
#   docker build -t indora-server server
ARG RUST_VERSION=1.100

FROM rust:${RUST_VERSION}-slim-bookworm AS build
WORKDIR /src
# Dependencies first, so code changes do not rebuild them.
COPY Cargo.toml Cargo.lock ./
RUN mkdir src && echo 'fn main() {}' > src/main.rs && touch src/lib.rs \
    && cargo build --release --locked --bin indora-server \
    && rm -rf src
COPY src src
COPY migrations migrations
RUN touch src/main.rs src/lib.rs \
    && cargo build --release --locked --bin indora-server \
    && mkdir -p /out/data

FROM gcr.io/distroless/cc-debian12:nonroot
COPY --from=build /src/target/release/indora-server /usr/local/bin/indora-server
COPY data/maps /app/maps
# Owned by the non-root user, so a named volume mounted here is writable.
COPY --from=build --chown=65532:65532 /out/data /data
ENV INDORA_BIND=0.0.0.0:7350 \
    INDORA_WORLD_DIR=/app/maps \
    INDORA_DATABASE=/data/indora.db \
    INDORA_KEY_FILE=/data/signing.key \
    INDORA_LOG_FORMAT=json
USER nonroot
EXPOSE 7350
HEALTHCHECK --interval=10s --timeout=4s --retries=3 CMD ["/usr/local/bin/indora-server", "healthcheck"]
ENTRYPOINT ["/usr/local/bin/indora-server"]
