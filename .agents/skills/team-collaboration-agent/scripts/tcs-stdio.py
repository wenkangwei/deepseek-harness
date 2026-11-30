#!/usr/bin/env python3
"""TCS stdio bridge: expose a remote TCS MCP server to Claude Desktop as stdio.

Claude Desktop starts this as a normal local command. The bridge opens a
Streamable HTTP connection to the TCS server and forwards MCP messages both ways.
It is environment-agnostic: production, gray, or any other deployment is
selected only by `MCP_URL` + `MCP_TOKEN` (or the sidecar `tcs.conf`).

Configuration, highest priority first:
    MCP_URL / MCP_TOKEN environment variables
    tcs.conf next to this script (URL=... / TOKEN=...)
    legacy tcs-gray.conf next to this script (kept for existing installs)

There is intentionally no built-in URL or token: a missing value is a setup
error, not a reason to silently connect somewhere else.
"""

import asyncio
import os
import sys
from pathlib import Path

import anyio
from mcp.client.streamable_http import create_mcp_http_client, streamable_http_client
from mcp.server.stdio import stdio_server

CONF_NAMES = ("tcs.conf", "tcs-gray.conf")  # legacy name kept as fallback


def _load_conf() -> dict[str, str]:
    """Read URL=/TOKEN= lines from the first sidecar file that exists."""
    base = Path(__file__).resolve().parent
    for name in CONF_NAMES:
        path = base / name
        if not path.exists():
            continue
        conf: dict[str, str] = {}
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            conf[key.strip()] = value.strip().strip("\"'")
        return conf
    return {}


def _settings() -> tuple[str, str]:
    conf = _load_conf()
    url = (os.environ.get("MCP_URL") or conf.get("URL") or "").strip()
    token = (os.environ.get("MCP_TOKEN") or conf.get("TOKEN") or "").strip()
    missing = [name for name, value in (("URL", url), ("TOKEN", token)) if not value]
    if missing:
        raise SystemExit(
            "tcs-stdio: missing " + "/".join(missing)
            + " (set MCP_URL/MCP_TOKEN or write tcs.conf next to this script)"
        )
    return url, token


async def _pump(src, dst) -> None:
    """Forward every message from src to dst until either side closes."""
    try:
        async for msg in src:
            await dst.send(msg)
    except Exception:
        # One side closing is a normal shutdown; the task group handles the rest.
        pass


async def main() -> None:
    url, token = _settings()
    http_client = create_mcp_http_client(headers={"Authorization": f"Bearer {token}"})
    async with (
        stdio_server() as (client_read, client_write),
        streamable_http_client(url, http_client=http_client) as (server_read, server_write),
        anyio.create_task_group() as tg,
    ):
        tg.start_soon(_pump, client_read, server_write)  # Desktop -> server
        tg.start_soon(_pump, server_read, client_write)  # server -> Desktop
        await asyncio.Event().wait()


if __name__ == "__main__":
    try:
        anyio.run(main)
    except KeyboardInterrupt:
        sys.exit(0)
