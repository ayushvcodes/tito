<p align="center"><img src="docs/images/icon.png" width="128" height="128" alt="Tito's icon: an owl's eyes"></p>

# Tito

**Notes from every meeting, even on a headset.** Tito hears both sides of a call on your Mac,
your microphone and the call's own audio, so it works with headphones on. When the meeting ends
it writes the notes: the summary, decisions and action items. And during the meeting it answers
what a part of the conversation means for your code: which repos it touches, how they work, and
whether what was just said matches what's on `dev`.

Named after Tito Vilanova, Pep Guardiola's assistant at Barcelona: the quiet one on the bench
who read the game and told the manager what to change, in real time.

## Features

- **Notes from every meeting, even on a headset.** Tito takes the call's audio straight from
  Zoom, Meet, Slack or your browser, not through the speakers, so headphones and AirPods are
  fine. When the meeting ends, the Notes tab has a summary, the decisions, the action items,
  open questions, and the repos and pull requests that came up, ready to paste into Slack.
  Write them again after fixing the transcript, or any time from the Notes tab.
- **Transcribes on your Mac.** Your microphone and the call's audio become text as people
  speak, using Apple's on-device speech model. Nothing you say leaves the Mac for that.
- **Answers about your code, during the meeting.** Press a shortcut from any app to Explain,
  Check or Ask about the last 30 seconds. The answer names the repos, the files and the
  decisions behind them, with links to GitHub.
- **Stays out of screen shares.** The floating overlay is hidden from screen sharing, so you
  can read answers while presenting.
- **Knows your repos.** Tito keeps an index of the repos in your code folder: what each one
  holds, how it's built, its recent key decisions and the pull requests in flight.
- **Your agent, your account.** Answers come from your own Claude Code on your Claude plan, or
  from Claude, Codex, OpenRouter, Gemini or Antigravity with your own API key.
- **Every meeting, kept, and yours to use.** Past meetings are searchable, with their answers
  beside the transcript, and export to Markdown, plain text or PDF. Each one is also a plain
  folder in `~/Documents/Tito` (its transcript and notes as Markdown, and its audio), so your other tools,
  your own Claude sessions included, can read it.

## Install

1. Download the latest `Tito-<version>.dmg`.
2. Open it and drag **Tito** to **Applications**.
3. Open Tito.

Tito needs macOS 26 or later.

## Getting started

The first time it opens, Tito sets itself up in four steps. A bar across the top shows each
one as done or still to do, and whether it's needed:

1. **Microphone** (required for transcripts). Allow it, then speak: the Room meter moves.
2. **Call audio** (required for transcripts). Allow it, then play any video: the Call meter moves.
3. **Notes and answers** (required for notes). Apple's command-line tools, Tito's helper, and the
   agent that writes notes and answers. Each opens in turn with the one thing to do. For an API
   key, paste it: Tito keeps keys in your macOS Keychain.
4. **Your code** (optional). Choose the folder that holds your git repos, so answers can read
   your code. Tito looks in it and one level down. Its helper asks once, in its own window,
   whether it may read that folder: click **Allow**.

You can leave setup at any point. **Finish setting up** in the sidebar, or **Help › Set up Tito
again…**, opens it where you left off. Transcription works with the first two steps alone; notes
and answers need step 3, and these:

- **Apple's command-line tools.** Run `xcode-select --install` in Terminal if you don't have
  them. Setup tells you.
- **For Claude on your plan:** [Claude Code](https://claude.com/claude-code), signed in. Tito runs
  your own Claude Code, unmodified, so answers count toward your plan's usage.
- **For an API key:** [Node.js](https://nodejs.org) and [pnpm](https://pnpm.io/installation).
  Tito installs the agent you pick with them.

## In a meeting

| | Shortcut |
| --- | --- |
| Start or stop listening | ⌥⌘L |
| **Explain** the last 30 seconds: what it refers to, and how it's built | ⌥⌘E |
| **Check** the last 30 seconds against the code on `dev` | ⌥⌘K |
| **Ask** your own question about it | ⌥⌘A |
| Show the transcript in the overlay | ⌘2 |

Or select lines in the transcript and press **E**, **C** or **/**. Lines that mention a repo get
a chip: click it to explain that line. Every shortcut can be changed in Settings.

**Room** is your Mac's microphone: you, and anyone in the room. **Call** is what your Mac plays:
the people on Zoom or Meet. Wear headphones, or the microphone hears the call too.

## Privacy

- **The Tito app can't go online.** macOS blocks every connection it tries.
- **Transcription happens on your Mac.** Apple's on-device model; nothing is sent to Apple.
- **Questions you ask go to the agent you picked**, with the lines you asked about and the
  couple of minutes around them. The agent reads your code read-only, inside macOS's sandbox,
  and can't browse the web.
- **Meeting audio stays on your Mac for 30 days** by default, so you can replay a meeting or
  transcribe it again. Change it, or turn it off, in **Settings › Meetings**.
- **When a meeting ends, its whole transcript goes to Claude** (through your subscription) to
  write the notes, with no tools, so nothing said can make it read or send anything. Turn that off
  in **Settings › Meetings**. With an API-key agent, notes are written only when you press
  **Write notes**.
- **Meetings are plain files in `~/Documents/Tito`**, readable by other programs you run. Tito's
  own AI agent can't open them: it gets only what Tito sends it, the lines you ask about and,
  for notes, the transcript.
- **Deleting a meeting deletes it** from your Mac, along with its questions and answers.
- **You can delete part of a transcript:** select lines and press Delete, or right-click a line
  › Delete, during the meeting or after. The lines go from the transcript, its search and its
  folder in `~/Documents/Tito`, and stay gone if you transcribe the meeting again or undo a trim.
  An answer about a deleted line no longer quotes it, though the answer's own text is kept, and
  notes written from it are taken away until you write them again. The audio isn't changed, so it
  still has them.

## Questions

**Answers say the helper isn't running.** Open setup (**Help › Set up Tito again…**) and follow
the line that needs attention. If macOS won't start it in the background, double-click
**Install Tito helper** (setup shows you where).

**How do I remove Tito?** Choose **Uninstall Tito…** in the Tito menu, then drag Tito from
Applications to the Bin. It stops Tito's helper and, if you tick the box, moves Tito's working
files to the Bin (the `.tito` folder in your home folder: copies of your repos, the agents' files,
logs), so you can put them back.
Your meetings in `~/Documents/Tito` are kept. If you just drag Tito to the Bin, the helper
notices within two minutes and removes itself; the working files stay.

**Setup says pnpm or Node.js isn't installed.** Only API-key agents need them. For pnpm, press
**Copy command**, paste it in Terminal and press Return, then press **Check**. For Node.js,
press **Download Node.js**, open the installer, then press **Check**.

**Tito doesn't see my repos.** Tito looks in the folder you chose and one level down, for git
repos with a GitHub remote. If your repos are in Documents, Desktop or Downloads, macOS asks
whether Tito may read them: click **Allow**, or turn Tito on in **System Settings › Privacy &
Security › Files & Folders**.

## Developing

Building from source, how the app and its helper fit together, and the tests:
[`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md).
