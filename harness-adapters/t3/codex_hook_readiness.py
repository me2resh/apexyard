#!/usr/bin/env python3
"""Read native Codex hook trust without starting a turn or changing configuration."""

import asyncio
import json
import os
from pathlib import Path
import subprocess
import sys


async def read_runtime(process, root):
    async def send(message):
        process.stdin.write((json.dumps(message) + "\n").encode())
        await process.stdin.drain()

    async def request(request_id, method, params):
        await send({"id": request_id, "method": method, "params": params})
        while True:
            response = await process.stdout.readline()
            if not response:
                raise ValueError("Codex app-server exited before replying.")
            reply = json.loads(response)
            if reply.get("id") == request_id:
                if "error" in reply:
                    raise ValueError(f"Codex app-server rejected {method}.")
                return reply["result"]

    await request(1, "initialize", {
        "clientInfo": {"name": "apexyard_t3_hook_check", "version": "1.0.0"},
        "capabilities": {"experimentalApi": True},
    })
    await send({"method": "initialized"})
    config = await request(2, "config/read", {"cwd": str(root), "includeLayers": False})
    features = config["config"].get("features") or {}
    if features.get("hooks", features.get("codex_hooks")) is False:
        raise ValueError("Codex has hooks disabled.")
    return await request(3, "hooks/list", {"cwds": [str(root)]})


def check_generated_hooks(root):
    if not ((root / ".apexyard-fork").is_file() or (root / "onboarding.yaml").is_file()):
        raise ValueError("The workspace is outside an ApexYard ops checkout.")
    # Run the installed launcher source, never a script from the workspace
    # whose hook trust is currently being checked.
    command = Path(__file__).resolve().parents[2] / "bin" / "sync-codex-adapter.sh"
    result = subprocess.run(
        ["bash", str(command), "--check-hooks", "--root", str(root), "--target-root", str(root)],
        cwd=root, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5,
    )
    if result.returncode:
        raise ValueError("Generated hooks have drifted. Run the ApexYard worktree setup action.")


def check_inventory(root, inventory):
    source = root / ".codex" / "hooks.json"
    groups = json.loads(source.read_text(encoding="utf-8"))["hooks"]["PreToolUse"]
    expected = {(group.get("matcher"), hook["command"]) for group in groups for hook in group["hooks"]}
    if not expected:
        raise ValueError("No generated PreToolUse hooks.")

    workspace = next((entry for entry in inventory["data"] if entry["cwd"] == str(root)), None)
    if workspace is None or workspace["errors"]:
        raise ValueError("Codex could not load the worktree's hooks.")
    sources = {str(source)}
    worktrees = subprocess.run(
        ["git", "worktree", "list", "--porcelain", "-z"], cwd=root, check=True,
        capture_output=True, timeout=5,
    ).stdout
    first_entry = worktrees.split(b"\0\0", 1)[0].split(b"\0")
    if first_entry[0].startswith(b"worktree ") and b"bare" not in first_entry:
        # Codex may load the corresponding project layer from the main Git
        # checkout. Require the same generated definitions for either source.
        main_source = Path(os.fsdecode(first_entry[0][len(b"worktree "):])) / ".codex" / "hooks.json"
        sources.add(str(main_source))

    ready = {path: set() for path in sources}
    for hook in workspace["hooks"]:
        path = hook["sourcePath"]
        if (path in ready and hook["eventName"] == "preToolUse"
                and hook.get("handlerType") == "command" and hook["enabled"] is True
                and hook.get("async", False) is False and hook["trustStatus"] in {"trusted", "managed"}):
            ready[path].add((hook.get("matcher"), hook["command"]))
    if not any(expected <= available for available in ready.values()):
        raise ValueError("Required PreToolUse hooks are missing, disabled, or need review in /hooks.")
    return len(expected)


async def check_hooks(root):
    process = await asyncio.create_subprocess_exec(
        os.environ.get("APEXYARD_T3_CODEX_BIN") or "codex", "app-server", "--listen", "stdio://",
        cwd=root, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL, limit=4 * 1024 * 1024,
    )
    try:
        inventory = await asyncio.wait_for(read_runtime(process, root), timeout=8)
    except asyncio.TimeoutError:
        raise ValueError("Codex app-server readiness check timed out.") from None
    finally:
        if process.returncode is None:
            try:
                process.terminate()
            except ProcessLookupError:
                pass
            try:
                await asyncio.wait_for(process.wait(), timeout=1)
            except asyncio.TimeoutError:
                process.kill()
                await process.wait()

    count = check_inventory(root, inventory)
    print(f"Codex hook readiness passed. {count} ApexYard PreToolUse hooks are enabled and trusted.")

if __name__ == "__main__":
    try:
        asyncio.run(check_hooks(Path(sys.argv[1])))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        sys.exit(f"ERROR: Codex hook readiness failed. {error}")
