# ADR-0007: Check-ins are graded on the server

- Status: Accepted
- Date: 2026-11-24 (decided earlier; detail in docs/CHECKIN_DESIGN.md)

## Context
Check-in questions measure learning. If answers ship to the browser, they are one view-source away.

## Decision
The UI server holds the answers and grades submissions; the browser gets questions only.

## Consequences
Needs the server for grading (fine: it always runs). Enables per-user scoring in the commercial edition.
