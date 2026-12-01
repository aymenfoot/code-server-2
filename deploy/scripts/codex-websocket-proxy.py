#!/usr/bin/env python3
"""
Codex WebSocket Proxy for LiteLLM

Codex CLI v0.172.0 uses the OpenAI Responses API which requires WebSocket
connections on /v1/responses. LiteLLM proxy does not support WebSocket
upgrades on this endpoint, returning 403 Forbidden.

This proxy bridges Codex's WebSocket connection to LiteLLM's HTTP endpoint:
  Codex (WebSocket) -> this proxy -> LiteLLM (HTTP POST /v1/responses)

The proxy converts LiteLLM's HTTP JSON response into OpenAI Responses API
WebSocket events (response.created, response.output_text.delta,
response.completed) that Codex CLI expects.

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
import time
import uuid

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


def _response_created_event(response_id: str, item_id: str) -> dict:
    return {
        "type": "response.created",
        "response_id": response_id,
        "response": {
            "id": response_id,
            "object": "response",
            "created_at": int(time.time()),
            "model": "gpt-4o",
            "status": "in_progress",
            "output": [
                {
                    "type": "message",
                    "id": item_id,
                    "status": "in_progress",
                    "role": "assistant",
                    "content": [],
                }
            ],
            "usage": {},
        },
    }


def _output_text_delta_event(
    response_id: str, item_id: str, delta: str
) -> dict:
    return {
        "type": "response.output_text.delta",
        "response_id": response_id,
        "item_id": item_id,
        "output_index": 0,
        "content_index": 0,
        "delta": delta,
    }


def _response_completed_event(
    response_id: str, item_id: str, text: str, input_tokens: int, output_tokens: int
) -> dict:
    return {
        "type": "response.completed",
        "response": {
            "id": response_id,
            "object": "response",
            "created_at": int(time.time()),
            "model": "gpt-4o",
            "status": "completed",
            "output": [
                {
                    "type": "message",
                    "id": item_id,
                    "status": "completed",
                    "role": "assistant",
                    "content": [
                        {
                            "type": "output_text",
                            "text": text,
                        }
                    ],
                }
            ],
            "usage": {
                "input_tokens": input_tokens,
                "output_tokens": output_tokens,
                "total_tokens": input_tokens + output_tokens,
            },
        },
    }


async def _send_response_events(
    websocket, response_text: str, response_id: str, item_id: str
):
    """Send OpenAI Responses API WebSocket events to Codex CLI."""
    # response.created
    await websocket.send(json.dumps(_response_created_event(response_id, item_id)))

    # response.output_text.delta - send the complete text in one event
    await websocket.send(
        json.dumps(
            _output_text_delta_event(response_id, item_id, response_text)
        )
    )

    # response.completed with usage
    input_tokens = max(1, len(response_text.split()) // 2)
    output_tokens = max(1, len(response_text.split()))
    await websocket.send(
        json.dumps(
            _response_completed_event(
                response_id, item_id, response_text, input_tokens, output_tokens
            )
        )
    )


async def handle_codex_websocket(websocket):
    """Handle a WebSocket connection from Codex CLI."""
    client_addr = websocket.remote_address
    path = getattr(websocket.request, "path", "/v1/responses")
    logger.info("Codex WebSocket connected from %s path=%s", client_addr, path)

    if not path or path == "/":
        path = "/v1/responses"

    try:
        async for message in websocket:
            logger.debug("Received from Codex: %s", message[:200])

            try:
                payload = json.loads(message)
            except json.JSONDecodeError:
                logger.warning("Invalid JSON from Codex: %s", message[:100])
                await websocket.send(
                    json.dumps({"type": "error", "error": "Invalid JSON"})
                )
                continue

            # Extract user input from Codex payload
            user_input = ""
            if isinstance(payload, dict):
                if "input" in payload:
                    user_input = payload["input"]
                elif "messages" in payload:
                    for msg in payload["messages"]:
                        if msg.get("role") == "user":
                            user_input = msg.get("content", "")
                            break

            if not user_input:
                logger.warning("No user input found in Codex payload")
                await websocket.send(
                    json.dumps(
                        {"type": "error", "error": "No user input found"}
                    )
                )
                continue

            # Forward to LiteLLM via HTTP POST
            headers = {"Content-Type": "application/json"}
            if LITELLM_MASTER_KEY:
                headers["Authorization"] = f"Bearer {LITELLM_MASTER_KEY}"

            litellm_payload = {
                "model": "gpt-4o",
                "input": user_input,
                "max_output_tokens": 1000,
            }

            try:
                async with httpx.AsyncClient(timeout=120.0) as client:
                    resp = await client.post(
                        LITELLM_URL,
                        json=litellm_payload,
                        headers=headers,
                    )

                if resp.status_code != 200:
                    logger.error(
                        "LiteLLM returned %d: %s", resp.status_code, resp.text[:200]
                    )
                    await websocket.send(
                        json.dumps(
                            {
                                "type": "error",
                                "error": f"LiteLLM returned {resp.status_code}",
                                "detail": resp.text[:200],
                            }
                        )
                    )
                    continue

                try:
                    result = resp.json()
                except json.JSONDecodeError:
                    logger.error("LiteLLM returned non-JSON: %s", resp.text[:200])
                    await websocket.send(
                        json.dumps(
                            {
                                "type": "error",
                                "error": "LiteLLM returned non-JSON response",
                            }
                        )
                    )
                    continue

                # Extract text from LiteLLM Responses API response
                response_text = ""
                if isinstance(result, dict):
                    outputs = result.get("output", [])
                    if outputs and isinstance(outputs, list):
                        for out in outputs:
                            if out.get("type") == "output_text":
                                response_text += out.get("text", "")
                            elif "content" in out:
                                for c in out["content"]:
                                    if c.get("type") == "output_text":
                                        response_text += c.get("text", "")
                    if not response_text and "text" in result:
                        response_text = result["text"]
                    if not response_text and "choices" in result:
                        for choice in result["choices"]:
                            msg = choice.get("message", {})
                            response_text += msg.get("content", "")

                if not response_text:
                    logger.warning(
                        "No text extracted from LiteLLM response: %s",
                        str(result)[:200],
                    )
                    response_text = "(empty response)"

                response_id = result.get("id", f"resp_{uuid.uuid4().hex[:16]}")
                item_id = f"msg_{uuid.uuid4().hex[:16]}"

                # Send OpenAI Responses API WebSocket events to Codex
                await _send_response_events(
                    websocket, response_text, response_id, item_id
                )
                logger.info(
                    "Sent %d chars to Codex via Responses API events",
                    len(response_text),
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
