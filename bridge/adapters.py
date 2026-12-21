"""Tito's ACP adapters, installed with pnpm from a lockfile Tito ships, not fetched by npx.

Why (security review, 8 Dec): `npx -y pkg@version` pinned only the top package. Every package
under it resolved fresh on first run, with nothing checking it, into a cache inside the agent's
own home folder, which the agent may write, so one steered run could change the code later runs
loaded. Now:

- Each provider has its own pnpm project in bridge/adapters/<provider>: pnpm-lock.yaml pins
  every package with its hash, and pnpm-workspace.yaml turns on pnpm's supply-chain settings (a
  minimum release age, no install scripts, no git or tarball dependencies, no provenance
  downgrades).
- Only the provider you choose is installed, into ~/.tito/adapters/<provider>, which no agent's
  sandbox may write, with `pnpm install --frozen-lockfile`, and again only when the app ships a
  different lockfile for it.
- No install script runs. OpenCode's would only copy its Mac binary out of
  opencode-darwin-<arch>; Tito starts that binary directly.

pnpm must be installed, like Apple's command-line tools: setup says so when it isn't.
"""
import hashlib
import os
import platform
import shutil
import subprocess
import threading

SOURCES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "adapters")
FILES = ("package.json", "pnpm-lock.yaml", "pnpm-workspace.yaml")
STAMP = ".installed"
# Setup and Settings show a Copy command button with this message (installNeeds "pnpm", 21 Dec):
# a stranger in the clean-account test wouldn't have known which of pnpm's installers to use.
PNPM_MISSING = ("pnpm is not installed. Tito needs pnpm to install this AI. Click Copy command, paste the "
                "command in Terminal, and press Return. Then click Check.")
_installing = threading.Lock()


def source(provider, sources=SOURCES):
    return os.path.join(sources, provider)


def folder(home, provider):
    return os.path.join(home, ".tito", "adapters", provider)


def pnpm_path(home):
    """pnpm, wherever its installers put it (the helper starts at login with a bare PATH)."""
    for path in (shutil.which("pnpm"), os.path.join(home, "Library", "pnpm", "pnpm"),
                 os.path.join(home, "Library", "pnpm", "bin", "pnpm"), "/opt/homebrew/bin/pnpm",
                 "/usr/local/bin/pnpm", os.path.join(home, ".local", "share", "pnpm", "pnpm")):
        if path and os.path.exists(path):
            return path
    return None


def fingerprint(provider, sources=SOURCES):
    """One hash of the provider's three files, so an app update with a new lockfile reinstalls."""
    digest = hashlib.sha256()
    for name in FILES:
        with open(os.path.join(source(provider, sources), name), "rb") as f:
            digest.update(name.encode() + b"\0" + f.read() + b"\0")
    return digest.hexdigest()


def installed(home, provider, sources=SOURCES):
    try:
        with open(os.path.join(folder(home, provider), STAMP)) as f:
            return f.read().strip() == fingerprint(provider, sources)
    except OSError:
        return False


def binary(home, provider, bin_name):
    """The program to start. OpenCode's is the binary for this Mac's chip."""
    if bin_name == "opencode":
        arch = "arm64" if platform.machine() == "arm64" else "x64"
        package = "opencode-darwin-" + arch
        return os.path.join(folder(home, provider), "node_modules", package, "bin", "opencode")
    return os.path.join(folder(home, provider), "node_modules", ".bin", bin_name)


def ensure(home, provider, node_dir, log, sources=SOURCES):
    """Installs this provider's adapter if this app's lockfile for it isn't installed yet.
    Returns a problem to show, or None. The first install can download a few hundred MB."""
    with _installing:
        if installed(home, provider, sources):
            return None
        pnpm = pnpm_path(home)
        if not pnpm:
            return PNPM_MISSING
        dest = folder(home, provider)
        os.makedirs(dest, exist_ok=True)
        stamp = os.path.join(dest, STAMP)
        if os.path.exists(stamp):
            os.remove(stamp)
        for name in FILES:
            shutil.copyfile(os.path.join(source(provider, sources), name), os.path.join(dest, name))
        env = dict(os.environ)
        env["PATH"] = os.pathsep.join(p for p in [node_dir, os.path.dirname(pnpm), env.get("PATH", "")] if p)
        log("installing the {} adapter with pnpm into {}".format(provider, dest))
        try:
            done = subprocess.run([pnpm, "install", "--frozen-lockfile", "--prod"], cwd=dest, env=env,
                                  capture_output=True, text=True, timeout=1200)
        except (OSError, subprocess.TimeoutExpired) as error:
            return "Tito couldn't install the agent with pnpm: {}".format(error)
        if done.returncode != 0:
            last = (done.stderr or done.stdout).strip().splitlines()
            log("pnpm install failed: {}".format(" | ".join(last[-6:])))
            return "Tito couldn't install the agent with pnpm: {}".format(last[-1] if last else "it failed")
        with open(stamp, "w") as f:
            f.write(fingerprint(provider, sources))
        log("{} adapter installed".format(provider))
        return None
