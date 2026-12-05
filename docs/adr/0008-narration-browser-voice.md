# ADR-0008: Play lab narrates with the browser's voice and captions

- Status: Accepted
- Date: 2026-11-23 (see ROADMAP, Played lessons)

## Context
Played lessons need narration. Cloud speech services cost money and send content out; recorded audio
must be regenerated whenever a lesson changes.

## Decision
Use the browser's built-in speech voice with captions always available (mute keeps captions).
Pre-generated audio is parked; if added, it uses an open-source engine (Piper, MIT, or Kokoro-82M,
Apache-2.0) running locally, falling back to the browser voice.

## Consequences
Zero cost and no downloads, but voice quality varies by browser and OS, and addresses and acronyms may
be read awkwardly.
