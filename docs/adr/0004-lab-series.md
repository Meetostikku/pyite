# ADR-0004: Topics are series of small step labs on one topology

- Status: Accepted
- Date: 2026-11-24 (decided earlier; detail in docs/SERIES_DESIGN.md)

## Context
Early labs were one long lab per topic: slow to finish, hard to resume, hard to test.

## Decision
A topic is a series (`series.yaml`) of short step labs that share one topology; the containerlab name
is the series id, so moving to the next step reuses the running topology. Each module ends with a
final troubleshooting lab. Every lab has an acceptance test: it fails before the solution and passes after.

## Alternatives considered
- One lab per topic (the old format): converted away from.
- Separate topology per step: slow restarts between steps.

## Consequences
Faster steps and clear progress. `labctl` must handle "topology up but another step active" (the Stop
button bug of 2026-11-24 came from this). Cross-references use the new step names.
