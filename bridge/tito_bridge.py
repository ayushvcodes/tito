"""Tito's helper: the only part of Tito that reaches the network, and only through
your own tools (claude, git, gh) and accounts.

The Tito app is sandboxed with no network access. It writes each question as a JSON
file into its own folder; this helper runs it through Claude Code (read-only tools, no
web, no MCP servers) and writes the answer back next to it. It also keeps the repo index
up to date. The app starts it as a background item; `./scripts/bridge.sh` also runs it
by hand from a terminal.
"""
import datetime
import decimal
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time

import config
import pipeline
import workspace as workspace_module
import prompts
import removal
import stream
import usage
import agents
import sandbox
import schedule
from agent_runner import Runner
import indexer as indexer_module
from indexer import Indexer

HOME = os.path.expanduser("~")
APP = config.shared_root(HOME)
BRIDGE = os.path.join(APP, "Bridge")
REQUESTS = os.path.join(BRIDGE, "requests")
ANSWERS = os.path.join(BRIDGE, "answers")
DONE = os.path.join(BRIDGE, "done")
ASK_ID = re.compile(r"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$")
COMMANDS = os.path.join(BRIDGE, "commands")
STATUS = os.path.join(BRIDGE, "status.json")
APP_BEAT = os.path.join(BRIDGE, "app.json")
CONFIG = os.path.join(BRIDGE, "config.json")
LOG = os.path.join(BRIDGE, "helper.log")
USAGE = os.path.join(BRIDGE, "usage.json")
INDEX = os.path.join(APP, "Index")
PIPELINE = os.path.join(APP, "Pipeline", "pipeline.json")
# When the index and pull requests last refreshed (schedule.py), across helper restarts.
STAMPS_FILE = os.path.join(BRIDGE, "refresh.json")
COPIES = os.environ.get("TITO_COPIES", os.path.join(HOME, ".tito/repos"))
# Repos folders you approved, kept where the sandboxed app can't write (workspace.py).
# watch() sets on_approved: reading the newly approved folder starts at once.
approvals = workspace_module.Approvals(os.path.join(os.path.dirname(APP), "helper-state.json"), HOME, lambda m: log(m))
AGENTS = os.path.join(BRIDGE, "agents.json")
HERE = os.path.dirname(os.path.abspath(__file__))
# The Tito.app this helper runs from, for Tito's setup: it warns when the helper runs from
# another copy (seen 7 Dec: the helper still ran a test build's code). None when run from the repo.
_bundle = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
APP_BUNDLE = _bundle if HERE.endswith("/Contents/Resources/bridge") else None
runner = Runner(HOME, HERE, COPIES, AGENTS, lambda message: log(message))
stamps = schedule.Stamps(STAMPS_FILE)

# Read-only: look at files and git history, nothing that writes or goes online.
# --restricted (Claude Code 2.1): ignores user, project and local settings (so a repo's
# .claude/settings.json hook can't run here), confines Read/Grep/Glob to the working folder, and
# removes command tools except those named in --tools. The one command allowed is tito-git, which
# refuses git's file-writing flags. Verified 26 Nov: a shell redirect from an allowed command and a
# read of ~/.zshrc were both refused in this mode. (Before, any "git log ..." was allowed, and
# `git log --output=<path>` writes any file.)
TOOLS = "Read,Grep,Glob,Bash"
ALLOWED_TOOLS = ["Read", "Grep", "Glob", "Bash(tito-git:*)"]
DISALLOWED_TOOLS = ["Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch", "Task"]
LOCKDOWN = ["--restricted", "--tools", TOOLS, "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}',
            "--no-session-persistence", "--allowedTools", *ALLOWED_TOOLS, "--disallowedTools", *DISALLOWED_TOOLS]

lock = threading.Lock()
# One index refresh at a time, whether periodic or "Refresh now": two at once ran git in the
# same copies and the last to write index.json dropped the other's entries (26 Nov review).
refresh_lock = threading.Lock()
# Set by the app's "Refresh now" on the Pipeline page: read GitHub now instead of waiting.
pipeline_now = threading.Event()
asks_running = threading.BoundedSemaphore(2)
state = {"claude": "ok", "lastError": None, "indexUpdatedAt": None}


def log(message):
    line = "{} {}".format(time.strftime("%H:%M:%S"), message)
    with lock:
        # In Terminal, also on screen; under launchd, only the log (stdout went to helper.out too,
        # so every line was stored twice, forever).
        if sys.stdout.isatty():
            print(line, flush=True)
        try:
            if os.path.exists(LOG) and os.path.getsize(LOG) > 2_000_000:
                os.replace(LOG, LOG + ".1")  # keep one older log, about 2 MB
            with open(LOG, "a") as f:
                f.write(line + "\n")
        except OSError:
            pass


def settings():
    cfg = config.read(CONFIG, HOME)
    # The repos folder the app asked for is read only once you approved it in the helper's own
    # dialog (workspace.py); until then the last approved one, or None (existing copies only).
    # TITO_WORKSPACE, for running by hand, comes from your environment, not the app.
    cfg["workspaceRequested"] = os.environ.get("TITO_WORKSPACE", cfg["workspace"])
    if "TITO_WORKSPACE" in os.environ:
        cfg["workspaceState"] = None
    else:
        try:
            written = os.path.getmtime(CONFIG)
        except OSError:
            written = 0.0
        cfg["workspace"], cfg["workspaceState"] = approvals.resolve(cfg["workspaceRequested"], written)
    cfg["askModel"] = os.environ.get("TITO_ASK_MODEL", cfg["askModel"])
    cfg["indexModel"] = os.environ.get("TITO_INDEX_MODEL", cfg["indexModel"])
    cfg["provider"] = os.environ.get("TITO_PROVIDER", cfg["provider"])
    if cfg["provider"] not in agents.PROVIDERS:
        cfg["provider"] = agents.DIRECT
    return cfg


def repos_status(indexer):
    """The "Your repos" line in setup: whether the folder you chose is approved, then whether
    macOS lets the helper read it."""
    cfg = settings()
    if cfg["workspaceState"]:
        return {"state": cfg["workspaceState"], "folder": cfg["workspaceRequested"]}
    return {"state": indexer.access, "folder": indexer.workspace} if indexer.access else None


# Notes (10 Dec): no tools at all, so whatever the meeting said, Claude has nothing to read or run
# with; and the locked sandbox (sandbox.direct_notes_profile) as a second, macOS-enforced layer.
NOTES_LOCKDOWN = ["--restricted", "--tools", "", "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}',
                  "--no-session-persistence", "--disallowedTools", *ALLOWED_TOOLS, *DISALLOWED_TOOLS]


def direct_command(model, workspace, locked=False):
    """Claude Code run directly, read-only, inside the sandbox (sandbox.py). `locked`: for notes."""
    command = [claude_path(), "-p", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
               "--model", model or "sonnet", *(NOTES_LOCKDOWN if locked else LOCKDOWN)]
    # Required: without macOS's sandbox, Claude doesn't run rather than run unconfined.
    profile = sandbox.direct_notes_profile(HOME, claude_path()) if locked else sandbox.direct_profile(HOME)
    return sandbox.wrap(command, profile)


def claude_path():
    return shutil.which("claude") or os.path.join(HOME, ".local/bin/claude")


def run_claude(prompt, cwd, purpose):
    """A repo summary (or other one-off run) with the chosen agent; returns its text."""
    cfg = settings()
    if cfg["provider"] != agents.DIRECT:
        model = cfg["askModel"] if purpose == "ask" else cfg["indexModel"]
        out, used = runner.run(cfg["provider"], model, prompt, cwd, cfg["workspace"],
                               timeout=240 if purpose == "ask" else 1200)
        if used:
            note_usage(used, purpose, model or cfg["provider"], provider=cfg["provider"],
                       repo=os.path.basename(cwd) if purpose == "index" else None)
        if out.error:
            state["lastError"] = out.error[:300]
            raise RuntimeError(out.error)
        return out.text
    claude = claude_path()
    if not os.path.exists(claude):
        state["claude"] = "missing"
        raise RuntimeError("Claude Code isn't installed on this Mac.")
    cfg = settings()
    model = cfg["askModel"] if purpose == "ask" else cfg["indexModel"]
    # Streamed, like answers, so a call stopped at the time limit still says what it used (each
    # request reports its tokens as it goes); with plain JSON output, a stopped call left nothing.
    command = direct_command(model, cfg["workspace"])
    timeout = 240 if purpose == "ask" else 1200
    timed_out = False
    try:
        done = subprocess.run(command, input=prompt, cwd=cwd, capture_output=True, text=True, timeout=timeout)
        out, err, code = done.stdout, done.stderr, done.returncode
    except subprocess.TimeoutExpired as stopped:
        timed_out = True
        out, err, code = stopped.stdout or "", stopped.stderr or "", None
        out, err = [x.decode(errors="replace") if isinstance(x, bytes) else x for x in (out, err)]
    s = stream.StreamState()
    for raw in out.splitlines():
        try:
            s.feed(json.loads(raw))
        except ValueError:
            continue
    note_usage(s.result, purpose, model, requests=s.requests,
               repo=os.path.basename(cwd) if purpose == "index" else None)
    try:
        if timed_out:
            raise RuntimeError("No result within {} minutes.".format(timeout // 60))
        if not s.done:
            raise RuntimeError("claude exited {}: {}".format(code, err.strip()[:300]))
        if s.error:
            raise RuntimeError(s.error)
        text = s.text
    except (RuntimeError, ValueError) as error:
        if prompts.classify_failure(str(error)) == "signedOut":
            state["claude"] = "signedOut"
        state["lastError"] = str(error)[:300]
        raise
    state["claude"] = "ok"
    return text


def note_usage(result, purpose, model, **extra):
    """Logs one call to ~/.tito/usage.jsonl and refreshes the totals the app shows."""
    line = usage.record(result, purpose, model, **extra)
    if line is not None:
        usage.write_summary(USAGE)
    return line


def stream_ask(prompt, on_update, locked=False):
    """Runs a question with answers streamed as they're written; calls on_update(state) as text
    arrives. Returns the final state: Claude Code's StreamState, or the ACP Outcome with its
    usage already recorded (`recorded`). `locked`, for notes: no tools, a new empty working
    folder removed afterwards, and nothing in your home folder readable (sandbox.py, Notes)."""
    if not locked:
        return _stream_ask(prompt, on_update, COPIES, False)
    folder = sandbox.notes_folder()
    try:
        return _stream_ask(prompt, on_update, folder, True)
    finally:
        sandbox.done_with_notes_folder(folder)


def _stream_ask(prompt, on_update, folder, locked):
    cfg = settings()
    if cfg["provider"] != agents.DIRECT:
        out, used = runner.run(cfg["provider"], cfg["askModel"], prompt, folder, cfg["workspace"], on_update=on_update, locked=locked)
        out.recorded = note_usage(used, "ask", cfg["askModel"] or cfg["provider"], provider=cfg["provider"]) if used else None
        if out.error:
            state["lastError"] = out.error[:300]
        return out
    claude = claude_path()
    if not os.path.exists(claude):
        state["claude"] = "missing"
        raise RuntimeError("Claude Code isn't installed on this Mac.")
    command = direct_command(cfg["askModel"], cfg["workspace"], locked=locked)
    process = subprocess.Popen(command, cwd=folder, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, text=True)
    process.stdin.write(prompt)
    process.stdin.close()
    # Drain stderr as it comes (a full pipe would stall claude), and kill claude after 4 minutes
    # even if it goes silent: the old deadline was only checked when a line arrived, so a quiet
    # claude held its slot forever and two of them stopped all answers (26 Nov review).
    errors = []
    drain = threading.Thread(target=lambda: errors.append(process.stderr.read()), daemon=True)
    drain.start()
    timed_out = []
    watchdog = threading.Timer(240, lambda: (timed_out.append(True), process.kill()))
    watchdog.start()
    s = stream.StreamState()
    try:
        for raw in process.stdout:
            try:
                s.feed(json.loads(raw))
            except ValueError:
                continue
            on_update(s)
            if s.done:
                break
    finally:
        watchdog.cancel()
        if process.poll() is None:
            process.kill()
    drain.join(timeout=2)
    if not s.done:
        s.error = "No answer within 4 minutes." if timed_out else (("".join(errors)).strip()[:300] or "Claude stopped without an answer.")
    if s.error:
        if prompts.classify_failure(s.error) == "signedOut":
            state["claude"] = "signedOut"
        state["lastError"] = s.error[:300]
    else:
        state["claude"] = "ok"
    return s


def write_json(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, path)


def answer(request_path, indexer):
    with asks_running:
        started = time.time()
        try:
            with open(request_path) as f:
                request = json.load(f)
            if not isinstance(request, dict):
                raise ValueError("not an object")
            for field in ("selected", "context", "question"):
                if request.get(field) is not None and not isinstance(request[field], str):
                    raise ValueError(field + " is not text")
            ask_id = str(request["id"])
            # The app always sends a UUID. Anything else would be joined into a file path below
            # and could point outside answers/ (security review, 8 Dec).
            if not ASK_ID.match(ask_id):
                raise ValueError("id is not a UUID")
        except (OSError, ValueError, KeyError, TypeError) as error:
            # A request that can't be read is filed away, not retried on every restart.
            log("unreadable request {}: {}".format(os.path.basename(request_path), error))
            os.replace(request_path, os.path.join(DONE, "unreadable-" + os.path.basename(request_path)))
            return
        # The length, never the words: the log outlives a deleted meeting (security review, 8 Dec).
        log("ask {} ({}): {} characters selected".format(ask_id, request.get("kind"), len(request.get("selected") or "")))
        answer_path = os.path.join(ANSWERS, ask_id + ".json")
        last_write = [0.0]

        def partial(s):
            # Write what's there so far, at most about three times a second.
            if time.time() - last_write[0] >= 0.3 and not s.done:
                write_json(answer_path, {"id": ask_id, "status": "partial", "markdown": s.text.strip(),
                                         "activity": s.activity, "seconds": round(time.time() - started, 1)})
                last_write[0] = time.time()

        if request.get("kind") == "check":
            refresh_for_check(indexer, ask_id, answer_path)
        try:
            s = stream_ask(prompts.ask_prompt(request, indexer.overview(), pipeline_summary()), partial,
                           locked=request.get("kind") == "notes")
            if hasattr(s, "recorded"):
                used = s.recorded  # an ACP agent's run, already in the usage log
            else:
                used = note_usage(s.result, "ask", settings()["askModel"], requests=s.requests, ask=ask_id, kind=request.get("kind"))
            if s.error:
                reply = {"id": ask_id, "status": "failed", "error": s.error[:400], "seconds": round(time.time() - started, 1)}
            else:
                reply = {"id": ask_id, "status": "done", "markdown": s.text.strip(), "seconds": round(time.time() - started, 1)}
            if used and used.get("cost") is not None:
                reply["cost"] = usage.exact(decimal.Decimal(str(used["cost"])))  # what it was worth, shown under it
                if used.get("estimated"):
                    reply["estimated"] = True  # Tito stopped it before Claude reported a cost
        except Exception as error:
            reply = {"id": ask_id, "status": "failed", "error": str(error)[:400], "seconds": round(time.time() - started, 1)}
        write_json(os.path.join(ANSWERS, ask_id + ".json"), reply)
        # Keep the question for the record; never delete.
        os.replace(request_path, os.path.join(DONE, os.path.basename(request_path).replace(".working", "")))
        log("answered {} in {} s ({})".format(ask_id, reply["seconds"], reply["status"]))


def claim(folder, name):
    """Rename a request so it's handled once, even if two helpers run."""
    path = os.path.join(folder, name)
    try:
        os.replace(path, path + ".working")
        return path + ".working"
    except OSError:
        return None


def refresh(indexer, only=None, force=False, on_fetched=None):
    with refresh_lock:
        refresh_unlocked(indexer, only, force, on_fetched)


def refresh_unlocked(indexer, only=None, force=False, on_fetched=None):
    indexer.workspace = settings()["workspace"]
    if only is None:
        stamps.mark("index", time.time())
    try:
        indexer.refresh(only=only, force=force, on_fetched=on_fetched)
        state["indexUpdatedAt"] = time.time()
        log("index up to date ({} repos)".format(len(indexer.entries())))
    except Exception as error:
        state["lastError"] = "Index refresh failed: {}".format(error)[:300]
        log(state["lastError"])


def watch(indexer):
    def guarded_refresh(only=None, force=False):
        refresh(indexer, only, force)  # refresh() takes the one refresh lock

    approvals.on_approved = lambda: threading.Thread(target=guarded_refresh, kwargs={"force": False}, daemon=True).start()
    while True:
        for name in sorted(os.listdir(REQUESTS)):
            if name.endswith(".json") and (working := claim(REQUESTS, name)):
                threading.Thread(target=answer, args=(working, indexer), daemon=True).start()
        for name in sorted(os.listdir(COMMANDS)):
            if name.endswith(".json") and (working := claim(COMMANDS, name)):
                try:
                    with open(working) as f:
                        command = json.load(f)
                except (OSError, ValueError):
                    command = {}
                if not isinstance(command, dict):  # valid JSON but not an object stopped the helper
                    command = {}
                if command.get("command") == "setKey":
                    # Holds an API key: removed at once, never filed in done/ like other commands.
                    os.remove(working)
                    threading.Thread(target=save_key, args=(command.get("provider"), command.get("key") or ""), daemon=True).start()
                    continue
                os.replace(working, os.path.join(DONE, "command-" + name))
                if command.get("command") == "checkProvider":
                    threading.Thread(target=check_provider, args=(command.get("provider"),), daemon=True).start()
                elif command.get("command") == "refresh":
                    repo = command.get("repo")
                    log("refresh now: {}".format(repo or "all repos"))
                    threading.Thread(target=guarded_refresh, kwargs={"only": repo, "force": True}, daemon=True).start()
                elif command.get("command") == "checkRepos":
                    # Setup's Allow access: read the repos folder now, so macOS asks while the
                    # user is looking at setup, then refresh what's found.
                    indexer.workspace = settings()["workspace"]
                    indexer.access = indexer_module.folder_access(indexer.workspace)
                    log("repos folder: {}".format(indexer.access))
                    if indexer.access == "ok":
                        threading.Thread(target=guarded_refresh, kwargs={"force": False}, daemon=True).start()
                elif command.get("command") == "refreshPipeline":
                    log("pipeline refresh now")
                    pipeline_now.set()
                elif command.get("command") == "uninstall":
                    # Uninstall Tito…: the sandboxed app can't remove the background item or
                    # ~/.tito's contents, so it asks the helper (removal.py), which moves them to the Bin.
                    threading.Thread(target=removal.uninstall, daemon=True,
                                     args=(HOME, APP_BUNDLE, command.get("removeData") is True, log),
                                     kwargs={"close_agents": runner.close_all}).start()
        time.sleep(0.5)


def app_open():
    try:
        with open(APP_BEAT) as f:
            return config.app_recently_open(json.load(f), time.time())
    except (OSError, ValueError):
        return False


def keep_index_fresh(indexer):
    """Twice a day at the times in Settings (schedule.py), while Tito is open; a time missed
    while it was closed runs once when it opens. A first index runs straight away. Restarting the
    helper is no reason to refresh: when it last ran is kept in Bridge/refresh.json."""
    while True:
        times = schedule.parse_times(settings()["refreshTimes"])
        if not indexer.entries() or (schedule.due(stamps.get("index"), datetime.datetime.now(), times) and app_open()):
            refresh(indexer)
        time.sleep(30)


def refresh_for_check(indexer, ask_id, answer_path):
    """A Check asked more than an hour after the last refresh (decided 7 Dec): bring the repo
    copies up to date before answering, so "does this match dev?" reads current code, and
    re-index what moved in the background. Waits for the fetch only, at most 90 s."""
    if time.time() - stamps.get("index") <= schedule.CHECK_STALE_AFTER or refresh_lock.locked():
        return
    write_json(answer_path, {"id": ask_id, "status": "partial", "markdown": "",
                             "activity": "Updating the repos first", "seconds": 0})
    fetched = threading.Event()
    log("check: last refresh over an hour ago; updating the repos first")
    threading.Thread(target=refresh, args=(indexer,), kwargs={"on_fetched": fetched.set}, daemon=True).start()
    fetched.wait(90)


def pipeline_summary():
    try:
        with open(PIPELINE) as f:
            return pipeline.summary(json.load(f).get("prs", []))
    except (OSError, ValueError):
        return ""


def keep_pipeline_fresh(indexer):
    """Twice a day at the same times as the index (schedule.py), while Tito is open, and at once
    for Refresh now or when there's no pipeline yet: open PRs and those merged or closed in the
    rolling window, for every repo, from GitHub. No Claude time."""
    while True:
        asked = pipeline_now.is_set()
        times = schedule.parse_times(settings()["refreshTimes"])
        if asked or not os.path.exists(PIPELINE) or (
                schedule.due(stamps.get("pipeline"), datetime.datetime.now(), times) and app_open()):
            stamps.mark("pipeline", time.time())
            pipeline_now.clear()
            days = settings()["pipelineDays"]
            now = datetime.datetime.now(datetime.timezone.utc)
            slugs = [e["slug"] for e in indexer.entries() if e.get("slug")]
            try:
                with open(PIPELINE) as f:
                    previous = json.load(f).get("prs", [])
            except (OSError, ValueError):
                previous = []
            prs = pipeline.fetch(slugs, days, now, log, previous)
            os.makedirs(os.path.dirname(PIPELINE), exist_ok=True)
            write_json(PIPELINE, {"generatedAt": now.strftime("%Y-%m-%dT%H:%M:%SZ"), "windowDays": days, "prs": prs})
            log("pipeline: {} open, {} merged and {} closed in the last {} days".format(
                sum(p["state"] == "open" for p in prs), sum(p["state"] == "merged" for p in prs),
                sum(p["state"] == "closed" for p in prs), days))
        pipeline_now.wait(30)  # wakes at once for "Refresh now"


def save_key(provider, key):
    if provider not in agents.PROVIDERS or not agents.PROVIDERS[provider].get("key_env"):
        return
    ok = agents.set_key(provider, key.strip())
    log("{} for {}".format(("API key saved" if key.strip() else "API key removed") if ok else "couldn't save the API key",
                           agents.PROVIDERS[provider]["label"]))
    runner.set_status(provider, problem=None if ok else "Couldn't save the key in the Keychain.")
    if ok and key.strip():
        check_provider(provider)


def check_provider(provider):
    """Starts the provider's agent and opens one session, to learn its models and whether it
    works; Settings shows the result. Asks nothing, so it costs nothing."""
    if provider not in agents.PROVIDERS or agents.PROVIDERS[provider]["kind"] == "direct":
        return
    cfg = settings()
    # Shown as "Checking…" while it runs, so a saved key doesn't read as still saving.
    runner.set_status(provider, checking=True)
    try:
        agent = runner.agent(provider, cfg["workspace"])
        session = agent.new_session(COPIES, meta=agents.session_meta(provider))
        runner.remember_models(provider, session)
        agent.close_session(session.get("sessionId"))
        runner.set_status(provider, ready=True, problem=None, checking=False, checkedAt=time.time())
        log("{} is ready".format(agents.PROVIDERS[provider]["label"]))
    except Exception as error:
        runner.set_status(provider, ready=False, problem=str(error)[:300], checking=False, checkedAt=time.time())
        log("{} isn't ready: {}".format(agents.PROVIDERS[provider]["label"], error))


def follow_parent():
    """Under Tito Helper, stop when it's gone: if it's killed outright (an update replacing it),
    this process would run on alone, hold the helper's lock, and make the restarted helper step
    aside (seen 7 Dec). Tito Helper passes its process ID in TITO_HELPER_PARENT."""
    parent = os.environ.get("TITO_HELPER_PARENT")
    if not parent or not parent.isdigit():
        return
    while True:
        if os.getppid() != int(parent):
            log("Tito Helper stopped; this helper stops too")
            os._exit(0)
        time.sleep(2)


def heartbeat(indexer):
    usage_written = 0.0
    while True:
        # The usage totals also change with the clock ("Today" starts again at midnight).
        if time.time() - usage_written >= 60:
            usage.write_summary(USAGE)
            usage_written = time.time()
        # "claude" is the direct path's state; with an ACP provider, problems show in agents.json.
        if settings()["provider"] != agents.DIRECT:
            state["claude"] = "ok"
        elif not os.path.exists(claude_path()):
            state["claude"] = "missing"
        elif state["claude"] == "missing":
            state["claude"] = "ok"
        prune()
        write_json(STATUS, {
            "pid": os.getpid(), "at": time.time(), "indexing": indexer.progress,
            "indexUpdatedAt": state["indexUpdatedAt"], "claude": state["claude"],
            "repoCount": len(indexer.entries()), "lastError": state["lastError"],
            "reposFound": indexer.found, "indexProblem": indexer.skip_reason,
            "provider": settings()["provider"],
            "sandboxed": sandbox.available(),
            "app": APP_BUNDLE,
            "repos": repos_status(indexer),
        })
        time.sleep(5)


last_prune = [0.0]


def prune(now=None):
    """Hourly: answers older than a day (the app has read them) and finished requests older than
    30 days. Both folders grew forever before (26 Nov review)."""
    now = now or time.time()
    if now - last_prune[0] < 3600:
        return
    last_prune[0] = now
    for folder, age in ((ANSWERS, 86_400), (DONE, 30 * 86_400)):
        try:
            for name in os.listdir(folder):
                path = os.path.join(folder, name)
                if now - os.path.getmtime(path) > age:
                    os.remove(path)
        except OSError:
            pass


def hold_single_lock():
    """An exclusive lock on a file, held for the helper's life. Two helpers (one from Terminal,
    one from launchd) could both start before either wrote a status, and answer the same
    question twice. Returns the open file, or None if another helper holds the lock."""
    import fcntl
    os.makedirs(BRIDGE, exist_ok=True)
    # In ~/.tito, outside the shared folder the sandboxed app can write: there, holding the lock
    # was enough to make the helper step aside (security review, 8 Dec).
    handle = open(os.path.join(os.path.dirname(APP), "helper.lock"), "w")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        handle.close()
        return None
    return handle


def read_status():
    try:
        with open(STATUS) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def pid_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def main():
    # First, before touching any files another helper may be working on.
    single = hold_single_lock()
    if single is None or config.another_helper_running(read_status(), time.time(), os.getpid(), pid_alive):
        # Exit quietly; when installed in the background, macOS tries again in 30 s and this
        # helper takes over once the other one stops.
        log("another Tito helper is already running; this one is stepping aside")
        return

    config.make_private(os.path.join(HOME, ".tito"), log)
    for folder in (REQUESTS, ANSWERS, DONE, COMMANDS, INDEX):  # creates the shared folder too
        os.makedirs(folder, exist_ok=True)
    # Questions left half-done by a previous run go back in the queue, if they're recent. An
    # hour-old question would cost Claude time to answer a meeting moment long gone.
    for name in os.listdir(REQUESTS):
        if name.endswith(".working"):
            path = os.path.join(REQUESTS, name)
            if time.time() - os.path.getmtime(path) < 600:
                os.replace(path, os.path.join(REQUESTS, name[: -len(".working")]))
            else:
                os.replace(path, os.path.join(DONE, "stale-" + name[: -len(".working")]))
    # A command a previous run claimed but never finished. A setKey one holds an API key in
    # plain text, so none are kept: the app sends a new one if it still needs it.
    for name in os.listdir(COMMANDS):
        if name.endswith(".working"):
            os.remove(os.path.join(COMMANDS, name))

    cfg = settings()
    runner.write_status()
    indexer = Indexer(cfg["workspace"], COPIES, INDEX, run_claude, log)
    if os.path.exists(os.path.join(INDEX, "index.json")):
        state["indexUpdatedAt"] = os.path.getmtime(os.path.join(INDEX, "index.json"))

    log("helper running. Repos folder: {}. Private copies: {}. Answers with: {} ({}). Sandbox: {}.".format(
        cfg["workspace"], COPIES, agents.PROVIDERS[cfg["provider"]]["label"], cfg["askModel"] or "its default model",
        "on" if sandbox.available() else "UNAVAILABLE"))
    threading.Thread(target=heartbeat, args=(indexer,), daemon=True).start()
    threading.Thread(target=follow_parent, daemon=True).start()
    if APP_BUNDLE:
        # When Tito.app is deleted, the helper takes away its background item and stops.
        threading.Thread(target=removal.follow_app, args=(HOME, APP_BUNDLE, log), daemon=True).start()
    threading.Thread(target=keep_index_fresh, args=(indexer,), daemon=True).start()
    threading.Thread(target=keep_pipeline_fresh, args=(indexer,), daemon=True).start()
    try:
        watch(indexer)
    except KeyboardInterrupt:
        log("helper stopped")


if __name__ == "__main__":
    main()
