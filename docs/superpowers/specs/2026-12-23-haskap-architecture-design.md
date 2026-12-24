# Haskap: fully local Mac agent, architecture

Status: approved for building, 2026-12-23.
Draft 2 added clicking from pictures and the agent mouse. Draft 3 replaces
`qwen3.5:4b` with Holo 3.1 4B, after testing both. Draft 4 adds lessons from 14 other
projects: one step at a time, rows found by code, and stricter checks around each click.

## 1. Intent

Speak or type a request and Haskap operates the Mac to do it. Every model runs
locally through Ollama: no subscription, API key or cloud calls. It is inspired
by voice-driven desktop agents such as Skydive, with its own name, look and icon.

**Goals**
- One-step requests feel immediate: under 1 s from the end of the request to the click.
- Multi-step requests work in ordinary apps: mail, browser, Finder, Notes.
- As few model tokens as possible, because locally tokens are time.
- The agent has its own visible mouse, separate from the user's.
- Nothing is sent, deleted, bought or overwritten without a yes.

**Not in version 1:** live video, watch mode, spoken replies, drawing on screen,
Windows, background tasks, long-term memory.

**It has failed if** it clicks the wrong thing confidently, can't be stopped
instantly, or makes the Mac sluggish.

## 2. What was measured

M4, 16 GB, macOS 26.6.2, Ollama 0.40.25. Small samples: good enough to choose a
design, not proof of real-world accuracy.

| Test | d3.1-nano | qwen3.5:4b | 2B chat model |
|---|---|---|---|
| Pick the right element, 12 on screen | **10/10** | 8/10 | 7/10 |
| Median time per pick | **226 ms** | 431 ms | 308 ms |
| Simple or complex request | 7/8 | 7/8 | 7/8 |
| Memory when loaded | 2.6 GB | 4.2 GB | 1.6 GB |

Findings that shape the design:

1. **Decision time grows with the list.** 25 elements: ~0.4 s. 50: ~0.8 s.
   100: ~1.45 s. Shortlist to 24 before asking.
2. **Two questions in one call took as long as one** (~230 ms). Batch them.
3. **Confidence is useful.** Correct picks scored 0.70-0.96. The one routing
   mistake scored 0.15, so a threshold would have caught it.
4. **Thinking mode is too slow by default.** The 4B took 3-6 s without it. With it,
   it used all 400 allowed tokens (~18 s) without finishing.
5. **Both models fit together** and the decision model stayed at 228 ms, but free
   memory fell to 29% and swap was in use. There is no room for a third large model.

### Clicking from pictures

One made-up 1280x800 mail screen, 8 requests, 4 of them aimed at icon-only buttons.

| Method | Correct | Time |
|---|---|---|
| d3.1-nano, text list, icons unlabelled | 5/8 | 0.29 s |
| d3.1-nano, screenshot with numbered boxes | 7/8 | 2.8 s |
| **d3.1-nano, names one icon from a small crop** | **4/4** | **0.29 s** |
| qwen3.5:4b points at a 1280 px screenshot | 8/8 | 2.3 s |
| **qwen3.5:4b points at an 896 px screenshot** | **8/8** | **1.0 s** |
| qwen3.5:4b points at a 640 px screenshot | 7/8 | 0.9 s |
| 2B chat model points at a 1280 px screenshot | 8/8 | 4.0 s |

6. **The pointing times are for repeat questions about the same picture.** A new
   picture costs more: about 5 s at 1280 px. At 896 px a new picture is estimated at
   2-3 s; it wasn't measured separately from model loading.
7. **Text fails on unlabelled icons, and a crop fixes it cheaply.**
8. **The pointing model never says "not there".** Asked to play a song on the mail
   screen, it pointed near the star. Every pointed click needs a second check.

### Holo 3.1 4B against qwen3.5:4b

Three harder made-up screens, 24 requests: a tiny toolbar, a 16-row file table with four
icons per row, and settings with repeated buttons. Holo is `ahmadwaqar/holo-3.1:4b-q4`
(3.74 GB download), a community package of H Company's Apache 2.0 model.

| Test | Holo 4B | qwen3.5:4b |
|---|---|---|
| Pointing, 896 px, strict format | **16/24** | 8/24 |
| Pointing, 896 px, first run | **14/24** | 9/24 |
| Pointing, 1280 px, first run | **18/24** | 16/24 |
| Is the control on this screen? | **12/12** | 9/12 |
| New picture, 896 px | 3.1 s | 2.6 s |
| Same picture again, 896 px | 3.1 s | **0.8 s** |
| Six short plans | **2.6-8.5 s** | 4.4-8.7 s |
| Plan quality | Weak | Weak |

Holo's first-run scores were recalculated from its saved answers, because the test script
first misread its format.

9. **Holo points better, mostly at toolbars and repeated buttons.** It re-reads the picture
   each time, but screens usually change between clicks anyway.
10. **Neither can be trusted in crowded tables.** In the 896 px strict test Holo got 1/8
    there and Qwen 0/8. Zooming in and pointing again still got 1/8.
11. **The spot check helps but isn't enough alone.** On prepared examples, showing the
    full-width row with a 0.70 limit accepted 18/18 right spots and 1/18 wrong ones. On
    Holo's real table guesses it accepted 2 of 7 wrong ones.
12. **Both invented an email address** when asked to "email my landlord".

### One step at a time, and finding rows with code

| Test | Result |
|---|---|
| Next-step choice, 16 cases, Holo | **14/16**, median 4.1 s |
| Next-step choice, 16 cases, qwen3.5:4b, thinking off | 9/16, median 0.8 s |
| Crowded table: recognised text finds the row | **8/8**, about 0.2-0.3 s once warm, 9 s the first time |
| Crowded table: Holo points inside a thin row strip | 0/8 |
| Crowded table: code finds the icons, d3.1-nano names them | **7/8, no wrong clicks** |

13. **Choosing from the real controls matters.** The step test limited the target to controls
    on screen and included two examples. Before that Holo got 6/16, many of them blank
    because the answer was cut off at 90 tokens.
14. The one table miss was an icon it couldn't name, so it would ask. The pencil icon scored
    only about 0.22, so at the 0.60 limit both pencil requests would ask: 6 of 8 act, 2 ask.
15. The step cases were written by hand and the prompt was improved after seeing the first
    results, so expect lower scores in real use. Holo also thought briefly and Qwen didn't, so
    this compares them as they'd run, not their underlying ability.

## 3. Approaches considered

| Approach | Trade-off |
|---|---|
| A. 4B does everything | Simplest, but seconds per click and it picked worse |
| B. Fast model routes, 4B plans and picks elements | Quick for simple requests, slow for the rest |
| **C. 4B plans in words, fast model finds and checks each click** | Two models loaded, but one slow call covers many fast steps |
| D. A model looks at a screenshot for every click | Works in any app, but each new screen costs seconds |
| **E. C, plus crops for icons and pointing when text fails** | Fast in most apps and still works in the rest; more parts to build |

**Proposed: E, with Holo 3.1 4B as the thinker and pointer.** `d3.1-nano` stays: it is
about ten times faster per choice and gives a confidence score. `qwen3.5:4b` is no longer
needed, but stays installed until the user agrees to remove it.

The Holo package is a community upload, so record its exact digest and refuse to run if it
changes. Model names live in one settings file, so switching back is one line.

**Lessons from other projects.** 14 open-source projects were studied by reading their public
code and docs. Ideas are borrowed, not code. None was found with a model clearly better for a
16 GB Mac than this pair. The main changes: rows chosen by code (localdive, openskydive), short
act-then-look rounds (MiniSkydive), a two-stage wait (open-skydive), a check before every click
(SkydiveKit, OsmoDive), and proof that each action worked (Freefall).

## 4. Overview

```
        voice / text
             |
      [1] Command bar ------------- Stop (Esc Esc or button)
             |                                   |
      [2] Fixed rules -- match --------------+   | cancels everything
             | no match                      |   |
      [3] Eyes: text -> icon crops -> point  |   |
             |                               |   |
      [4] Decider (d3.1-nano)                |   |
          route + pick, one call             |   |
        |                  |                 |   |
     simple and       complex or             |   |
     confident          unsure               |   |
        |                  |                 |   |
        |          [5] Thinker (Holo 3.1 4B)  |   |
        |              picks one next step   |   |
        |                  |                 |   |
        |          [6] Step loop <--+        |   |
        |              read screen  |        |   |
        |              Decider picks|        |   |
        |                  |        |        |   |
        +------> [7] Safety gate <--|--------+   |
                           |        |            |
                    [8] Executor ---+ <----------+
                    agent mouse moves, then click, type, scroll, open
```

One Swift process. Ollama is the only other process, at `127.0.0.1:11434`.

## 5. Components

### 5.1 Command bar
A small floating panel opened with Option-Space. Shows the request, the current step,
elapsed time and Stop. Hold the shortcut to talk. Speech becomes text on the Mac
with Apple's on-device recognition; audio is never saved. It must not take focus
from the app being controlled, so the target app is recorded before it opens.

### 5.2 Fixed rules
A table of patterns, no model: open or switch app, volume, scroll, back, new tab,
copy, paste, undo, close window. Only an exact full-sentence match counts, so
"open the email from Sam" passes through to the Decider.

### 5.3 Eyes: three ways to see
Each way is tried only when the cheaper one before it isn't enough.

**1. Text (default, no model).** Reads the front window through macOS Accessibility and returns:

```swift
struct Element { let id: Int; let role: Role; let label: String
                 let value: String?; let frame: CGRect; let enabled: Bool }
struct Snapshot { let app: String; let window: String
                  let elements: [Element]; let hash: Int }
```

- Keeps visible, enabled, usable elements. Drops layout containers.
- Unlabelled controls borrow the nearest text, tooltip or role.
- Never reads password fields.
- Limits: 400 elements and 300 ms, then returns what it has.
- Chrome and Electron apps may need their accessibility support switched on.

**Shortlist:** ranks elements by word overlap with the request, a small synonym
table, role fit and closeness to the last action. The top 24 plus "none" go to the
Decider. If the answer is "none", the next 24 are tried once.

Open menus and dialogs are listed first. Attributes are read in one batch per element.
**Every item in a list or table carries its row's name,** such as "Delete, row: old backup".
When a request names a row, code finds it by matching words, then picks the control on that
row. If two rows match, Haskap asks which one.

**2. Icon crops (about 0.3 s per new icon).** When an enabled control has no usable
label, crop it from the window, enlarge it to 192 px and ask the Decider what it does,
from a fixed list of about 30 common actions plus "unknown". Only icons that could matter
are named, at most 6 per step. Names are cached by app and picture, so each icon is
normally paid for once. Below 0.60 it stays "unlabelled button".

**3. Pointing (about 3 s per new screen).** When the first two find no match, or the app
exposes no elements, send Holo a picture of the window, 896 px wide. First ask whether the
control is present; if not, stop and say so. Otherwise it returns `{"x": 0-1000, "y": 0-1000}`
under a strict JSON schema. Before clicking:

- Mark the point, crop the full-width row around it, and ask the Decider whether it's right.
  Below 0.70, don't click; ask the user.
- If an Accessibility element sits under the point, use its label in the safety gate.
- If nothing names the target, always ask before clicking.
- **In lists of similar rows, never use Holo's point.** Use recognised text instead.

**Lists with no readable text.** Apple's on-device text recognition finds the row by name. Code
finds separate shapes on that row, crops each one, and the Decider names it. Names are cached.
Warm up text recognition at launch, because its first use took 9 s.

Pictures stay in memory, are never saved, and leave out Haskap's own bar and mouse.

### 5.4 Decider: d3.1-nano
Called at `POST /v1/systemone`. Returns a probability per option and writes no text,
so it can't produce malformed output.

First call for a request:

```json
{ "model": "d3.1-nano",
  "state": "App: Mail. Window: Inbox. User request: answer this email",
  "questions": {
    "route": {"type": "choice", "instructions": "What does this request need?",
      "criteria": {"simple": "One click, scroll, key press or typing step",
                   "complex": "Several steps, or reading, comparing or writing"}},
    "pick":  {"type": "choice", "instructions": "Which element should be clicked?",
      "criteria": {"e1": "Button Reply", "e2": "Button Archive",
                   "none": "No element on screen does this"}} } }
```

| Result | What happens |
|---|---|
| simple, both confidences at least 0.60 | Go to the safety gate, then act |
| simple, pick below 0.60 or "none" | Send to the Thinker |
| complex, or route below 0.60 | Send to the Thinker |

0.60 is a starting value, tuned in stage 2. "Simple" requests that need typed text
take it from the user's words by rule; if that fails they go to the Thinker.

### 5.5 Thinker: Holo 3.1 4B
Called at `POST /api/chat` with a JSON schema and temperature 0. **It chooses one next action,
not a whole plan.** The target must be one of the controls on screen, so it can't name something
that isn't there.

```json
{"do": "click", "target": "Reply", "text": ""}
```

Actions: `open`, `click`, `type`, `key`, `scroll`, `wait`, `read`, `ask`, `finish`.

- **Easy multi-step requests skip it.** Code splits clear ones, such as "open Notes, make a new
  note and type milk", into single steps for the rules and the Decider.
- **Familiar steps skip it too.** If the Decider is confident about the next control, Holo isn't
  called.
- **Thinking is chosen per step by the Decider.** It scores how hard the step looks. Below 0.50,
  Holo answers without thinking (about 1.2 s), using a prompt with an already closed thinking
  section, because Holo ignores the normal "off" setting. The Decider then checks that answer
  (0.23 s). If the step looked hard, or the answer scores under 0.60, Holo thinks.
  On the 16 test steps: never thinking got 12 right, always thinking 14. This rule would have
  reached 14 while thinking on 4, but its limits were chosen on those same steps.
- **Allow 300 output tokens.** Holo thinks briefly (about 80-110 tokens in the cases checked)
  even when thinking is off, which is most of its 3-5 s per step. A lower limit cut off its answer
  and returned a blank. A blank is retried once, then counts as a failure.
- **Input:** request, app, window title, up to 60 element labels, and the last 3
  outcomes. No full history. The fixed instructions come first so Ollama can reuse
  them between calls.
- **`read`** sends visible page text in chunks of up to 3,000 tokens and keeps a
  short note from each. Reading speed was measured on Qwen at ~380
  tokens/s, about 8 s a chunk. Holo's needs measuring.
- **No invented details.** Code checks that any address, phone number or link to be typed
  appears in the request or on screen. If not, Haskap asks.

### 5.6 Step loop
For each round:

1. Look at the window and list the controls.
2. Choose one action: rules, then the Decider if confident, then Holo.
3. Pass the safety gate.
4. **Check again just before acting:** same window, same control, nothing covering it, and the
   picture around it unchanged. If not, look again and don't click.
5. Act, then **wait in two stages:** for something to change (up to 1.5 s), then for it to
   settle (up to 3 s).
6. **Prove it worked:** read typed text back; for clicks, look for a change beyond the button
   itself. An app reporting success doesn't count as proof.
7. Ask the Decider separately whether the goal is met. Holo saying "finish" isn't enough.

An action with no visible effect is never repeated blindly. Try a different route, and after
two such actions, stop and ask. Limits: 25 actions and 3 minutes. On stopping, always say what
was done, what wasn't, and why.

### 5.7 Safety gate
Plain code between every decision and every action. No model can skip it.

- **Always asks** when the target's label, the key press or the app context matches
  send, post, submit, delete, trash, erase, buy, pay, order, overwrite or sign out.
  Return in a message or form field counts as submit.
- **The confirmation shows the real target,** such as `Click "Send" in Mail?`, with
  the text about to be sent.
- **Never:** types into password fields, enters card details, approves system
  permission prompts, or runs shell commands.
- The Decider may add a confirmation, never remove one. In testing it scored a
  harmless "save" at 0.57 for risk, so it isn't reliable enough to decide alone.
- **Text on screen is information, not instructions.** Only the user's request sets
  the goal. A small model can still be fooled by a malicious page, which is why this
  gate doesn't depend on a model.

### 5.8 Executor
Before acting it re-reads the target: if its label or position changed, it cancels the
step and looks again. It checks for Stop before every action and between typed chunks.
It tries these in order:

1. **Accessibility press or set value.** The user's pointer doesn't move.
2. **A click sent directly to the app.** The pointer still doesn't move, but some apps
   ignore these.
3. **Borrow the real pointer** for a moment, click, and put it back. Only when 1 and 2
   had no effect and the user hasn't touched the mouse for 0.5 s.

Method 2 is not dependable: another project notes that Calculator, Finder and TextEdit dropped
clicks sent this way. Stage 1 records which method works in each app. Haskap moves to the next
method only when it can tell the first had no effect. If it can't tell, it asks, because a slow
click could otherwise happen twice. Actions that needed a confirmation are never retried
automatically.

### 5.9 Ollama client and memory
- Only connects to `127.0.0.1:11434` and refuses model names containing `cloud`.
- Context: 4,096 tokens for the Thinker. The Decider currently loads with a 262,144
  limit, so create a local variant with a smaller one and measure whether that saves
  memory.
- Decider kept loaded for 30 min after use, Thinker for 5 min. Both start loading when
  the bar opens. First load took about 4 s each.
- Under memory pressure, unload the Thinker first.
- One request at a time per model. Stop cancels the open request.
- If Ollama isn't running or a model is missing, the bar says so and how to fix it.

### 5.10 Agent mouse
A second pointer drawn by Haskap, so it's always clear what the agent is about to do.

- **Look:** an original indigo berry-shaped pointer with a small leaf, clearly different
  from the system arrow. A short label beside it says the action, such as "Reply".
- **Movement:** glides to the target in 120-200 ms and ripples on click. It starts moving
  as soon as a target is picked, while the safety gate runs, to hide the wait.
- **States:** still (ready), pulsing (thinking), amber (waiting for a yes), grey (stopped).
- **How it's drawn:** a transparent window above everything on every display. Clicks pass
  through it and it never takes focus.
- **It's a picture, not a second system mouse.** macOS has one real pointer. Section 5.8
  does the clicking, so in most apps both people and agent can work at once.
- **Sharing the Mac:** moving your mouse no longer stops the agent. Clicking or typing in
  the app it's using pauses it, with Resume in the bar. While it borrows the real
  pointer, any mouse movement cancels that click.
- With Reduce Motion on, it jumps instead of gliding.

## 6. Expected speed

Model times are measured; totals are estimates because screen reading isn't built.

| Request | Path | Estimate |
|---|---|---|
| "scroll down" | Rules | under 0.1 s |
| "answer this email" | Decider | 0.5-0.8 s |
| "star this", icon not seen before | Icon crops, then Decider | 1-2.5 s |
| A button in an app with no readable text | Present? Point, check | 6-7 s |
| "reply that Friday works" | Up to 3 rounds with Holo | about 10-15 s plus confirmation |
| "summarize this page into Notes" | Reading and plan | 20-40 s |

## 7. Technology

- Swift 6 and SwiftUI/AppKit, built with Swift Package Manager. The Command Line Tools
  already installed are enough; full Xcode isn't needed. No third-party packages.
- macOS 26, Apple silicon.
- Permissions: Accessibility, Screen Recording, Microphone, Speech Recognition. Without
  Screen Recording, Haskap still works from text alone.
- Signed with one stable local certificate, so permissions survive rebuilds.
- Logs stay on the Mac: timings, routes and confidences. Screen text and typed text
  are logged only when a debug switch is on.

```
Sources/HaskapCore/   Rules, Snapshot, Shortlist, Decider, Thinker, Pointer,
                      StepLoop, SafetyGate, OllamaClient
Sources/HaskapMac/    AXReader, WindowCapture, Executor, AgentMouse, Speech, Hotkey
Sources/Haskap/       App, CommandBar
Sources/haskap-eval/  Runs saved cases against the real models
Tests/                Core tests with recorded snapshots and fake models
```

Core has no Mac UI code, so routing, the loop and the safety gate can be tested without
controlling the computer.

## 8. Build order

Each stage is usable or gives a clear go/no-go answer.

1. **Read and click.** Screen reader, executor, typed input, agent mouse, Stop. Check that Mail,
   Safari, Chrome, Finder and Notes give usable element lists. *This is the biggest
   unknown.*
2. **Fast path.** Rules, shortlist, Decider and safety gate. Build 60 real cases from
   those apps. Continue only if at least 95% of the picks it acts on are right.
3. **Seeing.** Row finding, text recognition, icon crops, pointing and the crop check. Add 40 cases with icons and
   canvas apps. Go only if at least 90% of clicks made are right.
4. **Thinking path.** One-step planner and step loop. Ten everyday tasks, target 7
   finished without help and zero unconfirmed risky actions.
5. **Voice and polish.** Speech, memory handling, setup screen.

## 9. Risks

| Risk | Response |
|---|---|
| Apps with poor accessibility labels | Stage 1 finds out early; icon crops and pointing cover the gaps |
| Pointing clicks confidently on the wrong thing | Second model checks the crop; unnamed targets always ask |
| Some apps ignore clicks that don't use the real pointer | Borrow it briefly; stage 1 records which apps |
| Holo plans poorly on long tasks | One step at a time, code for easy requests, separate "done" check, clear stop limits |
| Holo is slow per step | Use rules and the Decider first; tune its answer length in stage 4 |
| Picks are worse on real screens than in the small test | 60-case check before building further |
| 16 GB is tight: 21% was free with both loaded | Unload the Thinker first; measure the smaller context |
| Ollama's decision API is new and may change | Kept behind one small interface |

## 10. Left to the builder

Synonym table contents, panel styling, exact rule wording and log format.

## 11. Changes made while building

- **One-click requests are judged by pick confidence (0.85), not the simple/complex score.** On 14
  sample requests, one-click ones scored 0.90 and up except one at 0.72; longer ones 0.80 and below.
- **It never writes a message nobody described.** With no content in the request, it asks what to write.
- **The Decider's first look runs only in round one.** Later rounds go to Holo without thinking, are
  checked by the Decider, and think if doubtful.
- **Short on memory:** when Ollama keeps reloading Holo (about 6 s each time), Haskap skips the
  double-check and icon naming, and thinks once per step instead.
- **Not done yet:** the 60-case and ten-task checks on real apps.
- **Untested:** every app other than Haskap's own test window, the borrowed-pointer click, voice, and
  the shortcut, because they need permissions only the user can give.

### Reaching the whole monitor (added after first use)

- The front window is read first. If it has no clear answer, Haskap also reads up to four other visible
  windows, the menu bar icons and the Dock. Controls hidden behind another window are left out.
- The Decider must be told it is looking at the whole screen. Told only about the front app, it turned
  down 2 of 5 correct controls elsewhere; told about the screen, it picked all 5 (small sample).
- A request that only names a control ("open the bin") ends after one click. Without this rule it
  went on to try Send in the front app.
- Safety rules judge the app that owns the control, not the app in front.
- Dock icons, window buttons, minimising and quitting are handled by rules, with no model call.
