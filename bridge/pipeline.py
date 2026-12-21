"""The pull-request pipeline: what's open in each repo (work in progress), and what was merged
or closed without merging in a rolling window (default 14 days). Read from GitHub with `gh`;
no Claude time. Written to Pipeline/pipeline.json in the shared folder for the app, and
summarised into every question so answers know what's in flight."""
import datetime
import json
import subprocess

OPEN_FIELDS = "number,title,author,isDraft,reviewDecision,createdAt,updatedAt,baseRefName,headRefName,url"
DONE_FIELDS = "number,title,author,createdAt,updatedAt,mergedAt,closedAt,baseRefName,headRefName,url"


def stage(pr):
    """Where an open PR stands: draft, ready (for review), changes (requested) or approved."""
    if pr.get("isDraft"):
        return "draft"
    decision = pr.get("reviewDecision") or ""
    if decision == "APPROVED":
        return "approved"
    if decision == "CHANGES_REQUESTED":
        return "changes"
    return "ready"


def parse(iso):
    return datetime.datetime.fromisoformat(iso.replace("Z", "+00:00"))


def within(iso, now, days):
    return bool(iso) and parse(iso) >= now - datetime.timedelta(days=days)


def since(now, days):
    """The date GitHub's search should start from (it searches whole days)."""
    return (now - datetime.timedelta(days=days)).date().isoformat()


def record(repo, state, pr):
    author = pr.get("author") or {}
    return {
        "repo": repo, "number": pr.get("number"), "title": pr.get("title", ""), "state": state,
        "stage": stage(pr) if state == "open" else None,
        "author": author.get("login", "") if isinstance(author, dict) else "",
        # The GitHub display name ("Priya Shah"); Tito gives people's names to the speech engine.
        "authorName": (author.get("name") or "") if isinstance(author, dict) else "",
        "bot": bool(author.get("is_bot")) if isinstance(author, dict) else False,
        "base": pr.get("baseRefName", ""), "head": pr.get("headRefName", ""),
        "createdAt": pr.get("createdAt"), "updatedAt": pr.get("updatedAt"),
        "mergedAt": pr.get("mergedAt"), "closedAt": pr.get("closedAt"), "url": pr.get("url", ""),
    }


def summary(prs, limit=120):
    """A short text for the question prompt: open work first, then what landed or was dropped.
    Bot PRs (dependency bumps) are left out: they aren't anyone's work in flight."""
    prs = [p for p in prs if not p.get("bot")]
    lines = []
    for p in sorted((p for p in prs if p["state"] == "open"), key=lambda p: p.get("updatedAt") or "", reverse=True):
        lines.append("Open: {repo} #{number} ({stage}, into {base}) {title}".format(**p))
    for p in sorted((p for p in prs if p["state"] == "merged"), key=lambda p: p.get("mergedAt") or "", reverse=True):
        lines.append("Merged {d}: {repo} #{number} (into {base}) {title}".format(d=(p.get("mergedAt") or "")[:10], **p))
    for p in sorted((p for p in prs if p["state"] == "closed"), key=lambda p: p.get("closedAt") or "", reverse=True):
        lines.append("Closed without merging {d}: {repo} #{number} {title}".format(d=(p.get("closedAt") or "")[:10], **p))
    if len(lines) > limit:
        lines = lines[:limit] + ["({} more not shown)".format(len(lines) - limit)]
    return "\n".join(lines)


def gh_list(slug, state, fields, search=None, limit=1000):
    # One repo merged 441 PRs in 14 days (seen 26 Nov), so the limit is well above that.
    command = ["gh", "pr", "list", "-R", slug, "--state", state, "--limit", str(limit), "--json", fields]
    if search:
        command += ["--search", search]
    done = subprocess.run(command, capture_output=True, text=True, timeout=60)
    if done.returncode != 0:
        raise RuntimeError("gh failed for {}: {}".format(slug, done.stderr.strip()[:200]))
    return json.loads(done.stdout or "[]")


def fetch(slugs, days, now, log, previous=None):
    """All repos' open PRs, and PRs merged or closed (unmerged) within the last `days`.
    A repo that fails (gh offline, signed out, timed out) keeps its PRs from `previous`, so one
    bad fetch doesn't empty the board (26 Nov review)."""
    prs = []
    start = since(now, days)
    for slug in sorted(slugs):
        repo = slug.split("/")[1]
        try:
            prs += [record(repo, "open", p) for p in gh_list(slug, "open", OPEN_FIELDS)]
            prs += [record(repo, "merged", p) for p in gh_list(slug, "merged", DONE_FIELDS, "merged:>=" + start)
                    if within(p.get("mergedAt"), now, days)]
            prs += [record(repo, "closed", p) for p in gh_list(slug, "closed", DONE_FIELDS, "closed:>={} is:unmerged".format(start))
                    if within(p.get("closedAt"), now, days)]
        except Exception as error:  # one repo failing must not hide the others
            kept = [p for p in (previous or []) if p.get("repo") == repo]
            prs = [p for p in prs if p.get("repo") != repo] + kept
            log("pipeline: skipped {}: {} (kept {} PRs from the last fetch)".format(repo, error, len(kept)))
    return prs
