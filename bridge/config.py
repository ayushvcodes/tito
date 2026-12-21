"""The helper's settings. The app writes them to Bridge/config.json from its Settings window;
anything missing or invalid falls back to a default."""
import json
import os

import schedule

DEFAULTS = {"askModel": "sonnet", "indexModel": "sonnet", "refreshMinutes": 30, "refreshTimes": ["09:00", "14:00"], "pipelineDays": 14,
            # Which agent answers (agents.PROVIDERS); the direct Claude Code path is the default.
            "provider": "claude-subscription"}
PROVIDERS = ("claude-subscription", "claude", "codex", "openrouter", "gemini", "antigravity")


def load(raw, home):
    cfg = dict(DEFAULTS)
    cfg["workspace"] = os.path.join(home, "Developer")  # the app always sends the chosen folder
    if isinstance(raw.get("workspace"), str) and raw["workspace"].strip():
        cfg["workspace"] = raw["workspace"]
    for key in ("askModel", "indexModel"):
        if isinstance(raw.get(key), str):
            cfg[key] = raw[key].strip()
    if raw.get("provider") in PROVIDERS:
        cfg["provider"] = raw["provider"]
    days = raw.get("pipelineDays")
    if isinstance(days, (int, float)) and not isinstance(days, bool):
        cfg["pipelineDays"] = max(1, int(days))
    # When the index and pull requests refresh, as "HH:MM" (schedule.py); refreshMinutes is from
    # before 7 Dec and no longer used.
    if isinstance(raw.get("refreshTimes"), list):
        cfg["refreshTimes"] = ["{:02d}:{:02d}".format(h, m) for h, m in schedule.parse_times(raw["refreshTimes"])]
    minutes = raw.get("refreshMinutes")
    if isinstance(minutes, (int, float)) and not isinstance(minutes, bool):
        cfg["refreshMinutes"] = max(5, int(minutes))
    return cfg


def read(path, home):
    try:
        with open(path) as f:
            raw = json.load(f)
    except (OSError, ValueError):
        raw = {}
    return load(raw if isinstance(raw, dict) else {}, home)


def app_recently_open(beat, now, window=600):
    """The app writes Bridge/app.json every 30 s while it's open. The helper only spends
    Claude time on index refreshes when Tito was open in the last `window` seconds."""
    at = beat.get("at") if isinstance(beat, dict) else None
    return isinstance(at, (int, float)) and now - at <= window


def another_helper_running(status, now, my_pid, alive):
    """True when another helper wrote a fresh heartbeat and is still alive, so this one should
    step aside (for example one started in Terminal while the background one is installed)."""
    pid, at = status.get("pid"), status.get("at")
    if not isinstance(pid, int) or not isinstance(at, (int, float)) or pid == my_pid:
        return False
    return now - at <= 20 and alive(pid)


def make_private(folder, log=lambda m: None):
    """~/.tito readable only by you (21 Dec). It was created readable by everyone, and macOS lets
    other accounts on the Mac look inside your home folder: they could read meeting transcripts
    in its notes requests, and the API key in the moment it's handed to the helper. A link is
    left alone (and said): the folder it points to isn't Tito's to change."""
    if os.path.islink(folder):
        log("{} is a link; its permissions are left as they are".format(folder))
        return
    os.makedirs(folder, mode=0o700, exist_ok=True)
    os.chmod(folder, 0o700)


def shared_root(home):
    """Where the app and the helper exchange files. Not inside the app's container: macOS
    refuses a background helper there (26 Nov 2026). Must match SharedFolder.swift."""
    return os.path.join(home, ".tito", "shared")
