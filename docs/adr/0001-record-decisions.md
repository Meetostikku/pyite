# ADR-0001: Record architecture decisions

- Status: Accepted
- Date: 2026-11-24

## Context
PYITE is open source with a planned commercial edition. Contributors, customers and future maintainers
need to know why things are the way they are. Until now decisions lived in ROADMAP prose and chat.

## Decision
Keep short decision records in `docs/adr/` (this format, after Michael Nygard). Feature design docs
(SERIES_DESIGN, CHECKIN_DESIGN, MACHINE_SIZES…) keep the detail; an ADR records the choice and links there.

## Alternatives considered
- Decisions only in ROADMAP: mixed with plans and status, hard to find, gets rewritten.
- Wiki in the forge: not versioned with the code it explains.

## Consequences
Every significant change asks "does this need an ADR?" in its PR. Backfilled records 0002–0010 are
dated 2026-11-24 but describe decisions made earlier.
