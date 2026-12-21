# Security

## Reporting a vulnerability

Please don't open a public issue. Use GitHub's private reporting instead: on this repo, open
**Security › Report a vulnerability**. You'll get a reply within a week, and a fix, or a plan for
one, before anything is made public.

Useful in a report: what an attacker needs to start with (for example, the ability to open a
pull request on a repo you've added to Tito, or to speak in a meeting you transcribe), what they
can then do, and the steps to see it on a test account.

## How Tito is meant to be safe

- **The Tito app can't go online.** It's sandboxed without network permission; macOS blocks every
  connection it tries.
- **Transcription stays on your Mac**, using Apple's on-device speech model.
- **The AI agent is read-only.** It runs inside a macOS sandbox that denies writes outside its
  own folders, and its only command is `tito-git` (history inside Tito's copies of your repos).
  Tito refuses every permission an agent asks for.
- **API keys** live in the macOS Keychain, and each agent sees only its own.
- **Agents are installed from pinned, hashed lockfiles** with pnpm, with install scripts blocked.
- **The repos folder** is read only after you allow it in the helper's own dialog.

## Known limits

Text written by other people reaches the agent: what's said in a meeting, pull request titles and
bodies, and the code in your repos. Tito treats that as untrusted, but some limits remain:

- **The agent's sandbox allows the network** and reading most of your home folder, apart from
  Documents, Desktop, Downloads and iCloud Drive. An agent that runs a tool without asking Tito
  first could read a file such as an SSH key and send it out. Tito's own Claude setup has no
  network tool; whether other agents do depends on the agent.
- **Some agents read configuration from the repo** they're working in, so a commit to a repo you
  added could change how that agent behaves.
- **Notes send a whole meeting to the agent**, automatically when it ends (Settings › Meetings
  turns that off), so whatever was said reaches it, including anything that tries to steer it.
  Notes need no files, so they run locked down, enforced by macOS rather than by asking the agent:
  - every agent writing notes runs in a separate sandbox in which nothing in your home folder is
    readable except what the agent needs to start (its own sign-in or settings folder, its
    install, and Node.js if it lives in your home folder). Your SSH keys, repos, shell settings and
    other apps' data can't be opened, whatever the agent is told;
  - it works in an empty folder outside your home folder, and Tito shares no files with it;
  - Claude Code (through your subscription) also runs with no tools at all.

  What remains: the other agents (with an API key) still have their own tools, and their network
  is open, so one that obeyed the meeting could send the meeting's own text somewhere. It can't
  reach your files. Claude Code, with no tools, can't do either. So notes are written by
  themselves at the end of a meeting only with Claude Code; with an API-key agent, only when you
  press Write notes, so sending a meeting to it is always your choice.
- **Markdown export keeps the answer's links as written.** In the app, only links to your own
  repos on GitHub are clickable.
- **Tito's helper trusts the files the app writes** in `~/.tito/shared`. That only matters if the
  app itself were compromised.

These are being worked on. Reports that show one of them leading somewhere worse are welcome.
