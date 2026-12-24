# Haskap

A Mac agent that runs entirely on your Mac. Press ⌥Space and type, or hold it and talk.
Press Escape twice to stop. It asks before sending, deleting or buying anything.

It needs an Apple silicon Mac with macOS 26, and [Ollama](https://ollama.com) with two models:

```bash
ollama pull d3.1-nano
```

```bash
ollama pull ahmadwaqar/holo-3.1:4b-q4
```

## Build

```bash
./scripts/build.sh
```

This makes `build/Haskap.app`. macOS may ask for permissions again after each build. To avoid that,
create a code signing certificate named `Haskap Local` in Keychain Access
(Certificate Assistant, Create a Certificate, type Code Signing). The build uses it automatically.

## Check

| Command | What it does |
|---|---|
| `swift run haskap-check` | Logic and safety rules |
| `swift run haskap-check --live` | Also runs a pretend Mail app with the real models |
| `swift run Haskap --selftest /tmp` | Reads and operates a window of its own |

The design and measurements are in `docs/superpowers/specs`.
