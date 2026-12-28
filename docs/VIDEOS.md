# Making lesson videos

Reading lessons can have a narrated video for each Part. Learners watch them from the **▶ Video** card
under a Part's heading, or download them for offline use ([USER_GUIDE.md](USER_GUIDE.md#lesson-videos)).
This page is for authors: how a video is scripted, voiced, recorded and listed. The format itself is
[WORKBOOK_ICD.md](WORKBOOK_ICD.md) §6.5 (Play steps, video mode, recorded narration and video replay).

A video is never required. A lesson without one works the same, and no lesson pull request waits for one.

## How it fits together

```mermaid
flowchart LR
  S["1. Script<br/>play steps in the README"] --> N["2. Voice<br/>narrate.py (Kokoro)"]
  N --> R["3. Record<br/>record-lab.mjs"]
  R --> C["4. Check<br/>watch it against the script"]
  C --> L["5. List<br/>videos.yaml entry"]
  L --> U["6. Upload<br/>a maintainer, to videos.pyite.network"]
```

1. **Script.** A ` ```play ` block in the lesson's README: one step per sentence or two, each with its
   `say:` text and what the screen shows while it's said (`zoom:`, `show:` with `card:`, `mark:`,
   `view:`). The rules are in ICD §6.5; the short version is below.
2. **Voice.** `scripts/dev/narrate.py` turns every `say:` line into a clip with Kokoro-82M (Apache-2.0),
   locally, in one voice (`am_michael`), so the videos sound the same and their timing holds.
3. **Record.** `scripts/dev/record-lab.mjs` plays the lesson in the UI's video mode (`?video=1`) at
   1920x1080, as the demo learner Fluffhead, and writes an MP4 and its captions (`.vtt`).
4. **Check.** Watch it with the script open. At every sentence the screen shows what the sentence is about,
   and every field, row or line it names is lit.
5. **List.** Each Part's files get an entry in `videos.yaml` at the repository root.
6. **Upload.** A maintainer uploads the files to the video host. Contributors send the recording and the
   `videos.yaml` lines in the pull request (or a link to the files), never credentials.

## 1. Write the script

The script is part of the lesson, so it gets the same care as the text: plain English, every fact sourced
(the lesson's own sources, or new ones in its Reference section).

- **Show what is being said.** Each step's visual is about its narration at that moment: a state change
  gets the state diagram with the state marked, an exchange gets a ladder with each message marked as it
  is read, real values get the terminal with those lines highlighted. Reuse the lesson's own show cards
  and figures; add a scene card only where a sentence has nothing to show.
- **Light everything the narration names.** A sentence that names several fields or rows has a `mark:`
  entry for each one (`labctl/tests/test_play_marks.py` fails a plural sentence whose mark names fewer
  than two).
- **Write for listening.** Whole sentences; numbers and addresses as they appear in the captions (the
  pronunciation pass reads them out); no Markdown tables in `say:`.
- **One Part, one video.** The recorder counts the Parts as the lesson's teaching `##` sections, the same
  way the player does, and `--part N` records the Nth.
- **Real output only.** A reading needs no lab. A step that shows router or server output (`run:`,
  `check:`, `test:`) must come from a real run: record those with a capture pass (below).

Check the script as you go: `labctl/labctl validate <lab-id>` lints the play steps, and
`python3 -m pytest labctl/tests/test_play_marks.py -q` checks the marks.

## 2. Render the voice

Once, set up the local voice (a Python 3.12 environment with the exact pins of
`scripts/dev/tts/requirements.lock` and the model files, checked by sha256):

```bash
scripts/dev/narrate.py --native-setup
```

Then render a lesson's clips:

```bash
scripts/dev/narrate.py labs/<module>/<lesson-folder>
```

Clips are named by a hash of the voice and the text, so a second run renders only the steps whose `say:`
changed. `--spoken "text"` prints what the voice will be given, to check a pronunciation. The clips are
build-time files under `.run/narration/<lab-id>/` and are never committed.

## 3. Record

Recording needs Playwright (`cd scripts/ui-tests && npm ci --offline`) and ffmpeg. A reading lesson with
no lab output records with no VM, against a throwaway UI server (the one the UI tests use) whose state
folder holds the clips. Start the server, render into its state, then record:

```bash
python3 scripts/ui-tests/serve.py 8080 /tmp/pyite-rec
```

```bash
scripts/dev/narrate.py labs/<module>/<lesson-folder> --run-dir /tmp/pyite-rec/run
```

```bash
node scripts/dev/record-lab.mjs <lab-id> --replay --part 1 --out /tmp/videos
```

- A lesson that shows real output needs a **capture pass** first, inside the VM:
  `node scripts/dev/record-lab.mjs <lab-id> --capture` runs every `run:`, `check:` and `test:` once, at the
  moment the walkthrough would reach it, and saves the outputs as `<lab-id>.runs.json`. `--replay` then plays
  those outputs back. A step with no saved output stops the recording, so a video never shows output no real
  run produced.
- `--still 6:20` takes a 1920x1080 still of step 6, 20 seconds in, to review the look before recording.
- A big lab's video is recorded the same way with `--viewer` (one chapter per `--part`), and
  `scripts/dev/join-chapters.py` joins the chapters.

Videos, captions, runs files and clips are never committed to git.

## 4. Check the result

Watch each Part with its script beside it. Common fixes are a `mark:` that lights nothing, a card one
sentence late, or text clipped at the frame's edge. Fix the script, render again (only the changed clips are
redone) and record again. Report a recorder or player bug as an issue rather than working around it in
the script.

## 5. List the files in videos.yaml

`videos.yaml` lists, per lesson id, each Part's video and captions with their size and SHA-256. Each file's
name carries the first 12 hex digits of its SHA-256, so a key never points at different bytes; a new
recording is a new key.

```yaml
lessons:
  <lab-id>:
    - part: 1
      seconds: 208
      video: {key: <module>/<lesson-folder>/<lab-id>.part-1.<sha12>.mp4, bytes: 6505488, sha256: "<64 hex>"}
      subtitles: {key: <module>/<lesson-folder>/<lab-id>.part-1.<sha12>.vtt, bytes: 3551, sha256: "<64 hex>"}
```

`shasum -a 256 <file>` gives the hash and `wc -c < <file>` the size. PYITE checks both before it keeps a
download, so a wrong entry shows as a download that never completes. The UI tests
(`scripts/ui-tests/tests/videos.spec.mjs`) cover the player and the downloads.

## 6. Upload

The videos stream from **videos.pyite.network**. Only maintainers upload there, after the pull request
with the script and the `videos.yaml` lines is reviewed. Files are uploaded under their keys with
`Content-Type: video/mp4` or `text/vtt; charset=utf-8`, and never replaced: a new recording is new keys.
Learners need nothing else: the Watch buttons appear once a lesson's entry is in `videos.yaml`.
