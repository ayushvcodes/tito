"""Which repos folder the helper may read: only one you approved in the helper's own dialog.

Why (security review, 8 Dec): the app tells the helper which folder holds your repos through
Bridge/config.json, a file the sandboxed app writes. The helper runs outside the sandbox, may
read Documents once you allow it, and copies every GitHub repo it finds there. So anything that
took over the app could point it at another folder of yours. Now a new folder is used only after
you click Allow in a dialog the helper shows itself, which the app can't answer for you, and
approvals are kept in ~/.tito/helper-state.json, which the app can't write.

Two rules stop the obvious targets even before the dialog: the folder must be inside your home
folder, and not your home folder itself, ~/Library or a hidden folder.
"""
import json
import os
import subprocess
import threading
import time

# What the app shows on the "Your repos" line while a folder isn't approved.
WAITING = "waiting"        # the helper is asking you
REFUSED = "refused"        # you clicked Don't Allow, or didn't answer
NOT_ALLOWED = "notAllowed"  # breaks the rules above

DIALOG = '''on run argv
    tell me to activate
    set answer to display dialog ("Tito wants to look for git repos in " & item 1 of argv & ¬
        " and the folders one level down, and keep private copies of the GitHub ones to answer your questions.") ¬
        buttons {"Don't Allow", "Allow"} default button "Allow" with title "Tito" with icon caution giving up after 300
    if gave up of answer then return "gave up"
    return button returned of answer
end run'''


def rule_problem(path, home):
    """Why `path` can't be a repos folder, or None."""
    real, home = os.path.realpath(path), os.path.realpath(home)
    if real == home:
        return "your whole home folder"
    if not real.startswith(home + os.sep):
        return "outside your home folder"
    inside = os.path.relpath(real, home).split(os.sep)
    if inside[0] == "Library":
        return "inside ~/Library"
    if any(part.startswith(".") for part in inside):
        return "a hidden folder"
    return None


def ask_with_dialog(path):
    """True only when you click Allow."""
    try:
        done = subprocess.run(["/usr/bin/osascript", "-e", DIALOG, path], capture_output=True, text=True, timeout=330)
    except (OSError, subprocess.TimeoutExpired):
        return False
    return done.returncode == 0 and done.stdout.strip() == "Allow"


class Approvals:
    def __init__(self, state_path, home, log, ask=ask_with_dialog, on_approved=None):
        self.state_path, self.home, self.log = state_path, home, log
        self.ask, self.on_approved = ask, on_approved
        self.lock = threading.Lock()
        self.asking = None
        # Folders you refused, with when: asked again only once the app writes its settings again
        # (you chose the folder again), never in a loop.
        self.refused = {}
        self.state = self._read()

    def _read(self):
        try:
            with open(self.state_path) as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            return None  # never written: an install from before 8 Dec

    def _write(self):
        os.makedirs(os.path.dirname(self.state_path), exist_ok=True)
        tmp = self.state_path + ".tmp"
        with open(tmp, "w") as f:
            json.dump(self.state, f, indent=1)
        os.replace(tmp, self.state_path)

    def approved(self):
        return (self.state or {}).get("workspace")

    def resolve(self, requested, settings_written=0.0):
        """(folder to read, state for the app). The folder is the requested one once approved;
        until then the last approved one, or None (the helper then uses its existing copies)."""
        real = os.path.realpath(requested)
        with self.lock:
            if self.state is None:
                # First run with this code: keep the folder you already chose, without a dialog.
                self.state = {}
                if rule_problem(real, self.home) is None:
                    self.state["workspace"] = real
                    self.log("kept your repos folder {} (chosen before approvals existed)".format(real))
                self._write()
            if real == self.approved():
                return real, None
            if rule_problem(real, self.home):
                return self.approved(), NOT_ALLOWED
            refused_at = self.refused.get(real)
            if refused_at is not None and settings_written <= refused_at:
                return self.approved(), REFUSED
            if self.asking is None:
                self.asking = real
                threading.Thread(target=self._ask, args=(real,), daemon=True).start()
            return self.approved(), WAITING if self.asking == real else REFUSED

    def _ask(self, real):
        self.log("asking you whether Tito may read repos in {}".format(real))
        allowed = self.ask(real)
        with self.lock:
            self.asking = None
            if allowed:
                self.state["workspace"] = real
                self.refused.pop(real, None)
                self._write()
            else:
                self.refused[real] = time.time()
        self.log("you {} {}".format("allowed" if allowed else "didn't allow", real))
        if allowed and self.on_approved:
            self.on_approved()
