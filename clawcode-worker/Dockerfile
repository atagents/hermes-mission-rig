FROM rust:1.89-bookworm AS build

ARG CLAW_REPO="https://github.com/ultraworkers/claw-code.git"
ARG CLAW_REF="main"

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl pkg-config libssl-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
RUN mkdir -p /src/claw-code \
    && curl -L "https://codeload.github.com/ultraworkers/claw-code/tar.gz/refs/heads/${CLAW_REF}" \
    | tar -xz --strip-components=1 -C /src/claw-code

WORKDIR /src/claw-code/rust
RUN cargo build --release -p claw-cli

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl git python3 tini \
    && rm -rf /var/lib/apt/lists/*

RUN useradd -m -u 1000 -s /bin/bash clawcode

COPY --from=build /src/claw-code/rust/target/release/claw /usr/local/bin/claw

USER clawcode
ENV HOME=/home/clawcode
WORKDIR /work

ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["bash", "-lc", "mkdir -p /work && tail -f /dev/null"]
