<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/logo-dark.png">
    <img src="docs/brand/logo-light.png" alt="Pier" width="360">
  </picture>
</h1>

<p align="center"><strong>A control panel for your Claude Code agents, and your Mac's vitals, in the notch.</strong></p>

Pier is a small native macOS app that lives in the MacBook notch. Nothing shows until an agent
needs you or you move the pointer to the notch; then a panel drops out of it with every Claude
Code agent on your Mac, what each is doing, and any permission request waiting on you, which you
can allow or deny right there. A second tab shows system stats, storage cleanup, and music.

Think of it as [ClaudeBar](https://github.com/TouchMyBar/claudebar) for Macs with a notch
instead of a Touch Bar.

<p align="center">
  <img src="docs/screenshots/notch-open.png" alt="Pier open below the MacBook notch" width="820">
</p>

## Features

### Agents

- **Every agent at a glance.** Each Claude Code session on your Mac gets a row: its project, what
  it's doing right now ("Editing AppModel.swift", "npm test"), how long the turn has run, its
  model, and how full its context is. Click a row for your last prompt and Claude's last reply.
- **Allow or deny from the notch.** When an agent asks for permission, the panel drops open with
  the full command, file, or address. Choose **Allow**, **Always Allow** (adds the rule Claude
  Code suggests), or **Deny**, and the agent carries on. It doesn't matter which terminal or
  Space the agent is in. **Answer in Terminal** hands the question back.
- **Beside the closed notch.** A turning sparkle and a timer while agents work, a raised hand
  when one needs you, and "+2" for the others. A sound when a long task finishes.
- **Talk to an agent.** Message any agent from its row, or send a quick command like
  `/code-review`, `/simplify`, or `/compact`. **Interrupt** stops it mid-turn, like Escape.
- **Jump to its terminal.** Brings up the exact Terminal or iTerm tab the agent runs in, or the
  app it runs in otherwise.
- **Start an agent.** **New Agent** opens Terminal or iTerm in a recent project or a folder you
  pick, with `claude` running.
- **⌃⌥A** opens or closes the Agents tab from anywhere.

### Home

- **System.** CPU, GPU, memory, and CPU die temperature gauges, a 2-minute CPU history, free
  memory, swap, network speed, and battery. Pin any reading beside the notch.
- **Storage cleanup.** Scans caches, logs, Xcode DerivedData, the npm cache, old installers in
  Downloads, and the Trash. Nothing is removed until you review the list and press **Clean**.
- **Now Playing.** Artwork, progress, and playback controls for Apple Music and Spotify.
- **Keep Awake**, so long agent runs aren't cut short by sleep.

## Requirements

- macOS 26 (Tahoe) or later
- Xcode 26 or later, to build it
- Apple silicon for the CPU temperature reading. Everything else works on any Mac that runs
  macOS 26.

## Install

Pier isn't on the App Store, so you build it from source. It takes about a minute.

```bash
git clone https://github.com/MarwanF611/pier.git
cd pier
./build.sh --install
```

That builds `Pier.app`, copies it to `/Applications`, and launches it. Move the pointer to the
notch to open it.

To start Pier automatically when you log in, choose **Open at Login** from Pier's **…** menu,
or run:

```bash
/Applications/Pier.app/Contents/MacOS/Pier --open-at-login
```

To build without installing, run `./build.sh`; the app lands in `build/Pier.app`.

### Connecting Claude Code

Open the **Agents** tab and press **Connect Claude Code**. That adds Pier's hooks to
`~/.claude/settings.json` next to any you already have, and keeps a copy of the file as it was
(`settings.json.before-pier`). Agents already running show up after your next message to them.
**Disconnect** removes the hooks again.

When Pier isn't running the hooks exit straight away, so Claude Code behaves as if they weren't
there. A permission request waits in the notch for up to 10 minutes; after that, or if you choose
**Answer in Terminal**, the terminal asks as usual.

### Permissions

macOS asks for these the first time a feature needs them:

| Permission | When | Why |
| --- | --- | --- |
| Automation: Terminal, iTerm | First time you jump to an agent or start one | To bring up the agent's tab, or open a new one |
| Accessibility | First message or quick command to an agent | To type it into the agent's terminal |
| Automation: Music, Spotify | Something is playing | To show the track and control playback |

Allowing and denying permission requests needs none of these. If you decline one, that feature
turns off and the others keep working. Because a locally built app is signed ad hoc, macOS may
ask again after you rebuild.

## Using Pier

| To | Do this |
| --- | --- |
| Open the panel | Hover the notch, or **⌃⌥A** for the Agents tab |
| Allow or deny a request | Use the buttons on its card |
| See an agent's last prompt and reply | Click its row |
| Message an agent | Click its row, type, press Return |
| Jump to an agent's terminal | Hover its row and click the arrow |
| Start an agent | **New Agent** in the Agents tab or the menu bar |
| Keep the panel open | Click the pin in the panel's header |
| Show a reading beside the notch | Hover a gauge and click its pin |
| Hide or quit Pier | The icon in the menu bar |

## Privacy

Pier runs entirely on your Mac. It has no account, analytics, or telemetry, and it makes one
kind of network request: downloading the cover art Spotify reports for the current track. Agent
events travel from Claude Code to Pier over a Unix socket in
`~/Library/Application Support/Pier` that only your user can open. Pier reads each session's
transcript only to show its model and token counts, and keeps nothing once the session ends.

## How it works

Pier is SwiftUI on an `NSPanel` that floats above other windows without taking focus. A timer
checks the pointer position so the panel can open from the notch while letting clicks pass
through everywhere else.

Claude Code runs Pier's own binary as a hook (`Pier --claude-hook`) for each event. That process
finds the `claude` process above it, and so the terminal tab, then passes the event to the
running Pier over the socket. For a `PermissionRequest` it waits on the socket for your answer
and prints it back to Claude Code as the hook's decision.

| Feature | Source |
| --- | --- |
| Agent status | Claude Code hooks: SessionStart, UserPromptSubmit, Pre/PostToolUse, Notification, Stop, SessionEnd |
| Allow and deny | The `PermissionRequest` hook's `decision` output |
| Model and context | The session's transcript, read incrementally |
| Jumping to a tab | AppleScript to Terminal and iTerm, matched by the session's TTY |
| Messages and quick commands | Keystrokes, sent only once the agent's terminal is in front |
| CPU and memory | Mach host statistics (`host_processor_info`, `host_statistics64`) |
| GPU | `IOAccelerator` performance statistics in the I/O Registry |
| CPU temperature | Apple silicon die sensors via the IOHID event system, in a small C target |
| Music | AppleScript to Music and Spotify, only when they're already running |
| Notch geometry | `NSScreen.safeAreaInsets` and `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` |

```
Sources/CSensors/              C shim over the IOHID temperature sensors
Sources/Pier/App/              entry point, menu bar item, panel controller
Sources/Pier/Models/           app and dock state
Sources/Pier/Services/Claude/  hooks, socket, sessions, transcripts, terminal control
Sources/Pier/Services/         system stats, music, cleanup, keep awake, hot key
Sources/Pier/Views/            SwiftUI views, including the notch shape
```

`Pier --sensors` prints every temperature sensor your Mac exposes, which helps when adding
support for a new chip.

## Brand

The mark is a pier seen from above: a deck running from the shore into the water, which is
also the shape of the notch Pier lives in. The lantern at its tip doubles as the camera.

| Asset | File |
| --- | --- |
| App icon (Icon Composer, Liquid Glass) | [`Resources/AppIcon.icon`](Resources/AppIcon.icon) |
| Icon, flat | [`pier-icon.svg`](docs/brand/pier-icon.svg), [`pier-icon.png`](docs/brand/pier-icon.png) |
| Menu bar glyph | [`pier-menubar.svg`](docs/brand/pier-menubar.svg) |
| Logo | [`logo-light.png`](docs/brand/logo-light.png), [`logo-dark.png`](docs/brand/logo-dark.png) |
| Social images | [`social-preview.png`](docs/brand/social-preview.png) (1280×640), [`linkedin.png`](docs/brand/linkedin.png) (1200×627 @2x) |

Every asset comes from one script: `swift scripts/brand/make-brand.swift`.

## Contributing

Issues and pull requests are welcome. Run `./build.sh` before opening a pull request.

## License

[MIT](LICENSE) © 2026 Marwan Fikri
