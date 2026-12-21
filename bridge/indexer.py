"""Keeps private copies of the workspace's repos at dev, and an index of what they hold.

Private copies live in ~/.tito/repos/<name>. They are cloned once from your local folder
(fast, objects are hard-linked), then pointed at GitHub and fetched from there. Nothing is
ever run inside your own clones, so your branches and working files are never touched.
"""
import datetime
import json
import os
import re
import subprocess

import prompts

GITHUB = re.compile(r"(?:https://github\.com/|git@github\.com:)([^/]+/[^/]+?)(?:\.git)?/?$")


def slug_from_url(url):
    match = GITHUB.match(url.strip())
    return match.group(1) if match else None


def group_clones(found):
    """[(folder, slug)] -> {slug: source folder}. One source per repo, picked predictably:
    a folder named exactly like the repo, else the first by path."""
    by_slug = {}
    for folder, slug in found:
        by_slug.setdefault(slug, []).append(folder)
    picked = {}
    for slug, folders in by_slug.items():
        name = slug.split("/")[1]
        exact = [f for f in folders if os.path.basename(f) == name]
        picked[slug] = sorted(exact or folders)[0]
    return picked


def needs_index(name, sha, state, entries, force):
    """A repo is re-indexed when its branch moved, when it has no entry yet, or on Refresh now."""
    return force or name not in entries or state.get(name, {}).get("sha") != sha


def with_commit(entry, sha, branch, date, subject):
    """A copy of the entry that records which commit its notes describe."""
    out = dict(entry)
    out.update({"sha": sha, "branch": branch, "commitDate": date, "commitSubject": subject})
    return out


def missing_commit(entry):
    return not entry.get("sha") or not entry.get("commitDate")


def select(repos, only):
    """All repos, or just the one named (Refresh now on a single repo)."""
    if not only:
        return repos
    return {slug: src for slug, src in repos.items() if slug.split("/")[1] == only}


# Git runs programs named in its config: fsmonitor on every status or checkout, hooks on some
# commands. The helper runs git outside the sandbox, so these are switched off for every call
# (security audit, 3 Dec). Your global config still applies: fetching private repos needs its
# credential helper.
NO_PROGRAMS = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"]


def git(*args, cwd=None, check=True):
    done = subprocess.run(["git", *NO_PROGRAMS, *args], cwd=cwd, capture_output=True, text=True)
    if check and done.returncode != 0:
        raise RuntimeError("git {} failed: {}".format(" ".join(args), done.stderr.strip()[:300]))
    return done.stdout.strip()


def repos_from_copies(found):
    """[(copy folder, origin URL)] -> {slug: copy folder}, GitHub repos only."""
    repos = {}
    for folder, url in found:
        slug = slug_from_url(url)
        if slug:
            repos[slug] = folder
    return repos


def folder_access(workspace):
    """Whether the helper may read the repos folder, for Tito's setup (7 Dec): "ok", "blocked"
    (macOS refused, e.g. a folder in Documents the user hasn't allowed Tito into), or
    "missing". Reading it is also what makes macOS ask the user, the first time."""
    if not workspace:  # no approved folder yet (workspace.py)
        return "missing"
    try:
        os.listdir(workspace)
        return "ok"
    except PermissionError:
        return "blocked"
    except OSError:
        return "missing"


def discover_or_fallback(discover_workspace, discover_copies):
    """The workspace's repos, or, when macOS refuses the workspace (a background helper gets
    no access to ~/Documents), the repos the private copies already cover. Returns
    (repos, note); the note says why the fallback was used."""
    try:
        return discover_workspace(), None
    except PermissionError:
        repos = discover_copies()
        return repos, ("no access to the repos folder from the background; using the {} repos "
                       "already copied (new repos are picked up when the helper runs from Terminal)").format(len(repos))


def candidate_folders(workspace):
    """Git folders in the repos folder and one level down (5 Dec): ~/code/api, and
    ~/code/work/api too. A repo's own subfolders aren't searched, nor hidden folders.
    The app's setup counts by the same rules (TitoCore RepoScan), so both agree."""
    out = []
    for entry in sorted(os.listdir(workspace)):
        folder = os.path.join(workspace, entry)
        if entry.startswith(".") or not os.path.isdir(folder):
            continue
        if os.path.exists(os.path.join(folder, ".git")):
            out.append(folder)
            continue
        try:
            children = sorted(os.listdir(folder))
        except OSError:
            continue
        for child in children:
            inner = os.path.join(folder, child)
            if not child.startswith(".") and os.path.isdir(inner) and os.path.exists(os.path.join(inner, ".git")):
                out.append(inner)
    return out


def discover(workspace):
    if not workspace:  # no approved folder yet: discover_or_fallback uses the copies
        raise PermissionError("no approved repos folder")
    found = []
    for folder in candidate_folders(workspace):
        url = git("remote", "get-url", "origin", cwd=folder, check=False)
        slug = slug_from_url(url) if url else None
        if slug:
            found.append((folder, slug))
    return group_clones(found)


class Indexer:
    def __init__(self, workspace, copies, index_dir, run_claude, log):
        self.workspace = workspace
        # The repos folder as last read: "ok", "blocked" or "missing" (folder_access).
        self.access = None
        self.copies = copies
        self.index_dir = index_dir
        self.run_claude = run_claude
        self.log = log
        self.progress = None
        # The repos the last refresh found, by name, and why the last skipped one wasn't indexed:
        # setup said "No GitHub repos found" when a repo was found but skipped because OpenRouter
        # had no model picked (clean-account test, 21 Dec).
        self.found = []
        self.skip_reason = None
        os.makedirs(os.path.join(index_dir, "repos"), exist_ok=True)
        os.makedirs(copies, exist_ok=True)

    # -- state files ------------------------------------------------------------

    def _read_json(self, name, default):
        try:
            with open(os.path.join(self.index_dir, name)) as f:
                return json.load(f)
        except (OSError, ValueError):
            return default

    def _write(self, name, text):
        path = os.path.join(self.index_dir, name)
        tmp = path + ".tmp"
        with open(tmp, "w") as f:
            f.write(text)
        os.replace(tmp, path)

    def entries(self):
        return self._read_json("index.json", [])

    def overview(self):
        try:
            with open(os.path.join(self.index_dir, "README.md")) as f:
                return f.read()
        except OSError:
            return ""

    # -- private copies -----------------------------------------------------------

    def ensure_copy(self, slug, source):
        name = slug.split("/")[1]
        path = os.path.join(self.copies, name)
        if not os.path.exists(os.path.join(path, ".git")):
            self.log("copying {} from {}".format(name, source))
            git("clone", "--quiet", "--no-checkout", source, path)
            git("remote", "set-url", "origin", "https://github.com/{}.git".format(slug), cwd=path)
        git("fetch", "--quiet", "--prune", "origin", cwd=path)
        branch = "dev" if git("rev-parse", "--verify", "-q", "origin/dev", cwd=path, check=False) else "main"
        sha = git("rev-parse", "origin/" + branch, cwd=path)
        git("checkout", "--quiet", "--force", "--detach", "origin/" + branch, cwd=path)
        return path, branch, sha

    def copies_known(self):
        found = []
        for name in sorted(os.listdir(self.copies)):
            path = os.path.join(self.copies, name)
            if os.path.isdir(os.path.join(path, ".git")):
                found.append((path, git("remote", "get-url", "origin", cwd=path, check=False)))
        return repos_from_copies(found)

    def commit_info(self, path, sha):
        """(ISO date, title) of a commit in a private copy."""
        out = git("show", "-s", "--format=%cI%n%s", sha, cwd=path)
        date, _, subject = out.partition("\n")
        return date.strip(), subject.strip()

    def merged_prs(self, slug, branch):
        done = subprocess.run(
            ["gh", "pr", "list", "-R", slug, "--state", "merged", "--base", branch, "--limit", "40",
             "--json", "number,title,mergedAt,url,body"],
            capture_output=True, text=True,
        )
        if done.returncode != 0:
            self.log("gh failed for {}: {}".format(slug, done.stderr.strip()[:200]))
            return []
        return json.loads(done.stdout or "[]")

    # -- the index ------------------------------------------------------------------

    def refresh(self, only=None, force=False, on_fetched=None):
        """Fetch the repos (all, or `only` one) and rewrite the entries of those whose branch
        moved, or all of them with `force`. Returns True if anything changed. `on_fetched` is
        called once every copy is up to date, before any re-indexing (a Check waits only for that)."""
        self.access = folder_access(self.workspace)
        all_repos, note = discover_or_fallback(lambda: discover(self.workspace), self.copies_known)
        if note:
            self.log(note)
        repos = select(all_repos, only)
        if only is None:
            self.found = sorted(slug.split("/")[1] for slug in all_repos)
            self.skip_reason = None
        state = self._read_json("state.json", {})
        entries = {e["name"]: e for e in self._read_json("index.json", [])}
        changed = False

        # First bring every private copy up to date (quick), so questions asked during a
        # long first build can already read all the code; then index whatever moved.
        heads = {}
        for number, (slug, source) in enumerate(sorted(repos.items()), start=1):
            self.progress = "fetching {}/{}".format(number, len(repos))
            try:
                heads[slug] = self.ensure_copy(slug, source)
            except Exception as error:
                self.log("couldn't update {}: {}".format(slug, error))
        if on_fetched:
            on_fetched()

        for number, slug in enumerate(sorted(heads), start=1):
            name = slug.split("/")[1]
            self.progress = "{}/{}".format(number, len(heads))
            try:
                path, branch, sha = heads[slug]
                if not needs_index(name, sha, state, entries, force):
                    continue
                self.log("indexing {} at {} {}".format(name, branch, sha[:8]))
                previous_path = os.path.join(self.index_dir, "repos", name + ".md")
                previous = open(previous_path).read() if os.path.exists(previous_path) else ""
                prompt = prompts.index_prompt(name, slug, branch, sha, self.merged_prs(slug, branch), previous)
                markdown, meta = prompts.parse_index_output(self.run_claude(prompt, cwd=path, purpose="index"))
                if not prompts.entry_is_complete(markdown, meta):
                    self.log("skipped {}: the reply wasn't a complete entry; keeping the old one, retrying next refresh".format(name))
                    self.skip_reason = "the agent's reply wasn't complete; Tito tries again at the next refresh"
                    continue
                self._write(os.path.join("repos", name + ".md"), markdown + "\n")
                date, subject = self.commit_info(path, sha)
                entries[name] = with_commit({
                    "name": name, "slug": slug, "aliases": meta["aliases"], "oneLine": meta["oneLine"],
                    "updatedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                }, sha, branch, date, subject)
                state[name] = {"sha": sha, "branch": branch}
                self._write("index.json", json.dumps(sorted(entries.values(), key=lambda e: e["name"]), indent=2))
                self._write("state.json", json.dumps(state, indent=2))
                changed = True
            except Exception as error:  # one bad repo must not stop the rest
                self.log("skipped {}: {}".format(name, error))
                self.skip_reason = str(error)[:300]

        # Entries written before commits were recorded: fill in the commit their notes
        # describe, from git (no re-indexing, no Claude time).
        filled = False
        for name, entry in list(entries.items()):
            info = state.get(name, {})
            path = os.path.join(self.copies, name)
            if missing_commit(entry) and info.get("sha") and os.path.isdir(path):
                try:
                    date, subject = self.commit_info(path, info["sha"])
                    entries[name] = with_commit(entry, info["sha"], info.get("branch", "dev"), date, subject)
                    filled = True
                except Exception as error:
                    self.log("couldn't read the commit for {}: {}".format(name, error))
        if filled:
            self._write("index.json", json.dumps(sorted(entries.values(), key=lambda e: e["name"]), indent=2))

        if changed or not self.overview():
            self.write_overview(sorted(entries.values(), key=lambda e: e["name"]))
        self.progress = None
        return changed

    def write_overview(self, entries):
        rows = ["| Repo | Also called | What it is |", "| --- | --- | --- |"]
        for e in entries:
            rows.append("| [{n}](repos/{n}.md) | {a} | {o} |".format(
                n=e["name"], a=", ".join(e.get("aliases", [])), o=e.get("oneLine", "")))
        connections = ""
        if entries:
            try:
                connections = self.run_claude(prompts.overview_prompt(entries), cwd=self.copies, purpose="overview")
            except Exception as error:
                self.log("overview failed: {}".format(error))
        self._write("README.md", "# Repo index\n\n" + "\n".join(rows) + "\n\n" + connections.strip() + "\n")
