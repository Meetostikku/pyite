# Module check-ins: design draft

Status: **decided** (2026-11-24): UX A (home card + modal), feedback per question, pass 6 of 8,
check-ins for every converted module. Earlier decisions (ROADMAP, 2026-11-23): 5–8
multiple-choice questions per module, written from its labs. Passing marks the module "skipped" in
the profile, though its labs stay open, and each wrong answer points to the lab that teaches it.

## Files

One file per module, next to its labs:

```yaml
# labs/_checkins/02-switching.yaml
module: 02-switching
pass: 6            # correct answers needed (out of the questions asked)
ask: 8             # questions per attempt, drawn from the pool
questions:
  - q: A frame from 02:…:11 arrives on sw1 eth1. What does sw1 learn?
    options:
      - 02:…:11 is reachable through eth1        # the first option is the right one;
      - eth1 should flood every frame             # the UI shuffles them
      - the destination of the frame is on eth1
    lab: switching-mac-learning
    why: A switch learns from the source address of every frame it receives.
  - q: …
```

- **A pool bigger than `ask`** (about 12 for 8 asked), so a retry isn't the same quiz.
- **`lab`** is required and must exist. `labctl validate` checks it, and that the right answer is
  unique.
- **`why`** is one sentence, shown after answering, in the workbook's plain style (ICD §1.2).
- Questions test ideas, not commands: "what happens when…", "which port…", "why does…", never
  "which command shows…".
- Written by the conversion agents from the series they convert (a CONVERT_AGENT.md step), then
  reviewed by me, as the workbooks are.

## Grading and profile

- Results are stored per profile: `checkins: {"02-switching": {"score": 7, "of": 8, "passed": true, "at": …}}`.
- A pass marks the module's labs **skipped**, a new status shown as ⤼ in the drawer, home page and
  series dots. A skipped lab still opens and still counts as done if you do it later. The module's
  count reads "skipped (check-in 7/8)".
- A fail changes nothing except a short "brush up on" list of the labs behind the wrong answers.
- Retries are unlimited and use a fresh draw from the pool.

## UX options

Where the check-in lives and how it runs. **Which do you want?**

**A. Home page card, quiz in a modal** (recommended)

```
┌ 02 Switching ─────────────────────────── 0/6 ┐
│ MAC tables ●○○   VLANs ○○○                   │
│ [Continue ▶]   Know this already? [Check-in] │
└──────────────────────────────────────────────┘

        ┌──────── Check-in: 02 Switching ── 3 / 8 ┐
        │ sw2 receives a broadcast on eth3. Where  │
        │ does it send it?                          │
        │  ○ every port except eth3                 │
        │  ○ only eth3                              │
        │  ○ nowhere until it learns the address    │
        │                         [Skip]  [Answer]  │
        └───────────────────────────────────────────┘
```

Each answer gets instant feedback (✓, or ✗ with the `why` and the lab link). The end screen shows
the score, a pass or "brush up on" list, and buttons to skip the module or start its first lab.

**B. Check-in as a pseudo-lab in the drawer.** It appears as the first row of each module
("✎ Check-in · 8 questions") and opens in the workbook panel like a lab, one question after another
down the page. It's discoverable and fits the existing layout, but it adds a row to every module in
the drawer you just asked to declutter.

**C. Offered once, on entry.** The first time you open any lab of a module you haven't started, a
banner asks: "New to Switching? Start at lab 1 — or take the 2-minute check-in to skip ahead."
It's the least clutter, but easy to miss once dismissed, so it also needs A's button for later.

## Decisions for you

1. **UX:** A, B or C (or A + C's banner)?
2. **Feedback timing:** per question (teaches as you go), or all at the end (more like a test)?
   *Suggestion: per question.*
3. **Pass mark:** 6 of 8 (75%), or stricter, such as 7 of 8?
4. **Which modules first:** 01-basics and 02-switching only (as a trial), or every converted module?
