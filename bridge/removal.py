"""Tito's helper removes itself: when Tito.app is deleted, and when you choose Uninstall Tito….
Nothing here deletes anything: files taken away are moved into ~/.tito, or with it to the Bin.

Why the helper does it: macOS doesn't let a sandboxed app register a background item that runs
outside the sandbox (tested 9 Dec with signed test apps: every sandboxed app was refused,
SMAppServiceErrorDomain 1, whatever its signature). So the helper is installed by "Install Tito
helper", as a file of its own in ~/Library/LaunchAgents that knows nothing about the app, and
dragging Tito to the Bin left it running and starting at every login (seen 9 Dec). Even an
SMAppService helper kept running after its app went to the Bin (tested 9 Dec). The sandboxed app
can't touch ~/Library/LaunchAgents or ~/.tito's contents; the helper, outside the sandbox, can.
"""
import datetime
import os
import plistlib
import subprocess
import time

LABEL = "dev.ayvy.Tito.helper.user"
# How often the helper looks for its app, and how many misses in a row mean it's gone. Two
# checks a minute apart, so replacing the app with a new build (moved aside, then copied in)
# doesn't remove the helper halfway through.
CHECK_EVERY = 60
MISSES_TO_REMOVE = 2


def agent_plist(home):
    return os.path.join(home, "Library", "LaunchAgents", LABEL + ".plist")


def app_present(app_bundle):
    return os.path.exists(os.path.join(app_bundle, "Contents", "Info.plist"))


def belongs_to(plist_path, app_bundle):
    """Whether the background-item file starts a program inside this copy of Tito. A file
    written for another copy (Tito installed again somewhere else) is left alone."""
    try:
        with open(plist_path, "rb") as f:
            args = plistlib.load(f).get("ProgramArguments") or []
    except (OSError, plistlib.InvalidFileException, ValueError, AttributeError):
        return False
    prefix = app_bundle.rstrip("/") + "/"
    return any(isinstance(a, str) and a.startswith(prefix) for a in args)


def stop_starting(home, app_bundle, log, now=None):
    """Takes away the background-item file, so macOS stops starting the helper. It's moved into
    ~/.tito, as the uninstaller does, so you can see what was there. Returns whether a file was
    taken away."""
    plist = agent_plist(home)
    if not os.path.exists(plist) or not belongs_to(plist, app_bundle):
        return False
    stamp = datetime.datetime.fromtimestamp(now or time.time()).strftime("%Y%m%d-%H%M%S")
    folder = os.path.join(home, ".tito")
    os.makedirs(folder, exist_ok=True)
    os.replace(plist, os.path.join(folder, "{}.removed-{}.plist".format(LABEL, stamp)))
    log("background item removed: macOS won't start Tito's helper again")
    return True


def bootout():
    """Stops this helper's background job. launchd ends Tito Helper, and Python follows it."""
    subprocess.run(["/bin/launchctl", "bootout", "gui/{}/{}".format(os.getuid(), LABEL)],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


def trash(path, app_bundle):
    """Moves path to the Bin with macOS's own call (FileManager.trashItem), through Tito Helper:
    Python has none. A link is moved itself, never what it points to."""
    helper = os.path.join(app_bundle, "Contents", "MacOS", "TitoHelper")
    try:
        done = subprocess.run([helper, "--trash", path], capture_output=True, text=True, timeout=300, check=False)
    except (OSError, subprocess.TimeoutExpired) as error:
        return False, str(error)
    return done.returncode == 0, (done.stdout or done.stderr).strip()


def move_working_files_to_bin(home, app_bundle, log, trash=trash):
    """Uninstall Tito…'s "also move working files to the Bin": all of ~/.tito (private repo
    copies, agent folders, adapters, logs, usage), to the Bin, so it can be put back. Never
    deleted: if the move fails, it stays where it is. Meetings in ~/Documents/Tito are never
    touched."""
    folder = os.path.join(home, ".tito")
    if not os.path.lexists(folder):
        return
    if not app_bundle:
        log("working files left in place, no Tito.app to move them with: {}".format(folder))
        return
    # Finder hides names starting with a dot, in the Bin too: as ".tito" you couldn't see it there
    # to put it back (9 Dec). So it goes to the Bin as "Tito working files".
    visible = os.path.join(home, "Tito working files")
    n = 2
    while os.path.lexists(visible):
        visible = os.path.join(home, "Tito working files {}".format(n))
        n += 1
    os.rename(folder, visible)
    moved, said = trash(visible, app_bundle)
    if moved:
        log("working files moved to the Bin: {}".format(said))
    else:
        os.rename(visible, folder)
        log("working files left in place, couldn't move them to the Bin ({}): {}".format(said, folder))


def uninstall(home, app_bundle, remove_data, log, close_agents=lambda: None, stop=bootout, exit=os._exit,
              trash=trash):
    """Uninstall Tito…: stop the agents, take away the background item (kept in ~/.tito, so it
    goes to the Bin with the rest if asked), move the working files to the Bin if asked, and stop."""
    log("uninstall asked{}".format(", with working files to the Bin" if remove_data else ""))
    close_agents()
    if app_bundle:
        stop_starting(home, app_bundle, log=log)
    if remove_data:
        move_working_files_to_bin(home, app_bundle, log, trash=trash)
    stop()
    exit(0)


def app_build(app_bundle):
    """Tito.app's build number (CFBundleVersion, the build time), or None if it can't be read."""
    try:
        with open(os.path.join(app_bundle, "Contents", "Info.plist"), "rb") as f:
            build = plistlib.load(f).get("CFBundleVersion")
    except (OSError, plistlib.InvalidFileException, ValueError, AttributeError):
        return None
    return build if isinstance(build, str) and build else None


def follow_app(home, app_bundle, log, sleep=time.sleep, stop=bootout, exit=os._exit,
               every=CHECK_EVERY, misses_needed=MISSES_TO_REMOVE):
    """Runs for as long as the helper does. When its Tito.app has gone (to the Bin, or deleted)
    for two checks in a row, the helper takes away its background item and stops. If the file
    belongs to another copy of Tito, only this helper stops; macOS then starts that copy's.

    When Tito.app is replaced by another build (an update dragged over the old one), the helper
    exits, and macOS starts it again from the new copy (its job is KeepAlive). A running helper
    kept the old version's code: the clean-account test of 21 Dec ran a new app against the
    previous helper, which didn't report what setup now shows. The new build must be seen on two
    checks in a row, so a copy still being written isn't started half-done."""
    misses = 0
    started = app_build(app_bundle)
    newer = None
    while True:
        present = app_present(app_bundle)
        misses = 0 if present else misses + 1
        if misses >= misses_needed:
            log("Tito.app is gone from {}: Tito's helper removes itself".format(app_bundle))
            if stop_starting(home, app_bundle, log=log):
                stop()
            exit(0)
            return
        build = app_build(app_bundle) if present else None
        if started and build and build != started:
            if build == newer:
                log("Tito was updated ({} to {}): the helper restarts to run the new version".format(started, build))
                exit(0)
                return
            newer = build
        else:
            newer = None
        sleep(every)
