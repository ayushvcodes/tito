"""What the bridge asks Claude, and how it reads the replies. No I/O here."""
import json
import re

ASK_TASKS = {
    "explain": (
        "Explain what the selected lines refer to in our systems: which repos, which parts of them, "
        "and how those parts fit together. Point out the architecture involved (what calls what, "
        "where data lives). Name the files that matter."
    ),
    "check": (
        "Check each claim in the selected lines against the code on dev. For each claim write one bullet "
        "starting with **Matches**, **Doesn't match** or **Can't tell**, then the evidence: a file path, "
        "a commit, or a merged pull request. Never guess; if the code doesn't settle it, say Can't tell."
    ),
    "ask": "Answer the user's question about the selected lines: {question}",
}

ASK_TEMPLATE = """You are Tito, a quiet assistant for one engineer during a live meeting.
They selected some lines from the meeting and want an answer within seconds, so be quick:
read at most six files, and stop when you have enough.

This is an automated, read-only run. Nobody can reply to you: never ask a question back or
wait for approval. Answer now with what you can see, and say what you couldn't check.

The current folder holds one folder per repo, each checked out at its dev branch
(main where a repo has no dev). Here is the index of those repos:

{overview}

The transcript comes from automatic speech-to-text, so names may be misheard:
for example "post gress" is Postgres; use the repo names and aliases in the index above to read them.
"Room" is this Mac's microphone (the engineer, and anyone in the room); "Call" is audio the Mac plays (people on the video call).

Selected lines:
{selected}

Around them in the meeting:
{context}
{pipeline}
Task: {task}

Start with one plain line, not a bullet, of at most 12 words: the answer at a glance.
For a Check, begin that line with the overall verdict: Matches, Doesn't match, Partly matches
or Can't tell. Then at most five short Markdown bullets, under 120 words in all, plain language.
For git history in a repo, the only command available is `tito-git -C <repo> log|show|diff|blame ...`
(read-only). Cite sources as `repo/path/to/file` (add `:line` for a line) or `repo@commit`. Don't repeat the question."""

NOTES_TEMPLATE = """You are Tito. Write the notes for a meeting the person using Tito just had, from its
transcript below. They read them right after the meeting, share them with the team, and use
them to remember what they promised, so make them complete, specific and true to what was said.

This is an automated run. Nobody can reply to you: never ask a question back. Don't read any
files or run any commands: everything you need is in the transcript. Don't invent anything that
wasn't said.

Who is who:
- "Room" is this Mac's microphone: the person using Tito. Call them "you".
- "Call" is everyone else on the video call. Name a person when the transcript makes it clear who
  spoke or who something is for (they're addressed by name, introduce themselves, or are named as
  the owner). Otherwise say "someone on the call". Never write "Call" or "Room" in the notes.
- Names of people they work with: {names}
  Use them only to fix spelling. When a name heard sounds like one of them but isn't a real
  name (for example "Pre ya" for Priya), write the known one. A name heard clearly that's simply
  different from the list (for example Dana, when the list has Dina) is a different person: keep
  it as heard. List every name you changed under "Names to check".

The transcript comes from automatic speech-to-text, so words are often misheard. Use the names
above and the repo names and aliases in the index below to read them. Where a name or term still
looks misheard, write it as heard and list it under "Names to check".

Index of our repos:
{overview}

Meeting: {title}

Transcript, one turn per line, with the time it started:
{transcript}

Write the notes in about {length} words, in this order. Each part starts with its name in bold
on a line of its own; leave out a part that has nothing in it.
**Who was there**
The people heard or named, with their role where it's clear, and you.
**Overall**
One or two sentences: what the meeting was about and where it ended up.
Then one bold heading of your own for each topic, in the order it came up (for example
**Search: what was fixed** or **Release checklist**), with bullets on what was shown,
fixed, found, proposed or decided, and who said what when it matters.
**Decisions**
One bullet per decision that was made.
**Action items**
One bullet each, in the form "**Owner:** what, by when (if said)". Use "you" for the person
using Tito, and "Unassigned" when no owner was said.
**Open questions**
One bullet per question left unanswered.
**Names to check**
Names and terms that look misheard, as heard, with what they might be.

Bullets start with "- ", one level only: no sub-bullets, tables or other headings. Plain words,
short bullets."""

INDEX_TEMPLATE = """Write the index entry for the repo in the current folder ({slug}), checked out at
{branch} (commit {sha}). The entry is read by an engineer and by an assistant that answers
questions during meetings, so make it accurate, specific and short.

This is an automated, read-only run. Nobody can reply to you: never ask for permission or a
decision, and don't describe the entry instead of writing it. Write the whole entry now. Where
something is your inference rather than something you saw, say "(inferred)" next to it.

Use exactly these sections:

# {name}

## What people call it
Short forms and nicknames people would say out loud in a meeting, and product names it powers.
Only names that point at this repo and no other: not "the app", "the platform" or a plain
English word.

## What it holds
3 to 6 sentences: its purpose, who uses it, its main features.

## Architecture
Its main parts and what calls what; the key folders; the tech stack; which of our other repos
or outside services it talks to, and how (HTTP API, MCP, database, queue).

## Last 20 key decisions
Pick the 20 most significant decisions from the merged pull requests below and the git history,
newest first. One bullet each: "**#number** (YYYY-MM-DD) what changed, and why it mattered", in
plain words. Skip routine dependency bumps and typo fixes.

{previous}

Merged pull requests into {branch}, newest first (title, date, description start):
{prs}

Read the README, docs, package manifests and folder structure. For history, use `tito-git log`
(the only command available: tito-git log, show, diff and blame, all read-only).
Don't invent anything you can't see in the repo or the pull requests.

End with a fenced json block, exactly like this and nothing after it:
```json
{{"aliases": ["short form", "nickname"], "oneLine": "One sentence on what this repo is."}}
```"""

OVERVIEW_TEMPLATE = """Below are short descriptions of our repos. Write a section titled
"## How they connect": 8 to 15 bullets on which repos call which, through what (HTTP API, MCP,
shared database, queue, imports), and which repos make up each product. Plain language, no
guessing beyond what the descriptions say.

{entries}"""


def notes_length(words):
    """About one word of notes for every five or six said, from 150 to 1,200, in round fifties:
    a 300-word cap squeezed a 7,600-word meeting into 280 words (10 Dec)."""
    return max(150, min(1200, int(round(words / 5.5 / 50.0)) * 50))


def ask_prompt(request, overview, pipeline=""):
    kind = request.get("kind", "explain")
    if kind == "notes":
        transcript = request.get("selected") or "(nothing was said)"
        return NOTES_TEMPLATE.format(
            overview=overview.strip() or "(The index is still being built.)",
            title=request.get("context") or "(untitled)",
            transcript=transcript,
            names=request.get("names") or "(none known)",
            length=notes_length(len(transcript.split())),
        )
    task = ASK_TASKS.get(kind, ASK_TASKS["explain"]).format(question=request.get("question") or "")
    return ASK_TEMPLATE.format(
        overview=overview.strip() or "(The index is still being built.)",
        selected=request.get("selected") or "(nothing selected)",
        context=request.get("context") or "(none)",
        pipeline=("\nPull requests open now, and merged or closed recently, across the repos (newest first). "
                  "Use them to say what's in progress, what just landed and what was dropped:\n" + pipeline + "\n")
                 if pipeline.strip() else "",
        task=task,
    )


def index_prompt(name, slug, branch, sha, prs, previous):
    if previous:
        previous_text = (
            "The previous version of this entry is below. Keep what is still true, update what changed, "
            "and refresh the decisions list with anything newer.\n\n<previous>\n" + previous.strip() + "\n</previous>"
        )
    else:
        previous_text = ""
    lines = []
    for pr in prs:
        body = " ".join((pr.get("body") or "").split())[:400]
        lines.append("- #{n} ({d}) {t} :: {b}".format(
            n=pr.get("number"), d=(pr.get("mergedAt") or "")[:10], t=pr.get("title", ""), b=body))
    return INDEX_TEMPLATE.format(
        name=name, slug=slug, branch=branch, sha=sha[:10],
        previous=previous_text, prs="\n".join(lines) or "(none found)",
    )


def overview_prompt(entries):
    text = "\n".join("- {name}: {one} (also called: {aliases})".format(
        name=e["name"], one=e.get("oneLine", ""), aliases=", ".join(e.get("aliases", []))) for e in entries)
    return OVERVIEW_TEMPLATE.format(entries=text)


JSON_BLOCK = re.compile(r"```json\s*(\{.*?\})\s*```", re.DOTALL)


def parse_index_output(text):
    """Split Claude's index entry into (markdown, {"aliases": [...], "oneLine": "..."})."""
    blocks = list(JSON_BLOCK.finditer(text))
    if not blocks:
        return text.strip(), {"aliases": [], "oneLine": ""}
    last = blocks[-1]
    try:
        meta = json.loads(last.group(1))
    except ValueError:
        meta = {}
    markdown = (text[: last.start()] + text[last.end():]).strip()
    return markdown, {
        "aliases": [a for a in meta.get("aliases", []) if isinstance(a, str)],
        "oneLine": meta.get("oneLine", "") if isinstance(meta.get("oneLine", ""), str) else "",
    }


REQUIRED_SECTIONS = ("## What people call it", "## What it holds", "## Architecture", "## Last 20 key decisions")


def entry_is_complete(markdown, meta):
    """An entry is kept only if it has every section and a one-line summary. Anything else
    (an agent asking a question, a cut-off reply) leaves the previous entry in place."""
    return all(section in markdown for section in REQUIRED_SECTIONS) and bool(meta.get("oneLine", "").strip())


SIGN_IN_HINTS = ("/login", "api key", "oauth", "not logged in", "unauthorized", "authentication")


def classify_failure(message):
    """"signedOut" when Claude Code needs signing in again, else "error"."""
    text = (message or "").lower()
    return "signedOut" if any(hint in text for hint in SIGN_IN_HINTS) else "error"


def result_text(raw):
    """Read the answer out of `claude -p --output-format json` output."""
    data = json.loads(raw)
    if data.get("is_error") or data.get("subtype") not in (None, "success"):
        raise RuntimeError("Claude stopped: {}".format(data.get("result") or data.get("subtype")))
    return data.get("result", "")
