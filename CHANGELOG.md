# Changelog

What changed in each release of Tito, newest first. A release PR adds its entry here and raises
the version in `Support/Info.plist` (see `docs/DEVELOPMENT.md`, "Releasing").

## 0.1.0 (21 December 2026)

The first public release.

- **Notes from every meeting, even on a headset.** Tito takes the call's audio straight from
  Zoom, Meet, Slack or your browser, not through the speakers, so headphones are fine. When the
  meeting ends, the Notes tab has who was there, a summary, a section per topic, the decisions,
  the action items with their owners, open questions, and names that may have been misheard.
  Copy them as rich text for Slack, or write them again after fixing the transcript. Notes are
  written by themselves with Claude through your subscription; with an API-key agent, press Write
  notes. Turn automatic notes off in Settings › Meetings.
- **Notes can't read your files.** The agent writing them runs in a sandbox that closes your
  home folder, in a new empty folder for each meeting, and Claude Code runs with no tools at all, so nothing said in
  a meeting can make it open your files or send anything.
- Transcribes your meetings on your Mac, both the room (your microphone) and the call, and
  keeps each one as a folder of plain files in `~/Documents/Tito`: the transcript, the notes and
  the audio.
- Explain, Check and Ask: questions about what was just said, answered from your own code by
  the agent you choose (Claude Code on your Claude plan, or Claude, Codex, OpenRouter, Gemini or
  Antigravity with your own API key), read-only, inside macOS's sandbox, and only in Tito's own
  copies of your repos, even when your home folder is a git repo. Answers need Tito's
  helper, installed once by double-clicking "Install Tito helper" (setup shows you where).
- Setup is a wizard with the screen to itself: four steps, each marked needed or optional and
  done or still to do, with one thing to do at a time. Leave it whenever you like; it opens
  where you left off. Your AI's needs each get their own check: for an API key, the key, Node.js,
  pnpm, the connector and a test answer, with a download or a command to copy for what's missing.
- Delete a line, a turn or any selection from a transcript, during the meeting or after, with
  Undo. Deleted lines stay deleted when the transcript is rebuilt or a trim is undone, and they
  go from the answers that quoted them and the notes written from them (write the notes again);
  the audio isn't changed.
- Deleting a meeting deletes everything Tito kept for it, including the requests its notes and
  questions left in the helper's folder.
- Uninstall Tito… in the Tito menu removes the helper and, if you choose, moves Tito's working
  files to the Bin. Deleting Tito also removes its helper within about two minutes.
- Signed with a Developer ID and notarized by Apple: it opens with a double-click.
