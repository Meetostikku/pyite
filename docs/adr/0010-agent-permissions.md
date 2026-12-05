# ADR-0010: AI agents run with narrow, per-run permissions

- Status: Accepted
- Date: 2026-11-24

## Context
Content conversion is done by AI agents (agy, and planned local models). They run unattended.

## Decision
Agents may only run `limactl shell pyite …` through a per-run settings allow rule, and edit files
under the paths their task needs. No passwordless sudo is ever added; the VM uses `sudo -n` with a
narrow rule. Agent output is reviewed (`review-labs.py`, validate, acceptance tests) before a human commits it.

## Consequences
Agents can't damage the host or widen their own access. Commits come only after review. Once the forge
exists (ADR-0011), agents work on their own branches and PRs instead of the shared working tree.
