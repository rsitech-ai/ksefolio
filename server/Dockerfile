# Multi-stage build for ksefolio-server (api + worker roles from one binary).
# Build from repository root:
#   docker build -f server/Dockerfile -t ksefolio-server .
#
# Base images pinned by manifest-list digest (Scorecard Pinned-Dependencies).
# Re-resolve with: docker buildx imagetools inspect <image>:<tag>
# Digest pins alone are NOT a Scorecard pass / Gate F / SLSA.

FROM rust:1-bookworm@sha256:77fac8b98f9f46062bb680b6d25d5bcaabfc400143952ebc572e924bcbedc3fa AS builder
WORKDIR /src

# Contracts are embedded at compile time (OpenAPI hash); migrations via sqlx::migrate!.
COPY contracts ./contracts
COPY server ./server

WORKDIR /src/server
RUN cargo build --release --bin ksefolio-server

FROM debian:bookworm-slim@sha256:7b140f374b289a7c2befc338f42ebe6441b7ea838a042bbd5acbfca6ec875818 AS runtime
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --create-home --uid 10001 ksefolio

COPY --from=builder /src/server/target/release/ksefolio-server /usr/local/bin/ksefolio-server

USER ksefolio
WORKDIR /var/lib/ksefolio
EXPOSE 8080
ENTRYPOINT ["ksefolio-server"]
CMD ["api", "--bind", "0.0.0.0:8080"]
