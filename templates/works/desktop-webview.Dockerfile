# Reference Tauri v2 Linux app. Pin versions before use in a project.
# Adapt the package manager, build command, and application binary path.
FROM rust:bookworm
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl nodejs npm socat xvfb xauth libwebkit2gtk-4.1-dev \
    webkit2gtk-driver libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev \
    && rm -rf /var/lib/apt/lists/*
RUN cargo install tauri-driver --locked
RUN useradd --create-home works && mkdir /app && chown works:works /app
WORKDIR /app
USER works
# The package cache of the base image belongs to root.
ENV CARGO_HOME=/home/works/.cargo
COPY --chown=works:works . .
# The normal user builds the app. A later chown would store each built file twice.
RUN npm ci && npm run tauri build -- --no-bundle
ENV DISPLAY=:99
EXPOSE 4444
# tauri-driver listens on 127.0.0.1 only and has no option for another address.
# socat brings the published port to it.
# Registry start: xvfb-run -a sh -c 'tauri-driver --port 4446 & exec socat TCP-LISTEN:4444,fork,reuseaddr TCP:127.0.0.1:4446'
# Session capabilities: {"tauri:options":{"application":"/app/src-tauri/target/release/example-app"}}
# tauri-driver launches the built application when the client creates a session.
CMD ["xvfb-run", "-a", "sh", "-c", "tauri-driver --port 4446 & exec socat TCP-LISTEN:4444,fork,reuseaddr TCP:127.0.0.1:4446"]
