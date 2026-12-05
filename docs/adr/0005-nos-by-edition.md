# ADR-0005: SR Linux + FRR in the community edition; FRR only in the commercial edition

- Status: Accepted
- Date: 2026-11-24 (detail in docs/MACHINE_SIZES.md, docs/THIRD_PARTY.md)

## Context
Nokia SR Linux gives a realistic vendor CLI but needs about 1.5 GB per node and is free under Nokia's
terms for learning use, pulled by the user from Nokia's registry. FRR needs about 55 MB per node and is GPL.

## Decision
The community edition uses SR Linux and FRR. The commercial edition is FRR only, so we never sell or
redistribute SR Linux. Before any commercial offering that touches SR Linux we ask Nokia in writing.

## Alternatives considered
- FRR everywhere now: loses a vendor-realistic CLI for learners; topics FRR can't do become informational.
- SR Linux in the commercial edition: licensing risk.

## Consequences
Two lab variants where topics differ; FRR gaps are listed in MACHINE_SIZES. FRR-only labs can be much larger.
