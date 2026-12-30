#!/usr/bin/env python3
"""Coordinate ComfyUI batch queues with CI local-LLM jobs on shared iGPU memory."""

import contextlib
import json
import os
import signal
import sys
import time
import urllib.error
import urllib.request
from typing import Iterator

DEFAULT_COMFYUI_URL = "http://ai.home.arpa:8188"
DEFAULT_LLAMA_SWAP_URL = "http://ai.home.arpa:8080"
DEFAULT_DRAIN_TIMEOUT_SECONDS = 300
POLL_INTERVAL_SECONDS = 5


def _http_json(url: str, method: str = "GET", payload: dict | None = None, timeout: int = 10) -> object:
    headers: dict[str, str] = {}
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(request, timeout=timeout) as response:
        raw = response.read().decode("utf-8", errors="replace").strip()
        return json.loads(raw) if raw else {}


def _stash_pending_items(comfy_url: str, stashed: list[dict]) -> int:
    queue_data = _http_json(f"{comfy_url}/queue", method="GET")
    if not isinstance(queue_data, dict):
        return 0

    pending = queue_data.get("queue_pending") or []
    running = queue_data.get("queue_running") or []
    if pending:
        ordered = sorted(pending, key=lambda item: item[0] if isinstance(item, list) and item else 0)
        delete_ids: list[str] = []
        for item in ordered:
            if not isinstance(item, list) or len(item) < 4:
                continue
            prompt_id = str(item[1])
            prompt_graph = item[2]
            extra_data = item[3] if isinstance(item[3], dict) else {}
            delete_ids.append(prompt_id)
            stashed.append(
                {
                    "prompt": prompt_graph,
                    "extra_data": extra_data,
                    "client_id": str(extra_data.get("client_id") or ""),
                }
            )
        if delete_ids:
            _http_json(f"{comfy_url}/queue", method="POST", payload={"delete": delete_ids})
            print(f"==> [INFO] Stashed {len(delete_ids)} pending ComfyUI job(s) to yield GPU memory for CI AI.")

    return len(running)


def _best_effort_unload_llm(llama_swap_url: str) -> None:
    if not llama_swap_url:
        return
    try:
        request = urllib.request.Request(f"{llama_swap_url.rstrip('/')}/unload", method="GET")
        with urllib.request.urlopen(request, timeout=15):
            pass
    except (urllib.error.URLError, TimeoutError):
        pass


def _restore_stashed_items(comfy_url: str, stashed: list[dict]) -> None:
    if not stashed:
        return
    restored = 0
    for item in stashed:
        payload: dict[str, object] = {"prompt": item["prompt"]}
        if item.get("extra_data"):
            payload["extra_data"] = item["extra_data"]
        if item.get("client_id"):
            payload["client_id"] = item["client_id"]
        try:
            _http_json(f"{comfy_url}/prompt", method="POST", payload=payload, timeout=15)
            restored += 1
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as error:
            print(f"==> [WARN] Failed to re-queue stashed ComfyUI job: {error}", file=sys.stderr)
    print(f"==> [OK] Re-queued {restored}/{len(stashed)} ComfyUI batch job(s).")


@contextlib.contextmanager
def preempt_comfyui() -> Iterator[None]:
    comfy_url = os.environ.get("COMFYUI_API_URL", DEFAULT_COMFYUI_URL).strip().rstrip("/")
    if not comfy_url:
        yield
        return

    llama_swap_url = os.environ.get("LLAMA_SWAP_URL", DEFAULT_LLAMA_SWAP_URL).strip().rstrip("/")
    drain_timeout = int(os.environ.get("COMFYUI_DRAIN_TIMEOUT_SECONDS", str(DEFAULT_DRAIN_TIMEOUT_SECONDS)))
    stashed: list[dict] = []

    previous_sigterm = signal.getsignal(signal.SIGTERM)

    def _handle_sigterm(_signum: int, _frame: object) -> None:
        raise SystemExit(143)

    try:
        signal.signal(signal.SIGTERM, _handle_sigterm)
        try:
            running_count = _stash_pending_items(comfy_url, stashed)
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError):
            yield
            return

        if running_count > 0:
            print(
                f"==> [INFO] Waiting up to {drain_timeout}s for {running_count} active ComfyUI render(s) to finish..."
            )
            deadline = time.monotonic() + drain_timeout
            while running_count > 0 and time.monotonic() < deadline:
                time.sleep(POLL_INTERVAL_SECONDS)
                try:
                    running_count = _stash_pending_items(comfy_url, stashed)
                except (urllib.error.URLError, TimeoutError, json.JSONDecodeError):
                    break
            if running_count > 0:
                print(
                    f"==> [WARN] ComfyUI still had {running_count} active render(s) after {drain_timeout}s; proceeding anyway.",
                    file=sys.stderr,
                )

        try:
            _http_json(
                f"{comfy_url}/free",
                method="POST",
                payload={"unload_models": True, "free_memory": True},
                timeout=15,
            )
            print("==> [INFO] Requested ComfyUI model/VRAM unload before loading local LLM.")
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as error:
            print(f"==> [WARN] ComfyUI /free request failed: {error}", file=sys.stderr)

        yield
    finally:
        signal.signal(signal.SIGTERM, previous_sigterm)
        if stashed:
            _best_effort_unload_llm(llama_swap_url)
            _restore_stashed_items(comfy_url, stashed)
