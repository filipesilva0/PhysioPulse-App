FROM rust:1.97-slim-bookworm AS build
# whisper.cpp (speech-to-text, built into the server since 0.27.0) needs a C++ compiler and CMake. The image is built
# on the clinic server itself, so whisper.cpp's native CPU flags (AVX2 on the i5-8500T) are the right ones.
RUN apt-get update && apt-get install -y --no-install-recommends cmake g++ make && rm -rf /var/lib/apt/lists/*
ENV WHISPER_DONT_GENERATE_BINDINGS=1
WORKDIR /app
# Cargo.lock pins the crate versions that are known to build on Rust 1.97 (lopdf 0.42 needs let-chains, Rust 1.88+, and declares no rust-version). Keep the -bookworm variant: it must match the runtime image below (glibc).
COPY Cargo.toml Cargo.lock ./
COPY src ./src
# Migrations are embedded at compile time (include_str! in src/db.rs).
COPY migrations ./migrations
RUN cargo build --release --locked

FROM debian:bookworm-slim
# whisper.cpp is C++: its runtime library.
RUN apt-get update && apt-get install -y --no-install-recommends libstdc++6 && rm -rf /var/lib/apt/lists/*
RUN useradd --system --uid 10001 physiopulse
COPY --from=build /app/target/release/physiopulse-server /usr/local/bin/physiopulse-server
USER physiopulse
EXPOSE 8080
CMD ["physiopulse-server"]
