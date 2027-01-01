# Works container references

Copy the matching Dockerfile into the managed project.
Adapt its dependencies and build command to that project.
Exclude secrets, local configuration, caches, and `.git` with the project's `.dockerignore`.
The launcher streams the PR archive to Docker without extracting files onto the host.
It mounts no host paths into the container.
It passes declared environment names only at runtime, never during image build.

Set `container.dockerfile` to the project-relative path.
Set `container.app_port` for web apps or `container.webdriver_port` for desktop web views.
Set `ready` to an HTTP URL on `127.0.0.1` at that port.
A web app must listen on `0.0.0.0` inside the container.
A desktop web view must expose the shell's WebDriver bridge, including its `/status` endpoint.
The launcher waits for `value.ready: true` before reporting desktop readiness.

The Dockerfile installs dependencies and builds the application.
The launcher overrides its entrypoint with `/bin/sh`.
It runs registry `seed`, then registry `start`, inside the image's working directory.
For the desktop reference, use this `start`:

```yaml
start: "xvfb-run -a sh -c 'tauri-driver --port 4446 & exec socat TCP-LISTEN:4444,fork,reuseaddr TCP:127.0.0.1:4446'"
```

`tauri-driver` listens on `127.0.0.1` only and has no option for another address.
`socat` brings the published port to it.
The driver starts the application when Salim creates a session.

The image build counts toward `run_timeout_seconds`, which defaults to 1800.
The live run built the image in about 5 minutes.
Set a higher limit for a larger application.

## Known network risk

The container can reach `host.docker.internal`, the bridge gateway, and cloud metadata addresses.
Loopback publication restricts inbound access only.
Run on a host without cloud metadata access, or use a Docker network with no egress.
The launcher does not configure that network.

Images and containers carry the label `apexyard.works=<run-id>`.
Use Docker label filters to find leftovers after an interrupted launcher or cleanup failure.

## WebDriver client

A WebDriver session connects Salim to one application window.
The client prints the session identifier from `session` and the element identifier from `find`.
Use those identifiers in subsequent commands.
Global options precede the verb.

```bash
wd="$ops_root/bin/apexyard-wd"
url=http://127.0.0.1:4444
session=$("$wd" --url "$url" session '{"tauri:options":{"application":"/app/src-tauri/target/release/example-app"}}')
element=$("$wd" --url "$url" --session "$session" find '#name')
"$wd" --url "$url" --session "$session" watch-requests
"$wd" --url "$url" --session "$session" type "$element" 'Example'
"$wd" --url "$url" --session "$session" click "$element"
"$wd" --url "$url" --session "$session" text "$element"
"$wd" --url "$url" --session "$session" source
"$wd" --url "$url" --session "$session" screenshot evidence.png
"$wd" --url "$url" --session "$session" requests
"$wd" --url "$url" --session "$session" end
```

`session` accepts a W3C `alwaysMatch` capabilities object.
`find` accepts a CSS selector.
`text` and `source` print text.
`screenshot` writes decoded PNG bytes to the given path.
Other verbs print their WebDriver result as JSON.
An HTTP or WebDriver error exits with status 2 and reports `INCOMPLETE`.

`watch-requests` installs one fixed framework script in the current page.
It records method, URL, and response status for fetch and XMLHttpRequest calls.
It retains at most 1000 records and records no request bodies.
`requests` reads those records through another fixed script.
Reinstall the watcher after a page reload.
The client has no reload verb. Use `end` and a new `session` to start the application again.
No verb accepts caller-supplied JavaScript.
Native IPC can bypass the watcher in some shells and versions. See [Live verification](#live-verification).
Use visible changes or saved values after reload as effect evidence for native IPC.

## Live verification

Both kinds passed a live run on 1 January 2027 (me2resh/apexyard#2238).
Salim gave the verdict `WORKS` for each run.

| Run | Result |
|---|---|
| Fork PR on a practice web project, in the container, with host Playwright on the loopback port | `WORKS` |
| Practice Tauri app, in the container, with `bin/apexyard-wd` on the WebDriver bridge | `WORKS` |

The desktop run used this recipe and these versions:

| Part | Version |
|---|---|
| Base image `rust:bookworm` | Debian 12.15 on arm64, rustc 1.101.0 |
| `tauri-driver` | 2.2.0 |
| `webkit2gtk-driver` and `libwebkit2gtk-4.1` | 2.50.6 |
| Xvfb | 21.1.7 |
| `socat` | 1.7.4.4 |
| Tauri and wry | 2.13.1 and 0.58.3 |

The native IPC call of the app appeared in `requests`:

```json
[{"status": 200, "method": "POST", "url": "ipc://localhost/save_name"}]
```

The evidence covers this app and these versions only.
The run did not cover an amd64 host.

Repeat the desktop run after a change of the recipe or of the driver:

1. Build a practice desktop project at the approved PR head.
2. Start its Linux WebDriver bridge with the launcher.
3. Create a session with the built application path.
4. Capture source, text, and a screenshot through the client.
5. Install request monitoring before operating a control that uses native IPC.
6. Record whether that IPC call appears in `requests`.
7. Verify its effect through a visible change or a saved value after a new session.
8. End the session and stop the launcher.
9. Confirm that the container and image no longer exist.
10. Record shell, driver, engine, and image versions with the evidence.
