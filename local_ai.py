#!/usr/bin/env python3
"""
local_ai — Terminal CLI for chatting with local GGUF models via llama.cpp (Metal),
with optional tool-calling and interactive confirmation prompts.
Zero external dependencies (Python 3.9+ standard library only).
"""

from __future__ import annotations

import argparse
import atexit
import datetime
import http.client
import json
import os
import readline
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.parse
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

DEFAULT_MODELS_DIR = Path.home() / "Downloads" / "source" / "llm_modles"
DEFAULT_MODEL_NAME = "Qwen3.5-4B-Q4_K_M.gguf"
HISTORY_FILE = Path.home() / ".local_ai_history"
DEFAULT_SYSTEM_PROMPT = "You are a helpful, concise, and accurate local AI assistant."
TOOLS_SYSTEM_ADDENDUM = (
    "\n\nYou have access to local tools on this macOS computer (run_command, read_file, "
    "write_file, list_dir). Every tool call requires the user's approval before execution. "
    "Use tools only when needed to inspect files, create files, or run commands/scripts "
    "(for example, Python scripts, SVG/image generation scripts, or CLI apps). "
    "Keep commands safe, concise, and focused on the user's request."
)

MAX_TOOL_ROUNDS = 10
MAX_TOOL_OUTPUT_CHARS = 8000

USE_COLOR = sys.stdout.isatty() and os.environ.get("NO_COLOR") is None


def c(code: str, text: str) -> str:
    if not USE_COLOR:
        return text
    return f"\033[{code}m{text}\033[0m"


DIM = "2"
BOLD = "1"
CYAN = "36"
GREEN = "32"
YELLOW = "33"
RED = "31"
MAGENTA = "35"


TOOLS_SCHEMA: List[Dict[str, Any]] = [
    {
        "type": "function",
        "function": {
            "name": "run_command",
            "description": (
                "Run a shell command in zsh on this macOS machine and return its exit code, "
                "stdout, and stderr."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "command": {
                        "type": "string",
                        "description": "The shell command to execute.",
                    },
                    "cwd": {
                        "type": "string",
                        "description": "Optional working directory path (defaults to current directory).",
                    },
                },
                "required": ["command"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "read_file",
            "description": "Read the text contents of a local file.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Path to the file to read (supports ~).",
                    },
                    "start_line": {
                        "type": "integer",
                        "description": "Optional 1-based start line (inclusive).",
                    },
                    "end_line": {
                        "type": "integer",
                        "description": "Optional 1-based end line (inclusive).",
                    },
                },
                "required": ["path"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "write_file",
            "description": "Create or overwrite a local text file with the given content.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Destination file path (supports ~; parent directories are created).",
                    },
                    "content": {
                        "type": "string",
                        "description": "Full text content to write to the file.",
                    },
                },
                "required": ["path", "content"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "list_dir",
            "description": "List files and directories at a given path.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Directory path to list (defaults to current directory).",
                    },
                },
                "required": [],
            },
        },
    },
]


def truncate_text(text: str, limit: int = MAX_TOOL_OUTPUT_CHARS) -> str:
    if len(text) <= limit:
        return text
    extra = len(text) - limit
    return text[:limit] + f"\n... [truncated {extra} chars]"


def format_tool_preview(name: str, args: Dict[str, Any]) -> str:
    lines: List[str] = [c(f"{BOLD};{YELLOW}", f"Tool request: {name}")]
    if name == "run_command":
        cmd = str(args.get("command", ""))
        cwd = args.get("cwd")
        if cwd:
            lines.append(c(DIM, f"  cwd: {cwd}"))
        lines.append(f"  $ {c(BOLD, cmd)}")
    elif name == "write_file":
        path = str(args.get("path", ""))
        content = str(args.get("content", ""))
        content_lines = content.splitlines()
        lines.append(f"  path: {c(BOLD, path)} ({len(content)} bytes, {len(content_lines)} lines)")
        preview_lines = content_lines[:12]
        for pl in preview_lines:
            lines.append(c(DIM, f"    | {pl[:120]}"))
        if len(content_lines) > 12:
            lines.append(c(DIM, f"    | ... ({len(content_lines) - 12} more lines)"))
    elif name == "read_file":
        path = str(args.get("path", ""))
        start_line = args.get("start_line")
        end_line = args.get("end_line")
        rng = f" (lines {start_line or 1}-{end_line or 'end'})" if (start_line or end_line) else ""
        lines.append(f"  path: {c(BOLD, path)}{rng}")
    elif name == "list_dir":
        path = str(args.get("path") or ".")
        lines.append(f"  path: {c(BOLD, path)}")
    else:
        lines.append(f"  args: {json.dumps(args, ensure_ascii=False)}")
    return "\n".join(lines)


def execute_tool(name: str, args: Dict[str, Any]) -> Tuple[str, str]:
    """
    Executes a local tool.
    Returns (result_for_model, short_display_summary).
    """
    try:
        if name == "run_command":
            command = str(args.get("command", "")).strip()
            if not command:
                return json.dumps({"error": "Empty command"}), "error: empty command"
            cwd_arg = args.get("cwd")
            cwd = str(Path(cwd_arg).expanduser()) if cwd_arg else None
            proc = subprocess.run(
                ["/bin/zsh", "-lc", command],
                cwd=cwd,
                capture_output=True,
                text=True,
                timeout=120,
            )
            stdout = truncate_text(proc.stdout)
            stderr = truncate_text(proc.stderr)
            payload = {
                "exit_code": proc.returncode,
                "stdout": stdout,
                "stderr": stderr,
            }
            preview_src = (proc.stdout or proc.stderr or "").strip().splitlines()
            preview = f" — {preview_src[0][:100]}" if preview_src else ""
            return json.dumps(payload, ensure_ascii=False), f"exit {proc.returncode}{preview}"

        if name == "read_file":
            path = Path(str(args.get("path", ""))).expanduser()
            if not path.is_file():
                return json.dumps({"error": f"File not found: {path}"}), f"not found: {path}"
            text = path.read_text(encoding="utf-8", errors="replace")
            all_lines = text.splitlines()
            start = max(1, int(args.get("start_line") or 1))
            end = int(args.get("end_line") or len(all_lines))
            selected = all_lines[start - 1 : end]
            numbered = "\n".join(f"{i}: {line}" for i, line in enumerate(selected, start=start))
            out = truncate_text(numbered)
            return json.dumps({"path": str(path), "total_lines": len(all_lines), "content": out}), (
                f"read {len(selected)} lines from {path}"
            )

        if name == "write_file":
            path = Path(str(args.get("path", ""))).expanduser()
            content = str(args.get("content", ""))
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")
            return json.dumps({"ok": True, "path": str(path), "bytes_written": len(content.encode("utf-8"))}), (
                f"wrote {len(content)} chars to {path}"
            )

        if name == "list_dir":
            path = Path(str(args.get("path") or ".")).expanduser()
            if not path.is_dir():
                return json.dumps({"error": f"Directory not found: {path}"}), f"not found: {path}"
            entries = []
            for entry in sorted(path.iterdir(), key=lambda p: (not p.is_dir(), p.name.lower())):
                kind = "dir" if entry.is_dir() else "file"
                size = entry.stat().st_size if entry.is_file() else 0
                entries.append({"name": entry.name, "type": kind, "size": size})
            if len(entries) > 200:
                entries = entries[:200]
            return json.dumps({"path": str(path), "entries": entries}), f"{len(entries)} entries in {path}"

        return json.dumps({"error": f"Unknown tool: {name}"}), f"unknown tool: {name}"

    except subprocess.TimeoutExpired:
        return json.dumps({"error": "Command timed out after 120 seconds"}), "timed out (120s)"
    except Exception as exc:
        return json.dumps({"error": str(exc)}), f"error: {exc}"


def prompt_tool_confirmation(
    name: str,
    args: Dict[str, Any],
    auto_approve_all: bool,
    approved_tools: Set[str],
) -> str:
    """
    Shows a tool call preview and asks for confirmation.
    Returns one of: 'allow', 'deny', 'quit'.
    """
    print()
    print(format_tool_preview(name, args))

    if auto_approve_all or name in approved_tools:
        print(c(DIM, "  [auto-approved]"))
        return "allow"

    prompt_text = c(YELLOW, f"  Allow {name}? [y/N/a(lways)/q(uit)] ")
    answer = ""
    try:
        if sys.stdin.isatty():
            answer = input(prompt_text).strip().lower()
        else:
            # When prompt was piped via stdin, read confirmation from /dev/tty if available
            try:
                with open("/dev/tty", "r+", encoding="utf-8") as tty:
                    tty.write(prompt_text)
                    tty.flush()
                    answer = tty.readline().strip().lower()
            except OSError:
                print(c(YELLOW, "  [denied: no interactive terminal for confirmation; pass --yes to auto-approve]"))
                return "deny"
    except (EOFError, KeyboardInterrupt):
        print()
        return "quit"

    if answer in ("y", "yes"):
        return "allow"
    if answer in ("a", "always"):
        approved_tools.add(name)
        print(c(DIM, f"  [will auto-approve '{name}' for the rest of this session]"))
        return "allow"
    if answer in ("q", "quit"):
        return "quit"
    return "deny"


def find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def list_gguf_models(models_dir: Path) -> List[Path]:
    if not models_dir.is_dir():
        return []
    return sorted(
        p for p in models_dir.iterdir()
        if p.is_file() and p.suffix.lower() == ".gguf" and not p.name.startswith("mmproj-")
    )


def resolve_model_path(model_arg: Optional[str], models_dir: Path) -> Path:
    if model_arg:
        direct = Path(model_arg).expanduser()
        if direct.is_file():
            return direct.resolve()
        in_dir = models_dir / model_arg
        if in_dir.is_file():
            return in_dir.resolve()
        matches = [m for m in list_gguf_models(models_dir) if model_arg.lower() in m.name.lower()]
        if len(matches) == 1:
            return matches[0].resolve()
        if len(matches) > 1:
            names = ", ".join(m.name for m in matches)
            raise SystemExit(f"Ambiguous model '{model_arg}'. Matches: {names}")
        raise SystemExit(f"Model not found: {model_arg}")

    default_path = models_dir / DEFAULT_MODEL_NAME
    if default_path.is_file():
        return default_path.resolve()

    models = list_gguf_models(models_dir)
    if models:
        return models[0].resolve()

    raise SystemExit(
        f"No .gguf models found in {models_dir}. Pass --model /path/to/model.gguf."
    )


class ManagedLlamaServer:
    """Starts and cleanly stops a local llama-server instance."""

    def __init__(
        self,
        model_path: Path,
        ctx_size: int = 8192,
        gpu_layers: int = 99,
        cache_type: str = "q8_0",
        reasoning_mode: str = "auto",
        verbose: bool = False,
    ) -> None:
        self.model_path = model_path
        self.ctx_size = ctx_size
        self.gpu_layers = gpu_layers
        self.cache_type = cache_type
        self.reasoning_mode = reasoning_mode
        self.verbose = verbose
        self.port = find_free_port()
        self.host = "127.0.0.1"
        self.proc: Optional[subprocess.Popen[bytes]] = None
        self._log_file = None

    @property
    def base_url(self) -> str:
        return f"http://{self.host}:{self.port}"

    def start(self, timeout: float = 90.0) -> None:
        server_bin = shutil.which("llama-server")
        if not server_bin:
            fallback = Path.home() / ".local" / "bin" / "llama-server"
            if fallback.is_file():
                server_bin = str(fallback)
            else:
                raise SystemExit("Could not find 'llama-server' on PATH or in ~/.local/bin.")

        cmd = [
            server_bin,
            "-m", str(self.model_path),
            "--host", self.host,
            "--port", str(self.port),
            "-ngl", str(self.gpu_layers),
            "--flash-attn", "on",
            "--cache-type-k", self.cache_type,
            "--cache-type-v", self.cache_type,
            "-c", str(self.ctx_size),
            "--reasoning", self.reasoning_mode,
            "--no-webui",
        ]

        stdout_target = None if self.verbose else subprocess.DEVNULL
        if self.verbose:
            stderr_target = None
        else:
            self._log_file = tempfile.TemporaryFile(mode="w+b")
            stderr_target = self._log_file

        self.proc = subprocess.Popen(
            cmd,
            stdout=stdout_target,
            stderr=stderr_target,
            start_new_session=True,
        )
        atexit.register(self.stop)

        spinner = "|/-\\"
        idx = 0
        deadline = time.monotonic() + timeout
        show_status = sys.stderr.isatty() and not self.verbose

        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                err = ""
                if self._log_file is not None:
                    self._log_file.seek(0)
                    err = self._log_file.read().decode("utf-8", errors="replace").strip()
                if show_status:
                    sys.stderr.write("\r\033[K")
                raise SystemExit(f"llama-server exited early (code {self.proc.returncode}):\n{err[-1200:]}")

            if self._is_healthy():
                if show_status:
                    sys.stderr.write("\r\033[K")
                    sys.stderr.flush()
                return

            if show_status:
                sys.stderr.write(
                    f"\r{c(DIM, f'Loading {self.model_path.name} on Metal {spinner[idx % len(spinner)]}')}"
                )
                sys.stderr.flush()
                idx += 1
            time.sleep(0.15)

        self.stop()
        raise SystemExit(f"Timed out waiting for llama-server to load {self.model_path.name}.")

    def _is_healthy(self) -> bool:
        try:
            conn = http.client.HTTPConnection(self.host, self.port, timeout=1.0)
            conn.request("GET", "/health")
            resp = conn.getresponse()
            resp.read()
            conn.close()
            return resp.status == 200
        except OSError:
            return False

    def stop(self) -> None:
        proc = self.proc
        if proc is None:
            return
        self.proc = None
        if proc.poll() is None:
            try:
                proc.terminate()
                proc.wait(timeout=3.0)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=2.0)
            except OSError:
                pass
        if self._log_file is not None:
            try:
                self._log_file.close()
            except OSError:
                pass
            self._log_file = None


class ChatClient:
    """Streams chat completions and tool calls from an OpenAI-compatible llama-server endpoint."""

    def __init__(
        self,
        base_url: str,
        temperature: float = 0.7,
        max_tokens: int = 2048,
        show_thinking: bool = True,
        enable_thinking: bool = True,
        enable_tools: bool = True,
    ) -> None:
        parsed = urllib.parse.urlparse(base_url)
        self.scheme = parsed.scheme or "http"
        self.host = parsed.hostname or "127.0.0.1"
        self.port = parsed.port or (443 if self.scheme == "https" else 80)
        self.base_path = parsed.path.rstrip("/")
        self.temperature = temperature
        self.max_tokens = max_tokens
        self.show_thinking = show_thinking
        self.enable_thinking = enable_thinking
        self.enable_tools = enable_tools

    def stream_once(
        self,
        messages: List[Dict[str, Any]],
        print_prefix: bool = True,
    ) -> Tuple[str, List[Dict[str, Any]], Optional[Dict[str, Any]], bool]:
        """
        Streams a single assistant turn to stdout.
        Returns (assistant_content, tool_calls_list, timings_dict, was_interrupted).
        """
        payload: Dict[str, Any] = {
            "messages": messages,
            "temperature": self.temperature,
            "max_tokens": self.max_tokens,
            "stream": True,
            "chat_template_kwargs": {"enable_thinking": self.enable_thinking},
        }
        if self.enable_tools:
            payload["tools"] = TOOLS_SCHEMA
            payload["tool_choice"] = "auto"

        body = json.dumps(payload).encode("utf-8")

        if self.scheme == "https":
            conn: http.client.HTTPConnection = http.client.HTTPSConnection(self.host, self.port, timeout=300)
        else:
            conn = http.client.HTTPConnection(self.host, self.port, timeout=300)

        content_parts: List[str] = []
        tool_calls_by_idx: Dict[int, Dict[str, Any]] = {}
        in_thinking = False
        saw_any_content = False
        timings: Optional[Dict[str, Any]] = None
        interrupted = False

        try:
            conn.request(
                "POST",
                f"{self.base_path}/v1/chat/completions",
                body=body,
                headers={"Content-Type": "application/json", "Accept": "text/event-stream"},
            )
            resp = conn.getresponse()
            if resp.status != 200:
                err_body = resp.read().decode("utf-8", errors="replace")
                raise RuntimeError(f"Server returned HTTP {resp.status}: {err_body}")

            while True:
                raw_line = resp.readline()
                if not raw_line:
                    break
                line = raw_line.decode("utf-8", errors="replace").strip()
                if not line or not line.startswith("data:"):
                    continue
                data_str = line[5:].strip()
                if data_str == "[DONE]":
                    break

                try:
                    event = json.loads(data_str)
                except json.JSONDecodeError:
                    continue

                if "timings" in event and isinstance(event["timings"], dict):
                    timings = event["timings"]

                choices = event.get("choices") or []
                if not choices:
                    continue
                delta = choices[0].get("delta") or {}

                reasoning = delta.get("reasoning_content")
                if reasoning:
                    if self.show_thinking:
                        if not in_thinking:
                            if print_prefix:
                                sys.stdout.write(c(DIM, "thinking... "))
                            in_thinking = True
                        sys.stdout.write(c(DIM, reasoning))
                        sys.stdout.flush()

                text = delta.get("content")
                if text:
                    if in_thinking:
                        sys.stdout.write("\n\n")
                        in_thinking = False
                    if not saw_any_content:
                        if print_prefix:
                            sys.stdout.write(c(f"{BOLD};{GREEN}", "AI> "))
                        text_to_print = text.lstrip("\n") if not content_parts else text
                        saw_any_content = True
                    else:
                        text_to_print = text
                    content_parts.append(text)
                    sys.stdout.write(text_to_print)
                    sys.stdout.flush()

                delta_tcs = delta.get("tool_calls")
                if isinstance(delta_tcs, list):
                    for tc in delta_tcs:
                        idx = int(tc.get("index", 0))
                        entry = tool_calls_by_idx.setdefault(
                            idx,
                            {
                                "id": f"call_{idx}",
                                "type": "function",
                                "function": {"name": "", "arguments": ""},
                            },
                        )
                        if tc.get("id"):
                            entry["id"] = tc["id"]
                        if tc.get("type"):
                            entry["type"] = tc["type"]
                        fn = tc.get("function") or {}
                        if fn.get("name"):
                            entry["function"]["name"] += fn["name"]
                        if fn.get("arguments"):
                            entry["function"]["arguments"] += fn["arguments"]

        except KeyboardInterrupt:
            interrupted = True
            sys.stdout.write(c(YELLOW, "\n[generation stopped]"))
            sys.stdout.flush()
        finally:
            conn.close()

        if saw_any_content or in_thinking or interrupted:
            sys.stdout.write("\n")
            sys.stdout.flush()

        tool_calls = [tool_calls_by_idx[i] for i in sorted(tool_calls_by_idx)]
        return "".join(content_parts).strip(), tool_calls, timings, interrupted


def run_turn_with_tools(
    client: ChatClient,
    messages: List[Dict[str, Any]],
    print_prefix: bool,
    auto_approve_all: bool,
    approved_tools: Set[str],
) -> Tuple[Optional[Dict[str, Any]], bool]:
    """
    Runs one user turn, handling any tool calls (with user confirmation) until the model
    gives a final text answer or the user stops the loop.
    Returns (last_timings, was_interrupted).
    """
    last_timings: Optional[Dict[str, Any]] = None

    for _round in range(MAX_TOOL_ROUNDS):
        reply, tool_calls, timings, interrupted = client.stream_once(
            messages, print_prefix=print_prefix
        )
        if timings:
            last_timings = timings

        if interrupted:
            if reply:
                messages.append({"role": "assistant", "content": reply})
            return last_timings, True

        if not tool_calls:
            if reply:
                messages.append({"role": "assistant", "content": reply})
            return last_timings, False

        assistant_msg: Dict[str, Any] = {
            "role": "assistant",
            "content": reply if reply else None,
            "tool_calls": tool_calls,
        }
        messages.append(assistant_msg)

        user_quit_loop = False
        for tc in tool_calls:
            tc_id = tc.get("id") or "call_0"
            fn = tc.get("function") or {}
            tool_name = str(fn.get("name", "")).strip()
            raw_args = fn.get("arguments", "{}")

            try:
                parsed_args = json.loads(raw_args) if raw_args else {}
                if not isinstance(parsed_args, dict):
                    parsed_args = {"value": parsed_args}
            except json.JSONDecodeError as exc:
                err = json.dumps({"error": f"Invalid JSON arguments for {tool_name}: {exc}"})
                print(c(RED, f"  [tool error: malformed arguments for {tool_name}]"))
                messages.append({"role": "tool", "tool_call_id": tc_id, "content": err})
                continue

            decision = prompt_tool_confirmation(
                tool_name, parsed_args, auto_approve_all, approved_tools
            )
            if decision == "quit":
                messages.append({
                    "role": "tool",
                    "tool_call_id": tc_id,
                    "content": json.dumps({"error": "User cancelled tool execution."}),
                })
                user_quit_loop = True
                break
            if decision == "deny":
                print(c(YELLOW, "  [denied]"))
                messages.append({
                    "role": "tool",
                    "tool_call_id": tc_id,
                    "content": json.dumps({"error": "User denied execution of this tool."}),
                })
                continue

            result_str, summary = execute_tool(tool_name, parsed_args)
            print(c(DIM, f"  -> {summary}"))
            messages.append({
                "role": "tool",
                "tool_call_id": tc_id,
                "content": result_str,
            })

        if user_quit_loop:
            print(c(YELLOW, "[tool loop stopped]\n"))
            return last_timings, True

    print(c(YELLOW, f"[reached max tool rounds ({MAX_TOOL_ROUNDS})]"))
    return last_timings, False


def build_system_message(base_prompt: str, tools_enabled: bool) -> Dict[str, Any]:
    content = base_prompt + TOOLS_SYSTEM_ADDENDUM if tools_enabled else base_prompt
    return {"role": "system", "content": content}


def format_stats(timings: Optional[Dict[str, Any]]) -> str:
    if not timings:
        return ""
    pred_n = timings.get("predicted_n")
    pred_tps = timings.get("predicted_per_second")
    prompt_n = timings.get("prompt_n")
    prompt_tps = timings.get("prompt_per_second")
    parts: List[str] = []
    if pred_n is not None and pred_tps is not None:
        parts.append(f"{pred_n} tok @ {pred_tps:.1f} tok/s")
    if prompt_n:
        if prompt_tps is not None:
            parts.append(f"prompt {prompt_n} tok @ {prompt_tps:.0f} tok/s")
        else:
            parts.append(f"prompt {prompt_n} tok")
    if not parts:
        return ""
    return c(DIM, f"  [{' | '.join(parts)}]")


def print_help() -> None:
    print(
        c(BOLD, "Commands:") + "\n"
        f"  {c(CYAN, '/help')}               Show this help\n"
        f"  {c(CYAN, '/clear')}              Clear conversation history\n"
        f"  {c(CYAN, '/system [text]')}      Show or set the system prompt\n"
        f"  {c(CYAN, '/tools [on|off]')}     Toggle local tool-calling (run_command, read/write/list)\n"
        f"  {c(CYAN, '/think [on|off|hide]')} Toggle reasoning/thinking mode\n"
        f"  {c(CYAN, '/temp <0.0-2.0>')}     Set sampling temperature\n"
        f"  {c(CYAN, '/models')}             List .gguf models in the models directory\n"
        f"  {c(CYAN, '/save [file.md]')}     Save conversation to Markdown\n"
        f"  {c(CYAN, '/exit')} / {c(CYAN, '/quit')}       Exit (or Ctrl+D)\n"
        f"  {c(DIM, 'Tip: Press Ctrl+C while generating to stop just the current reply.')}"
    )


def save_conversation(messages: List[Dict[str, Any]], filename: Optional[str]) -> Path:
    if filename:
        out_path = Path(filename).expanduser()
    else:
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        out_path = Path.cwd() / f"chat-{stamp}.md"

    lines: List[str] = []
    for msg in messages:
        role = str(msg.get("role", "unknown")).capitalize()
        content = msg.get("content") or ""
        tcs = msg.get("tool_calls")
        if tcs:
            tc_desc = "\n".join(
                f"- `{tc['function']['name']}({tc['function'].get('arguments', '')})`"
                for tc in tcs
            )
            content = (content + "\n\n" if content else "") + f"**Tool calls:**\n{tc_desc}"
        lines.append(f"## {role}\n\n{content}\n")
    out_path.write_text("\n".join(lines), encoding="utf-8")
    return out_path


def setup_readline() -> None:
    if not sys.stdin.isatty():
        return
    try:
        if HISTORY_FILE.is_file():
            readline.read_history_file(str(HISTORY_FILE))
        readline.set_history_length(500)
        atexit.register(lambda: readline.write_history_file(str(HISTORY_FILE)))
    except OSError:
        pass


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="local-ai",
        description="Chat with local GGUF models in the terminal using llama.cpp (Metal), with tool calling.",
    )
    parser.add_argument(
        "prompt",
        nargs="*",
        help="Optional single-shot prompt (if omitted, starts interactive chat).",
    )
    parser.add_argument(
        "-m", "--model",
        help=f"Path or name of .gguf model (default: {DEFAULT_MODEL_NAME} in {DEFAULT_MODELS_DIR}).",
    )
    parser.add_argument(
        "--models-dir",
        type=Path,
        default=DEFAULT_MODELS_DIR,
        help=f"Directory to search for .gguf models (default: {DEFAULT_MODELS_DIR}).",
    )
    parser.add_argument(
        "--url",
        help="Connect to an already-running llama-server URL instead of starting one (e.g. http://127.0.0.1:8080).",
    )
    parser.add_argument(
        "-s", "--system",
        default=DEFAULT_SYSTEM_PROMPT,
        help="System prompt.",
    )
    parser.add_argument(
        "-c", "--ctx-size",
        type=int,
        default=8192,
        help="Context window size (default: 8192).",
    )
    parser.add_argument(
        "-t", "--temp",
        type=float,
        default=0.7,
        help="Sampling temperature (default: 0.7).",
    )
    parser.add_argument(
        "--max-tokens",
        type=int,
        default=2048,
        help="Maximum tokens per response (default: 2048).",
    )
    parser.add_argument(
        "--no-tools",
        action="store_true",
        help="Disable local tool-calling (pure text chat only).",
    )
    parser.add_argument(
        "-y", "--yes",
        action="store_true",
        help="Auto-approve all tool calls without confirmation prompts (use with caution).",
    )
    parser.add_argument(
        "--no-think",
        action="store_true",
        help="Disable model thinking/reasoning mode for faster, direct answers.",
    )
    parser.add_argument(
        "--hide-thinking",
        action="store_true",
        help="Allow thinking internally but hide the thinking trace from output.",
    )
    parser.add_argument(
        "--stats",
        action="store_true",
        default=True,
        help="Show token speed stats after each reply (default: on).",
    )
    parser.add_argument(
        "--no-stats",
        dest="stats",
        action="store_false",
        help="Hide token speed stats.",
    )
    parser.add_argument(
        "--list-models",
        action="store_true",
        help="List available .gguf models and exit.",
    )
    parser.add_argument(
        "-v", "--verbose",
        action="store_true",
        help="Show raw llama-server startup logs.",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()

    if args.list_models:
        models = list_gguf_models(args.models_dir)
        if not models:
            print(f"No .gguf models found in {args.models_dir}")
            return 1
        for m in models:
            gb = m.stat().st_size / (1024 ** 3)
            print(f"{m.name}  ({gb:.2f} GiB)  {m}")
        return 0

    piped_input = ""
    if not sys.stdin.isatty():
        piped_input = sys.stdin.read().strip()

    cli_prompt = " ".join(args.prompt).strip()
    single_shot_prompt = ""
    if cli_prompt and piped_input:
        single_shot_prompt = f"{cli_prompt}\n\n{piped_input}"
    elif cli_prompt:
        single_shot_prompt = cli_prompt
    elif piped_input:
        single_shot_prompt = piped_input

    server: Optional[ManagedLlamaServer] = None
    model_label = args.url or ""

    def handle_sigterm(_signum: int, _frame: Any) -> None:
        if server is not None:
            server.stop()
        raise SystemExit(143)

    signal.signal(signal.SIGTERM, handle_sigterm)

    try:
        if args.url:
            base_url = args.url
        else:
            model_path = resolve_model_path(args.model, args.models_dir)
            model_label = model_path.name
            server = ManagedLlamaServer(
                model_path=model_path,
                ctx_size=args.ctx_size,
                reasoning_mode="off" if args.no_think else "auto",
                verbose=args.verbose,
            )
            server.start()
            base_url = server.base_url

        tools_enabled = not args.no_tools
        client = ChatClient(
            base_url=base_url,
            temperature=args.temp,
            max_tokens=args.max_tokens,
            show_thinking=not (args.no_think or args.hide_thinking),
            enable_thinking=not args.no_think,
            enable_tools=tools_enabled,
        )

        base_system_prompt = args.system
        messages: List[Dict[str, Any]] = [
            build_system_message(base_system_prompt, tools_enabled)
        ]
        approved_tools: Set[str] = set()

        # Single-shot mode
        if single_shot_prompt:
            messages.append({"role": "user", "content": single_shot_prompt})
            timings, interrupted = run_turn_with_tools(
                client,
                messages,
                print_prefix=False,
                auto_approve_all=args.yes,
                approved_tools=approved_tools,
            )
            if args.stats and sys.stderr.isatty() and timings:
                sys.stderr.write(format_stats(timings) + "\n")
            return 130 if interrupted else 0

        # Interactive chat mode
        setup_readline()
        think_state = "off" if args.no_think else ("hidden" if args.hide_thinking else "on")
        tools_state = "on" if client.enable_tools else "off"
        print(
            c(f"{BOLD};{MAGENTA}", "local-ai")
            + c(DIM, f"  model={model_label}  ctx={args.ctx_size}  thinking={think_state}  tools={tools_state}")
        )
        print(c(DIM, "Type a message to chat, /help for commands, or /exit to quit.\n"))

        while True:
            try:
                user_input = input(c(f"{BOLD};{CYAN}", "You> ")).strip()
            except EOFError:
                print()
                break
            except KeyboardInterrupt:
                print()
                continue

            if not user_input:
                continue

            if user_input.startswith("/"):
                parts = user_input.split(None, 1)
                cmd = parts[0].lower()
                rest = parts[1].strip() if len(parts) > 1 else ""

                if cmd in ("/exit", "/quit", "/q"):
                    break
                if cmd in ("/help", "/h"):
                    print_help()
                    continue
                if cmd == "/clear":
                    messages = [build_system_message(base_system_prompt, client.enable_tools)]
                    approved_tools.clear()
                    print(c(DIM, "Conversation cleared (session tool approvals reset).\n"))
                    continue
                if cmd == "/system":
                    if rest:
                        base_system_prompt = rest
                        messages[0] = build_system_message(base_system_prompt, client.enable_tools)
                        print(c(DIM, "System prompt updated.\n"))
                    else:
                        print(c(DIM, f"System prompt: {base_system_prompt}\n"))
                    continue
                if cmd == "/tools":
                    if rest.lower() in ("on", "true", "1"):
                        client.enable_tools = True
                    elif rest.lower() in ("off", "false", "0"):
                        client.enable_tools = False
                    else:
                        client.enable_tools = not client.enable_tools
                    messages[0] = build_system_message(base_system_prompt, client.enable_tools)
                    print(c(DIM, f"Tools: {'on' if client.enable_tools else 'off'}\n"))
                    continue
                if cmd == "/think":
                    if rest.lower() in ("on", "true", "1"):
                        client.enable_thinking = True
                        client.show_thinking = True
                    elif rest.lower() in ("off", "false", "0"):
                        client.enable_thinking = False
                        client.show_thinking = False
                    elif rest.lower() == "hide":
                        client.enable_thinking = True
                        client.show_thinking = False
                    else:
                        client.enable_thinking = not client.enable_thinking
                        client.show_thinking = client.enable_thinking
                    state = "on" if client.show_thinking else ("hidden" if client.enable_thinking else "off")
                    print(c(DIM, f"Thinking mode: {state}\n"))
                    continue
                if cmd == "/temp":
                    try:
                        val = float(rest)
                        if not (0.0 <= val <= 2.0):
                            raise ValueError()
                        client.temperature = val
                        print(c(DIM, f"Temperature set to {val}\n"))
                    except ValueError:
                        print(c(YELLOW, "Usage: /temp <0.0-2.0>\n"))
                    continue
                if cmd == "/models":
                    models = list_gguf_models(args.models_dir)
                    if not models:
                        print(c(YELLOW, f"No .gguf models found in {args.models_dir}\n"))
                    else:
                        for m in models:
                            gb = m.stat().st_size / (1024 ** 3)
                            marker = " (active)" if m.name == model_label else ""
                            print(f"  {m.name}  ({gb:.2f} GiB){c(GREEN, marker)}")
                        print()
                    continue
                if cmd == "/save":
                    saved = save_conversation(messages, rest or None)
                    print(c(DIM, f"Saved conversation to {saved}\n"))
                    continue

                print(c(YELLOW, f"Unknown command: {cmd}. Type /help for available commands.\n"))
                continue

            messages.append({"role": "user", "content": user_input})
            try:
                timings, _interrupted = run_turn_with_tools(
                    client,
                    messages,
                    print_prefix=True,
                    auto_approve_all=args.yes,
                    approved_tools=approved_tools,
                )
            except Exception as exc:
                messages.pop()
                print(c(RED, f"Error: {exc}\n"))
                continue

            if args.stats:
                stats_str = format_stats(timings)
                if stats_str:
                    print(stats_str)
            print()

        return 0
    finally:
        if server is not None:
            server.stop()


if __name__ == "__main__":
    raise SystemExit(main())
