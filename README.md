<div align="center">

# Haskap

**A Mac agent that operates your apps from typed or spoken requests, using models that run on your Mac.**

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-lightgrey)
![Swift 6.0+](https://img.shields.io/badge/Swift-6.0%2B-orange)

[Install](#install) · [Usage](#usage) · [Configuration](#configuration) · [Security](#security) · [Development](#development)

</div>

Haskap reads the controls on your screen through macOS Accessibility, and two local [Ollama](https://ollama.com) models choose one action at a time. Fixed rules check each action before it runs, and simple requests such as "open Safari" skip the models.

- Clicks, types, scrolls and presses keys in the app in front, or in other visible windows, the menu bar and the Dock.
- Listens while you hold the shortcut and turns speech into text on your Mac.
- Asks before clicking buttons with names such as Send, Delete or Buy.
- Pauses when you click or type in the app it is using.
- Stops after 25 actions or about 3 minutes if the task isn't finished.

## Install

```bash
git clone https://github.com/Aiden-Jun/haskap.git && cd haskap && ./scripts/build.sh
```

You need an Apple silicon Mac with macOS 26, Swift 6.0 or later (included with Apple's Command Line Tools) and [Ollama](https://ollama.com). The models were tested on an M4 with 16 GB of memory.

1. With Ollama running, download both models. The second is about 3.7 GB.

   ```bash
   ollama pull d3.1-nano
   ```

   ```bash
   ollama pull ahmadwaqar/holo-3.1:4b-q4
   ```

2. Open the app.

   ```bash
   open build/Haskap.app
   ```

3. Allow the permissions you want in the Setup window.

| Permission | Needed | What it allows |
|---|---|---|
| Accessibility | Yes | Reading windows, clicking and typing |
| Screen Recording | No | Recognizing unlabelled icons and pictures; reopen Haskap after allowing it |
| Microphone and speech | No | Spoken requests |

## Usage

Click the app you want to use, press <kbd>⌥ Space</kbd> and describe the task, for example "reply to Sam that Friday at noon works".

| Shortcut | What it does |
|---|---|
| Press <kbd>⌥ Space</kbd> | Opens the bar so you can type a request |
| Hold <kbd>⌥ Space</kbd> | Listens until you let go, then starts |
| Press <kbd>Esc</kbd> twice quickly | Stops the current task |

Stopping doesn't undo actions that have already run. If Haskap pauses, select **Resume** in the bar to continue.

## Configuration

Haskap has no settings file. To change a value below, edit the source and rebuild.

| Setting | Default | What it does |
|---|---|---|
| `Settings.decider` | `d3.1-nano` | Picks controls and checks proposed actions |
| `Settings.thinker` | `ahmadwaqar/holo-3.1:4b-q4` | Plans steps, writes text and reads pictures |
| `Settings.thinkerDigest` | Digest of the tested build | Blocks any other build of the thinker model |
| `Limits.actions` | `25` | Maximum actions per request |
| `Limits.seconds` | `180` | Time limit per request, in seconds |

`Settings` is in [`Ollama.swift`](Sources/HaskapCore/Ollama.swift) and `Limits` is in [`Models.swift`](Sources/HaskapCore/Models.swift). If you change the thinker, update its digest too.

Set the `HASKAP_TRACE` environment variable to print model timings to the terminal. It is off by default and never prints content.

## Security

> [!WARNING]
> Haskap can take an action you can't undo without asking first. Confirmation depends on English words in a button's name, so buttons in other languages and most keyboard shortcuts run without a prompt. Watch it work, and don't use it where a wrong click would be serious.

- **Save your work first.** Typing into a single-line field replaces what is there, and Haskap can close windows and tabs without asking.
- **Be careful with untrusted pages and messages.** Text on screen is sent to the models and could mislead them.
- **Don't rely on it to avoid every terminal.** It refuses to type in Terminal, iTerm2, Ghostty, Warp, kitty and Alacritty, but doesn't recognize others, such as those inside code editors.
- **Enter passwords and card details yourself.** Haskap is built to refuse them, but it recognizes fields by type and name and can miss one.
- **Know what stays local.** Models are reached only at `127.0.0.1:11434`, and audio and screenshots aren't saved. The apps Haskap operates can still send data online.

## Development

| Command | What it does |
|---|---|
| `./scripts/build.sh` | Builds and signs `build/Haskap.app` |
| `swift run haskap-check` | Checks the logic and safety rules |
| `swift run haskap-check --live` | Also tests the real models against a simulated Mail app |
| `swift run Haskap --selftest /tmp` | Operates its own test window and saves interface images to `/tmp`; needs Accessibility access |
| `swift run Haskap --status` | Shows whether models and permissions are ready |

macOS may ask for permissions again after each build. To avoid this, use Certificate Assistant in Keychain Access to create a Code Signing certificate named `Haskap Local`; the build script uses it automatically.

The design and measurements are in [`docs/superpowers/specs`](docs/superpowers/specs).
