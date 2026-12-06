# Anonymous install ping

> For install counts, the owner chooses a default-on anonymous ping with opt-out, accepting limited CDN request logs.

## Context

The owner decides the install-channel policy on [#2121](https://github.com/me2resh/apexyard/issues/2121).
The CLI sends the anonymous install ping to `https://apexyard.ai/i` during `apexyard init`.
The outside host is apexyard.ai.
The hosting side reuses the existing install-count stack, as the owner directs.

## Options Considered

| Option | Pros | Cons |
|--------|------|------|
| No ping | No install request leaves the machine. | The owner receives no install counts. |
| Opt-in ping | Users explicitly enable collection. | Counts cover only users who enable collection. |
| Default-on anonymous ping with opt-out | Counts include installs across channels. | Users must disable collection before init to prevent the first request. |

## Decision

Chosen: **default-on anonymous ping with opt-out**, because the owner needs install counts by channel.
The owner makes this decision on #2121.
The payload contains exactly five fields:

| Field | Value |
|-------|-------|
| `install_id` | Random 16 bytes, encoded as 32 hexadecimal characters, stored with mode `0600`. |
| `cli_version` | CLI version stamped at build time. An unstamped source checkout uses its framework version or `unknown`. |
| `os` | `darwin`, `linux`, `freebsd`, `mingw`, `msys`, `cygwin`, `windows`, or `other`. |
| `agent` | `claude`, `codex`, `cursor`, `opencode`, `pi`, or `other`. |
| `channel` | `brew`, `npx`, `curl`, or `unknown`. |

CI and `APEXYARD_TELEMETRY_DRY_RUN` never send to the default endpoint.
`CI` accepts `true`, `1`, `yes`, and `on`, ignoring letter case.
Nonempty `JENKINS_URL`, `TF_BUILD`, and `GITHUB_ACTIONS` also identify CI.
`APEXYARD_TELEMETRY_DRY_RUN` accepts `1`, `true`, `TRUE`, `yes`, and `YES`.
A custom `APEXYARD_TELEMETRY_URL` still receives the event.

`APEXYARD_TELEMETRY=0`, `false`, `off`, or `no` disables the ping, ignoring letter case.
`DO_NOT_TRACK=1` also disables the ping.
The notice names the endpoint, payload fields, opt-out, and curl's `User-Agent: curl/<version>` header.

## Consequences

- The service stores no IP address.
- The content delivery network (CDN) access logs retain the IP address and user agent for 90 days.
- The owner waives the no-IP-in-logs criterion on 6 December 2026 on the hosting ticket.
- The request ignores curl configuration and restricts the default endpoint to HTTPS.
- A failed request does not fail init. The request has a three-second time limit.
- Hosting storage and log retention remain outside this checkout's verification scope.

## Artifacts

- [Owner decision and install-channel ticket #2121](https://github.com/me2resh/apexyard/issues/2121).
- [Implementation PR #2234](https://github.com/me2resh/apexyard/pull/2234).
- `bin/_lib-telemetry.sh` implements the request and opt-out.
- `.claude/hooks/tests/test_install_channel.sh` verifies request arguments and suppression rules.
