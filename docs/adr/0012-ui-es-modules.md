# ADR-0012: UI moves to ES modules, still with no build step

- Status: Proposed
- Date: 2026-11-24

## Context
The UI is classic scripts sharing one global scope (`app.js` is 2,076 lines). On 2026-11-24 a
function `act()` in `play.js` silently replaced the one in `app.js` and broke Start, Stop and Reset.

## Decision
Load UI files with `<script type="module">`, split `app.js` by panel, and import explicitly. Keep no
bundler, so the UI stays editable and served as plain files.

## Alternatives considered
- A framework and bundler (React, Vite): larger change, a build step, more dependencies.
- A naming convention only: relies on discipline; the bug above shows that fails.

## Consequences
Collisions become impossible; ESLint and browser tests can check modules. One-time refactor of ~2,700 lines.
