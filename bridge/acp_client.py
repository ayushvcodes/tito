"""A small Agent Client Protocol (ACP) client: Tito talks to any ACP agent with it.

ACP is JSON-RPC 2.0 over the agent's stdin and stdout, one message per line
(agentclientprotocol.com/protocol/transports). Tito is the client: it starts the agent, opens
a session per question, sends the prompt, and reads the answer as it streams in
(session/update). It offers the agent file reading only, inside Tito's repo copies, and turns
down every permission request (to edit, run or fetch something). Standard library only, so the
helper needs nothing beyond macOS's Python. Pinned to protocol version 1 (v2 is in preview).
"""
import itertools
import json
import os
import subprocess
import threading
import time

PROTOCOL_VERSION = 1


class AcpError(Exception):
    pass


class Turn:
    """One prompt's answer as it streams in. Text before a tool call is narration ("Let me
    look"), so the answer is the last message, as with Claude Code's own output."""

    def __init__(self, on_update=None):
        self.text = ""
        self.activity = None
        self.tools = 0
        self.cost = None          # {"amount": ..., "currency": ...} from usage_update, if sent
        self.context = None       # {"used": ..., "size": ...} from usage_update, if sent
        self.refused = []         # permission requests Tito turned down
        self.on_update = on_update

    def feed(self, update):
        kind = update.get("sessionUpdate")
        if kind == "agent_message_chunk":
            content = update.get("content") or {}
            if content.get("type") == "text":
                self.text += content.get("text", "")
                self.activity = None
        elif kind in ("tool_call", "tool_call_update"):
            if kind == "tool_call":
                self.tools += 1
                self.text = ""
            self.activity = activity_words(update)
        elif kind == "usage_update":
            if update.get("cost"):
                self.cost = update["cost"]
            if "used" in update:
                self.context = {"used": update.get("used"), "size": update.get("size")}
        else:
            return
        if self.on_update:
            self.on_update(self)


def activity_words(update):
    kind = update.get("kind") or ""
    return {"read": "Reading a file", "search": "Searching the code", "execute": "Looking at git history",
            "fetch": "Looking something up", "think": "Thinking"}.get(kind, "Reading the code")


class AcpAgent:
    """One running agent process. Thread-safe: several sessions can prompt at once."""

    def __init__(self, command, env=None, cwd=None, read_roots=(), log=print):
        self.command = command
        self.env = env
        self.cwd = cwd
        self.read_roots = [os.path.realpath(r) for r in read_roots if r]
        self.log = log
        self.process = None
        self.capabilities = {}
        self.auth_methods = []
        self._ids = itertools.count(1)
        self._pending = {}
        self._turns = {}
        self._lock = threading.Lock()
        self._write_lock = threading.Lock()
        self._stderr = []

    # -- lifecycle

    def start(self, timeout=60):
        self.process = subprocess.Popen(self.command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.PIPE, env=self.env, cwd=self.cwd, text=True, bufsize=1)
        threading.Thread(target=self._read_stdout, daemon=True).start()
        threading.Thread(target=self._read_stderr, daemon=True).start()
        result = self.request("initialize", {
            "protocolVersion": PROTOCOL_VERSION,
            "clientCapabilities": {"fs": {"readTextFile": True, "writeTextFile": False}, "terminal": False},
            "clientInfo": {"name": "Tito", "version": "0.1"},
        }, timeout=timeout)
        self.capabilities = result.get("agentCapabilities") or {}
        self.auth_methods = result.get("authMethods") or []
        return result

    def alive(self):
        return self.process is not None and self.process.poll() is None

    def close(self):
        if self.process and self.process.poll() is None:
            try:
                self.process.stdin.close()
            except OSError:
                pass
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.process.kill()
        self._fail_pending("the agent was stopped")

    def stderr_tail(self):
        return "".join(self._stderr)[-600:].strip()

    # -- sessions

    def new_session(self, cwd, meta=None, timeout=120):
        params = {"cwd": cwd, "mcpServers": []}
        if meta:
            params["_meta"] = meta
        return self.request("session/new", params, timeout=timeout)

    def set_model(self, session_id, session, wanted):
        """Picks `wanted` (an id, or a name that contains it) from what the session offers: the
        standard config option with category "model", or the older "models" list. Returns the
        id chosen, or None when the agent offers no choice."""
        if not wanted:
            return None
        for option in session.get("configOptions") or []:
            if option.get("category") == "model":
                value = pick(option_values(option), wanted)
                if value:
                    self.request("session/set_config_option",
                                 {"sessionId": session_id, "configId": option.get("id"), "value": value})
                return value
        models = (session.get("models") or {}).get("availableModels") or []
        value = pick([(m.get("modelId"), m.get("name") or "") for m in models], wanted)
        if value:
            self.request("session/set_model", {"sessionId": session_id, "modelId": value})
        return value

    def set_mode(self, session_id, session, wanted):
        """Selects mode `wanted` (e.g. "plan") if the session offers it. Returns it, or None."""
        for option in session.get("configOptions") or []:
            if option.get("category") == "mode" or option.get("id") == "mode":
                if any(value == wanted for value, _ in option_values(option)):
                    self.request("session/set_config_option",
                                 {"sessionId": session_id, "configId": option.get("id"), "value": wanted})
                    return wanted
        modes = (session.get("modes") or {}).get("availableModes") or []
        if any(m.get("id") == wanted for m in modes):
            self.request("session/set_mode", {"sessionId": session_id, "modeId": wanted})
            return wanted
        return None

    def prompt(self, session_id, text, on_update=None, timeout=240):
        turn = Turn(on_update)
        with self._lock:
            self._turns[session_id] = turn
        try:
            result = self.request("session/prompt", {"sessionId": session_id,
                                                     "prompt": [{"type": "text", "text": text}]}, timeout=timeout)
        except TimeoutError:
            self.notify("session/cancel", {"sessionId": session_id})
            raise
        finally:
            with self._lock:
                self._turns.pop(session_id, None)
        return turn, result

    def close_session(self, session_id):
        if (self.capabilities.get("sessionCapabilities") or {}).get("close"):
            try:
                self.request("session/close", {"sessionId": session_id}, timeout=10)
            except (AcpError, TimeoutError):
                pass

    # -- JSON-RPC

    def request(self, method, params, timeout=120):
        request_id = next(self._ids)
        waiter = {"event": threading.Event()}
        with self._lock:
            self._pending[request_id] = waiter
        self._send({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params})
        if not waiter["event"].wait(timeout):
            with self._lock:
                self._pending.pop(request_id, None)
            raise TimeoutError("{} got no reply within {} s".format(method, timeout))
        if "error" in waiter:
            error = waiter["error"]
            raise AcpError("{}: {}".format(method, error.get("message") if isinstance(error, dict) else error))
        return waiter.get("result") or {}

    def notify(self, method, params):
        self._send({"jsonrpc": "2.0", "method": method, "params": params})

    def _send(self, message):
        if not self.alive():
            raise AcpError("the agent isn't running" + (": " + self.stderr_tail() if self.stderr_tail() else ""))
        line = json.dumps(message, separators=(",", ":"))
        with self._write_lock:
            self.process.stdin.write(line + "\n")
            self.process.stdin.flush()

    def _reply(self, request_id, result=None, error=None):
        message = {"jsonrpc": "2.0", "id": request_id}
        if error:
            message["error"] = error
        else:
            message["result"] = result if result is not None else {}
        try:
            self._send(message)
        except (AcpError, OSError):
            pass

    def _read_stdout(self):
        for line in self.process.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                message = json.loads(line)
            except ValueError:
                continue
            if "method" in message:
                self._handle(message)
            elif "id" in message:
                with self._lock:
                    waiter = self._pending.pop(message["id"], None)
                if waiter:
                    if "error" in message:
                        waiter["error"] = message["error"]
                    else:
                        waiter["result"] = message.get("result")
                    waiter["event"].set()
        self._fail_pending("the agent stopped" + (": " + self.stderr_tail() if self.stderr_tail() else ""))

    def _read_stderr(self):
        for line in self.process.stderr:
            self._stderr.append(line)
            if len(self._stderr) > 200:
                del self._stderr[:100]

    def _fail_pending(self, reason):
        with self._lock:
            pending, self._pending = self._pending, {}
        for waiter in pending.values():
            waiter["error"] = {"message": reason}
            waiter["event"].set()

    def _handle(self, message):
        method, params, request_id = message.get("method"), message.get("params") or {}, message.get("id")
        if method == "session/update":
            with self._lock:
                turn = self._turns.get(params.get("sessionId"))
            if turn:
                turn.feed(params.get("update") or {})
            return
        if request_id is None:
            return
        if method == "session/request_permission":
            self._reply(request_id, refuse(params, self._turns.get(params.get("sessionId")), self.log))
        elif method == "fs/read_text_file":
            try:
                self._reply(request_id, {"content": read_text(params, self.read_roots)})
            except (OSError, PermissionError, UnicodeDecodeError, ValueError, TypeError) as error:
                # ValueError/TypeError: a line or limit that isn't a number. Uncaught, it ended
                # the thread reading the agent, and every later request hung.
                self._reply(request_id, error={"code": -32002, "message": str(error)})
        else:
            self._reply(request_id, error={"code": -32601, "message": "Tito doesn't offer " + str(method)})


def refuse(params, turn, log):
    """Turns down a permission request: Tito's agents only read. Picks the agent's own "reject"
    option; with none, cancels (agents must not treat an unknown answer as approval)."""
    tool = params.get("toolCall") or {}
    title = tool.get("title") or tool.get("kind") or "a tool"
    log("refused permission for {}".format(title))
    if turn is not None:
        turn.refused.append(title)
    options = params.get("options") or []
    for kind in ("reject_once", "reject_always"):
        for option in options:
            if option.get("kind") == kind:
                return {"outcome": {"outcome": "selected", "optionId": option.get("optionId")}}
    return {"outcome": {"outcome": "cancelled"}}


def read_text(params, roots):
    """fs/read_text_file, only inside `roots` (Tito's repo copies)."""
    path = os.path.realpath(params.get("path") or "")
    if not any(path == root or path.startswith(root + os.sep) for root in roots):
        raise PermissionError("Tito only shares files inside its repo copies")
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines(keepends=True)
    start = max(0, int(params.get("line") or 1) - 1)
    limit = params.get("limit")
    return "".join(lines[start:start + int(limit)] if limit else lines[start:])


def option_values(option):
    """(value, name) pairs of a select config option, flattening groups."""
    out = []
    for item in option.get("options") or []:
        if "options" in item:
            out += [(o.get("value"), o.get("name") or "") for o in item["options"]]
        else:
            out.append((item.get("value"), item.get("name") or ""))
    return out


def pick(choices, wanted):
    """The choice whose id is `wanted`, else the first whose id or name contains it (any case)."""
    wanted_l = wanted.lower()
    for value, _ in choices:
        if value == wanted:
            return value
    for value, name in choices:
        if wanted_l in (value or "").lower() or wanted_l in name.lower():
            return value
    return None


def models_offered(session):
    """[(id, name)] the agent offers for this session, for Settings."""
    for option in session.get("configOptions") or []:
        if option.get("category") == "model":
            return option_values(option)
    models = (session.get("models") or {}).get("availableModels") or []
    return [(m.get("modelId"), m.get("name") or m.get("modelId")) for m in models]
