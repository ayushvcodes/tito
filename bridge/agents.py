"""The agents Tito can answer with, how to start each one, and its API key.

Rule (decided 2 Dec): a subscription is used only through the provider's own, unmodified
program. Claude Code has no ACP mode, so "Claude (your subscription)" runs your installed
`claude` directly, as Tito always has. Every other choice goes through ACP with your own API key,
which each provider allows for apps like Tito. Keys live in the macOS Keychain, never in a file.
Every agent runs inside the sandbox in sandbox.py.

Versions are pinned: Tito runs exactly the adapter it was tested with. The npm adapters install
with pnpm from bridge/adapters/<provider>/pnpm-lock.yaml, only for the provider you choose (see
adapters.py); the "npm" field below is the version that lockfile pins, for reference.
"""
import glob
import os
import shutil
import subprocess

import adapters

DIRECT = "claude-subscription"

PROVIDERS = {
    DIRECT: {
        "label": "Claude (your subscription)",
        "kind": "direct",
        "note": "Runs your installed Claude Code, unmodified, signed in with your Claude plan. Anthropic "
                "hasn't said whether apps like Tito may use a Claude subscription this way; an Anthropic API "
                "key has no such question.",
    },
    "claude": {
        "label": "Claude (Anthropic API key)",
        "kind": "acp",
        "npm": "@agentclientprotocol/claude-agent-acp@0.114.0",
        "bin": "claude-agent-acp",
        # Hides subscription login: through Anthropic's Agent SDK, apps must use an API key.
        "args": ["--hide-claude-auth"],
        "key_env": "ANTHROPIC_API_KEY",
        "key_name": "Anthropic API key",
        "key_url": "https://console.anthropic.com/settings/keys",
        "default_model": "sonnet",
        "readonly": "Claude's tool list: read files, search, and read-only git history (tito-git)",
    },
    "codex": {
        "label": "OpenAI Codex (API key)",
        "kind": "acp",
        "npm": "@agentclientprotocol/codex-acp@2.13.0",
        "bin": "codex-acp",
        "key_env": "OPENAI_API_KEY",
        "also_env": {"CODEX_API_KEY": "$KEY", "INITIAL_AGENT_MODE": "read-only"},
        "key_name": "OpenAI API key",
        "key_url": "https://platform.openai.com/api-keys",
        # codex-acp needs this sign-in step before a session (seen 2 Dec: "Authentication required").
        "auth_method": "api-key",
        "default_model": "",
        "readonly": "Codex's read-only mode",
    },
    "openrouter": {
        "label": "OpenRouter (API key)",
        "kind": "acp",
        "npm": "opencode-ai@1.19.6",
        "bin": "opencode",
        "args": ["acp"],
        "key_env": "OPENROUTER_API_KEY",
        "key_name": "OpenRouter API key",
        "key_url": "https://openrouter.ai/settings/keys",
        "default_model": "",
        # OpenCode lists 361 models and defaults to its own hosted ones (opencode/big-pickle, seen
        # 2 Dec), which answered even with a wrong OpenRouter key. Only OpenRouter models are
        # offered or used: a question never goes anywhere you didn't pick.
        "model_prefix": "openrouter/",
        # OpenCode didn't send OPENROUTER_API_KEY on its own ("Missing Authentication header",
        # 2 Dec); its config, given through the environment, points it at the key.
        "also_env": {"OPENCODE_CONFIG_CONTENT": '{"provider":{"openrouter":{"options":{"apiKey":"{env:OPENROUTER_API_KEY}"}}}}'},
        "require_model": True,
        # OpenCode starts in "build" mode, which edits files; "plan" doesn't.
        "mode": "plan",
        "readonly": "OpenCode's plan mode, and the macOS sandbox",
    },
    "gemini": {
        "label": "Gemini CLI (API key)",
        "kind": "acp",
        "npm": "@google/gemini-cli@0.72.0",
        "bin": "gemini",
        "args": ["--acp"],
        "key_env": "GEMINI_API_KEY",
        "key_name": "Gemini API key",
        "key_url": "https://aistudio.google.com/apikey",
        "auth_method": "gemini-api-key",
        "default_model": "",
        "readonly": "the macOS sandbox, and Gemini asks before writing (Tito says no)",
    },
    "antigravity": {
        "label": "Antigravity (API key)",
        "kind": "acp",
        "command": ["agy", "acp"],
        "key_env": "GEMINI_API_KEY",
        "key_name": "Gemini API key",
        "key_url": "https://aistudio.google.com/apikey",
        "install_url": "https://antigravity.google/docs/cli",
        "auth_method": "gemini-api-key",
        "default_model": "",
        "readonly": "the macOS sandbox, and Antigravity asks before acting (Tito says no)",
    },
}

# Claude through ACP gets the same read-only tool list as Claude Code run directly.
CLAUDE_TOOLS = ["Read", "Grep", "Glob", "Bash"]
CLAUDE_ALLOWED = ["Read", "Grep", "Glob", "Bash(tito-git:*)"]
CLAUDE_DISALLOWED = ["Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch", "Task"]


def session_meta(provider):
    if provider == "claude":
        return {"claudeCode": {"options": {"tools": CLAUDE_TOOLS, "allowedTools": CLAUDE_ALLOWED,
                                           "disallowedTools": CLAUDE_DISALLOWED, "settingSources": []}}}
    return None


# -- Keys, in the macOS Keychain

def key_service(provider):
    # Gemini CLI and Antigravity share one key.
    return "dev.ayvy.Tito." + ("gemini" if provider == "antigravity" else provider)


def get_key(provider):
    try:
        done = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", key_service(provider),
                               "-a", "api-key", "-w"], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return done.stdout.strip() or None if done.returncode == 0 else None


def set_key(provider, key):
    """Stores the key, given through stdin so it never shows in the process list. An empty key
    removes it."""
    service = key_service(provider)
    if not key:
        subprocess.run(["/usr/bin/security", "delete-generic-password", "-s", service, "-a", "api-key"],
                       capture_output=True, timeout=10)
        return True
    if any(c in key for c in "\n\r\" "):
        return False
    done = subprocess.run(["/usr/bin/security", "-i"], input='add-generic-password -U -s {} -a api-key -w "{}"\n'.format(service, key),
                          capture_output=True, text=True, timeout=10)
    return done.returncode == 0 and get_key(provider) == key


# -- Finding programs (the helper starts at login with a bare PATH)

def node_bin_dir(home):
    """The folder holding node and npx: Homebrew, /usr/local, or the newest nvm, fnm or Volta install."""
    candidates = ["/opt/homebrew/bin", "/usr/local/bin", os.path.join(home, ".volta/bin")]
    nvm = sorted(glob.glob(os.path.join(home, ".nvm/versions/node/*/bin")), key=_version_key, reverse=True)
    fnm = sorted(glob.glob(os.path.join(home, ".local/share/fnm/node-versions/*/installation/bin")), key=_version_key, reverse=True)
    for folder in candidates + nvm + fnm:
        if os.path.exists(os.path.join(folder, "node")) and os.path.exists(os.path.join(folder, "npx")):
            return folder
    found = shutil.which("npx")
    return os.path.dirname(found) if found else None


def _version_key(path):
    for part in path.split(os.sep):
        if part.startswith("v") and part[1:2].isdigit():
            return tuple(int(x) if x.isdigit() else 0 for x in part[1:].split("."))
    return (0,)


def command_for(provider, home):
    """(command, problem): how to start the agent, or why it can't start yet."""
    spec = PROVIDERS[provider]
    if spec["kind"] == "direct":
        claude = shutil.which("claude") or os.path.join(home, ".local/bin/claude")
        return ([claude], None) if os.path.exists(claude) else (None, "Claude Code isn't installed on this Mac.")
    if "command" in spec:
        program = shutil.which(spec["command"][0]) or _first_existing(home, spec["command"][0])
        if not program:
            return None, "{} isn't installed. Install it from {}.".format(spec["label"].split(" (")[0], spec.get("install_url", "its website"))
        return [program] + spec["command"][1:], None
    needs = install_needs(provider, home)
    if needs == "node":
        return None, "Node.js is not installed. {} needs it. Click Download Node.js and open the installer. Then click Check.".format(spec["label"].split(" (")[0])
    if needs == "pnpm":
        return None, adapters.PNPM_MISSING
    return [adapters.binary(home, provider, spec["bin"])] + spec.get("args", []), None


def install_needs(provider, home):
    """What an npm-based agent still needs on this Mac before it can start: "node", "pnpm", or
    None. Reported in agents.json beside the message, so the app can offer the right button: a
    download for Node.js, a command to copy for pnpm (clean-account test, 21 Dec)."""
    spec = PROVIDERS[provider]
    if spec["kind"] == "direct" or "command" in spec:
        return None
    if not node_bin_dir(home):
        return "node"
    # Installed with pnpm on first start (adapters.ensure); until then, pnpm itself is needed.
    if not adapters.installed(home, provider) and not adapters.pnpm_path(home):
        return "pnpm"
    return None


def _first_existing(home, name):
    for folder in (os.path.join(home, ".local/bin"), "/opt/homebrew/bin", "/usr/local/bin", os.path.join(home, ".antigravity/bin")):
        path = os.path.join(folder, name)
        if os.path.exists(path):
            return path
    return None


def environment(provider, key, home, bridge_dir, own_home=None):
    """The agent's environment: your PATH plus node and tito-git, and its key. Other providers'
    keys are left out, and the sandbox keeps agents out of the Keychain, so each agent only sees
    its own. With `own_home`, the agent's home folder and config, data and cache folders are its
    own (sandbox.agent_home), so it never reads or writes your settings for that tool."""
    env = {k: v for k, v in os.environ.items() if k not in _ALL_KEY_ENVS}
    node = node_bin_dir(home)
    env["PATH"] = os.pathsep.join(p for p in [bridge_dir, node, env.get("PATH", "")] if p)
    # tito-git finds the copies through ~ unless told; ~ is about to change.
    env.setdefault("TITO_COPIES", os.path.join(home, ".tito", "repos"))
    if own_home:
        env["HOME"] = own_home
        env["XDG_CONFIG_HOME"] = os.path.join(own_home, ".config")
        env["XDG_DATA_HOME"] = os.path.join(own_home, ".local", "share")
        env["XDG_STATE_HOME"] = os.path.join(own_home, ".local", "state")
        env["XDG_CACHE_HOME"] = os.path.join(own_home, ".cache")
        env["CLAUDE_CONFIG_DIR"] = os.path.join(own_home, ".claude")
        env["npm_config_cache"] = os.path.join(own_home, ".npm")
    spec = PROVIDERS[provider]
    if key and spec.get("key_env"):
        env[spec["key_env"]] = key
        for name, value in spec.get("also_env", {}).items():
            env[name] = key if value == "$KEY" else value
    elif spec.get("also_env"):
        for name, value in spec["also_env"].items():
            if value != "$KEY":
                env[name] = value
    return env


_ALL_KEY_ENVS = {"ANTHROPIC_API_KEY", "OPENAI_API_KEY", "CODEX_API_KEY", "OPENROUTER_API_KEY", "GEMINI_API_KEY",
                 "GOOGLE_API_KEY"}
