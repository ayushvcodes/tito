"""Runs questions and repo summaries through the chosen ACP agent (see agents.py).

One agent process per provider, kept running and started again if it stops or its key changes;
a fresh session per question, so answers never carry another question's context. Every agent
runs inside the sandbox (sandbox.py). The result looks like Claude Code's direct run to the rest
of the helper: an object with text, activity, done, error, so answer() and the indexer don't
care which agent answered.
"""
import hashlib
import json
import os
import threading
import time

import acp_client
import adapters
import agents
import sandbox


class Outcome:
    def __init__(self):
        self.text = ""
        self.activity = None
        self.done = False
        self.error = None
        self.result = None      # Claude Code's result message: only on the direct path
        self.requests = []      # Claude Code's streamed requests: only on the direct path
        self.refused = []


class Runner:
    def __init__(self, home, bridge_dir, copies, status_path, log):
        self.home = home
        self.bridge_dir = bridge_dir
        self.copies = copies
        self.status_path = status_path
        self.log = log
        self.agents = {}
        self.lock = threading.Lock()
        self.status = {}

    # -- agents

    def agent(self, provider, workspace, locked=False):
        """The running agent for `provider`, started if needed. `locked`, for notes: a separate
        instance with its own empty home folder, the locked sandbox (sandbox.agent_notes_profile),
        an empty working folder, and no files served to it."""
        spec = agents.PROVIDERS[provider]
        slot = provider + (sandbox.NOTES if locked else "")
        key = agents.get_key(provider) if spec.get("key_env") else None
        if spec.get("key_env") and not key:
            raise RuntimeError("Add your {} in Tito's Settings › Answers to answer with {}.".format(
                spec["key_name"], spec["label"].split(" (")[0]))
        fingerprint = hashlib.sha256((key or "").encode()).hexdigest()
        with self.lock:
            running = self.agents.get(slot)
            if running and running.alive() and running.fingerprint == fingerprint and running.workspace == workspace:
                return running
            if running:
                running.close()
            command, problem = agents.command_for(provider, self.home)
            if problem:
                raise RuntimeError(problem)
            if spec.get("npm"):
                # Shown as "Installing…" on the connector's line while pnpm installs it.
                installing = not adapters.installed(self.home, provider)
                if installing:
                    self.set_status(provider, installing=True)
                try:
                    problem = adapters.ensure(self.home, provider, agents.node_bin_dir(self.home), self.log)
                finally:
                    if installing:
                        self.set_status(provider, installing=False)
                if problem:
                    raise RuntimeError(problem)
            os.makedirs(self.copies, exist_ok=True)
            # Its own home folder: its settings, caches and logs go there, not in yours. Emptied
            # before every start, so nothing an earlier run wrote there (config, plugins, cached
            # code) carries into this one (security review, 8 Dec).
            own_home = sandbox.agent_home(self.home, slot)
            sandbox.reset_agent_home(own_home)
            if locked:
                node = agents.node_bin_dir(self.home)
                profile = sandbox.agent_notes_profile(self.home, provider, programs=[command[0], node and os.path.join(node, "node")])
                # The process starts in its own home, emptied just above; each notes run then
                # opens its session in a new empty folder of its own (tito_bridge.stream_ask).
                cwd, roots = own_home, []
            else:
                profile, cwd, roots = sandbox.agent_profile(self.home, provider), self.copies, [self.copies]
            agent = acp_client.AcpAgent(sandbox.wrap(command, profile),
                                        env=agents.environment(provider, key, self.home, self.bridge_dir, own_home),
                                        cwd=cwd, read_roots=roots, log=self.log)
            agent.fingerprint = fingerprint
            agent.workspace = workspace
            self.log("starting {} ({})".format(spec["label"], " ".join(command[:4])))
            # Installed already (adapters.ensure), but a cold start still takes a while.
            agent.start(timeout=300)
            method = spec.get("auth_method")
            if method and any(m.get("id") == method for m in agent.auth_methods):
                agent.request("authenticate", {"methodId": method}, timeout=60)
            self.agents[slot] = agent
            return agent

    def close_all(self):
        with self.lock:
            for agent in self.agents.values():
                agent.close()
            self.agents = {}

    # -- a question or a repo summary

    def run(self, provider, model, prompt, cwd, workspace, on_update=None, timeout=240, locked=False):
        """Returns (Outcome, usage line fields for usage.record). `locked`: for notes (see agent)."""
        out = Outcome()
        started = time.time()
        turn, result, chosen = None, {}, None
        try:
            agent = self.agent(provider, workspace, locked=locked)
            session = agent.new_session(cwd, meta=agents.session_meta(provider))
            session_id = session.get("sessionId")
            self.remember_models(provider, session)
            spec = agents.PROVIDERS[provider]
            prefix = spec.get("model_prefix")
            if spec.get("require_model") and not (model or "").startswith(prefix or ""):
                agent.close_session(session_id)
                raise RuntimeError("Select a model for {} first. Do this in setup, or in Settings › Answers.".format(spec["label"].split(" (")[0]))
            chosen = agent.set_model(session_id, session, model) if model else None
            if prefix and chosen and not chosen.startswith(prefix):
                agent.close_session(session_id)
                raise RuntimeError("{} isn't an {} model; pick one in Settings › Answers.".format(chosen, spec["label"].split(" (")[0]))
            if spec.get("mode") and agent.set_mode(session_id, session, spec["mode"]) is None:
                agent.close_session(session_id)
                raise RuntimeError("{} didn't offer its read-only {} mode; Tito won't run it without.".format(spec["label"], spec["mode"]))

            def update(t):
                out.text, out.activity, out.refused = t.text, t.activity, list(t.refused)
                if on_update:
                    on_update(out)

            try:
                turn, result = agent.prompt(session_id, prompt, on_update=update, timeout=timeout)
            finally:
                agent.close_session(session_id)
            out.text = turn.text
            out.refused = list(turn.refused)
            stop = result.get("stopReason")
            if stop not in ("end_turn", "max_tokens", "max_turn_requests") or not out.text.strip():
                out.error = "{} stopped without an answer ({}).".format(agents.PROVIDERS[provider]["label"], stop or "no reason")
            self.set_status(provider, ready=True, problem=None)
        except TimeoutError:
            out.error = "No answer within {} minutes.".format(timeout // 60)
        except (acp_client.AcpError, RuntimeError, OSError) as error:
            out.error = plain_error(provider, str(error))
            self.set_status(provider, ready=False, problem=out.error)
        out.done = True
        return out, usage_result(turn, result, chosen or model or provider, started, ok=out.error is None)

    # -- what Settings shows

    def remember_models(self, provider, session):
        prefix = agents.PROVIDERS[provider].get("model_prefix") or ""
        models = [m for m in acp_client.models_offered(session) if (m[0] or "").startswith(prefix)]
        if models:
            self.set_status(provider, models=[{"id": m[0], "name": m[1]} for m in models if m[0]])

    def set_status(self, provider, **fields):
        entry = self.status.setdefault(provider, {})
        entry.update(fields)
        self.write_status()

    def requirements(self, provider, entry):
        """For an agent Tito installs with pnpm: each thing it needs, checked separately, so
        setup shows Node.js, pnpm and the connector as their own lines (21 Dec). None for
        Claude Code on your plan and for programs you install yourself."""
        spec = agents.PROVIDERS[provider]
        if spec["kind"] == "direct" or not spec.get("npm"):
            return None
        installed = adapters.installed(self.home, provider)
        return {
            "node": agents.node_bin_dir(self.home) is not None,
            # Once the connector is installed, pnpm is needed again only when Tito updates it.
            "pnpm": installed or adapters.pnpm_path(self.home) is not None,
            "connector": "installed" if installed else "installing" if entry.get("installing") else "missing",
        }

    def write_status(self):
        """Bridge/agents.json: every provider's label, note, whether its key is set (never the
        key), whether it's ready, its last problem and the models it offered."""
        out = {}
        for provider, spec in agents.PROVIDERS.items():
            entry = dict(self.status.get(provider, {}))
            command, problem = agents.command_for(provider, self.home)
            entry.update({
                "label": spec["label"], "kind": spec["kind"], "note": spec.get("note"),
                "keyName": spec.get("key_name"), "keyURL": spec.get("key_url"),
                "keySet": bool(agents.get_key(provider)) if spec.get("key_env") else None,
                "readOnly": spec.get("readonly"),
                "installProblem": problem,
                "installNeeds": agents.install_needs(provider, self.home) if problem else None,
                "requirements": self.requirements(provider, entry),
                # Setup asks for a model only for an agent with no default (OpenRouter, 21 Dec).
                "requireModel": bool(spec.get("require_model")), "modelPrefix": spec.get("model_prefix"),
            })
            out[provider] = entry
        tmp = self.status_path + ".tmp"
        with open(tmp, "w") as f:
            json.dump(out, f)
        os.replace(tmp, self.status_path)


def plain_error(provider, message):
    """A refused key or missing sign-in, said plainly; anything else as the agent put it."""
    spec = agents.PROVIDERS[provider]
    lowered = message.lower()
    if any(hint in lowered for hint in ("authentication required", "invalid api key", "api key not valid",
                                         "invalid x-api-key", "unauthorized", "401", "incorrect api key",
                                         "user not found", "missing authentication header")):
        return "Your {} was refused. Check it in Tito's Settings › Answers.".format(spec.get("key_name") or "sign-in")
    return message[:400]


def usage_result(turn, result, model, started, ok):
    """What an ACP turn used, shaped like Claude Code's result message for usage.record. Tokens
    come from the adapter's own usage field (Claude's and Codex's adapters send one; it isn't
    standard ACP yet), cost from the standard usage_update. Nil fields stay unknown."""
    if turn is None:
        return None
    u = (result or {}).get("usage") or {}

    def n(*names):
        for name in names:
            if isinstance(u.get(name), (int, float)):
                return int(u[name])
        return 0

    cost = None
    if turn.cost and str(turn.cost.get("currency", "USD")).upper() == "USD":
        cost = turn.cost.get("amount")
    return {
        "type": "result", "subtype": "success" if ok else "error", "is_error": not ok,
        "total_cost_usd": cost,
        "usage": {"input_tokens": n("inputTokens", "input_tokens"), "output_tokens": n("outputTokens", "output_tokens"),
                  "cache_read_input_tokens": n("cachedReadTokens", "cachedInputTokens", "cache_read_input_tokens"),
                  "cache_creation_input_tokens": n("cachedWriteTokens", "cacheWriteInputTokens", "cache_creation_input_tokens")},
        "modelUsage": {model: {}},
        "duration_ms": int((time.time() - started) * 1000),
        "num_turns": turn.tools + 1,
    }
