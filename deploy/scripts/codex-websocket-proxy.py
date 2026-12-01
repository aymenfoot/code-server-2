#!/usr/bin/env python3
"""
Codex WebSocket Proxy for LiteLLM

Codex CLI v0.172.0 uses the OpenAI Responses API which requires WebSocket
connections on /v1/responses. LiteLLM proxy does not support WebSocket
upgrades on this endpoint, returning 403 Forbidden.

This proxy bridges Codex's WebSocket connection to LiteLLM's HTTP endpoint:
  Codex (WebSocket) -> this proxy -> LiteLLM (HTTP POST /v1/responses)

Usage:
  export NVIDIA_API_KEY="your-key"
  export LITELLM_MASTER_KEY="your-master-key"
  python deploy/scripts/codex-websocket-proxy.py

Then configure Codex:
  openai_base_url = "http://127.0.0.1:9000/v1"
"""

import asyncio
import json
import logging
import os
import sys
from typing import Optional

import httpx
import websockets

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
logger = logging.getLogger("codex-websocket-proxy")

LITELLM_URL = os.environ.get("LITELLM_URL", "http://127.0.0.1:4000/v1/responses")
LITELLM_MASTER_KEY = os.environ.get("LITELLM_MASTER_KEY", "")
PROXY_HOST = os.environ.get("PROXY_HOST", "127.0.0.1")
PROXY_PORT = int(os.environ.get("PROXY_PORT", "9000"))


async def handle_codex_websocket(websocket):
    """Handle a WebSocket connection from Codex CLI.

    Codex connects via WebSocket to /v1/responses and sends/receives
    OpenAI Responses API messages. We bridge each message to an HTTP
    POST to LiteLLM and stream the response back.
    """
    client_addr = websocket.remote_address
    path = getattr(websocket.request, "path", "/v1/responses")
    logger.info("Codex WebSocket connected from %s path=%s", client_addr, path)

    # Normalize path: Codex expects /v1/responses
    if not path or path == "/":
        path = "/v1/responses"

    try:
        async for message in websocket:
            logger.debug("Received from Codex: %s", message[:200])

            # Parse the incoming message to determine if it's a response.create
            try:
                payload = json.loads(message)
            except json.JSONDecodeError:
                logger.warning("Invalid JSON from Codex: %s", message[:100])
                await websocket.send(
                    json.dumps({"type": "error", "error": "Invalid JSON"})
                )
                continue

            # Forward to LiteLLM via HTTP POST
            headers = {"Content-Type": "application/json"}
            if LITELLM_MASTER_KEY:
                headers["Authorization"] = f"Bearer {LITELLM_MASTER_KEY}"

            try:
                async with httpx.AsyncClient(timeout=60.0) as client:
                    resp = await client.post(
                        LITELLM_URL,
                        json=payload,
                        headers=headers,
                    )

                # Send the HTTP response status and body back via WebSocket
                result = {
                    "type": "http_response",
                    "status": resp.status_code,
                    "body": resp.text,
                }
                await websocket.send(json.dumps(result))
                logger.debug(
                    "Sent HTTP %d response to Codex", resp.status_code
                )

            except httpx.RequestError as exc:
                logger.error("LiteLLM request failed: %s", exc)
                await websocket.send(
                    json.dumps(
                        {
                            "type": "error",
                            "error": f"LiteLLM request failed: {exc}",
                        }
                    )
                )
            except Exception as exc:
                logger.error("Unexpected error: %s", exc)
                await websocket.send(
                    json.dumps({"type": "error", "error": str(exc)})
                )

    except websockets.exceptions.ConnectionClosed:
        logger.info("Codex WebSocket disconnected from %s", client_addr)
    except Exception as exc:
        logger.error("WebSocket handler error: %s", exc)


async def main():
    logger.info(
        "Starting Codex WebSocket Proxy on ws://%s:%d/v1/responses",
        PROXY_HOST,
        PROXY_PORT,
    )
    logger.info("Forwarding to LiteLLM: %s", LITELLM_URL)

    async with websockets.serve(handle_codex_websocket, PROXY_HOST, PROXY_PORT):
        logger.info("Proxy is running. Press Ctrl+C to stop.")
        await asyncio.Future()  # Run forever


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        logger.info("Proxy stopped by user")
        sys.exit(0)
