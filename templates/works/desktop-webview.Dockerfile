# Reference Tauri v2 Linux app. Pin versions before use in a project.
# Adapt the package manager, build command, and application binary path.
FROM rust:bookworm
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl nodejs npm xvfb xauth libwebkit2gtk-4.1-dev \
    webkit2gtk-driver libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev \
    && rm -rf /var/lib/apt/lists/*
RUN cargo install tauri-driver --locked
WORKDIR /app
COPY . .
RUN npm ci && npm run tauri build -- --no-bundle
RUN useradd --create-home works && chown -R works:works /app
USER works
ENV DISPLAY=:99
EXPOSE 4444
# Registry start: xvfb-run -a tauri-driver --host 0.0.0.0 --port 4444
# Session capabilities: {"tauri:options":{"application":"/app/src-tauri/target/release/example-app"}}
# tauri-driver launches the built application when the client creates a session.
CMD ["xvfb-run", "-a", "tauri-driver", "--host", "0.0.0.0", "--port", "4444"]
