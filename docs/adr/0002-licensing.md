# ADR-0002: Apache-2.0 for code, CC BY-SA 4.0 for content

- Status: Accepted
- Date: 2026-11-24 (decided earlier; see LICENSE, LICENSE-CONTENT.md, NOTICE, docs/THIRD_PARTY.md)

## Context
The platform should be free to use and build on, allow a commercial edition, and keep lesson content open.

## Decision
Code (`labctl`, UI, scripts) is Apache-2.0. Lab and curriculum content is CC BY-SA 4.0. Third-party
software is listed in docs/THIRD_PARTY.md. PYITE talks to FRR (GPL) only across a process boundary,
so FRR's licence doesn't extend to PYITE; when we distribute images or VMs containing FRR we ship the
source offer GPL requires.

## Alternatives considered
- GPL/AGPL for code: stronger copyleft, but complicates the commercial edition and corporate adoption.
- MIT: similar, but no explicit patent grant.
- CC BY for content: allows closed derivatives of the lessons.

## Consequences
A commercial edition can add closed features on top. Contributions need a DCO or CLA decision before
outside contributors (see docs/ENGINEERING.md item 16). Tools we adopt should be OSI-licensed (Packer
is BSL, so avoid it).
