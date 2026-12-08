# ADR-0006: T-shirt machine sizes, M default, never block bigger labs

- Status: Accepted
- Date: 2026-11-24 (detail in docs/MACHINE_SIZES.md)

## Context
Learners' machines range from 16 GB laptops to 64 GB+ workstations.

## Decision
Sizes S to XXL set the VM size (`install.sh --size` / `PYITE_SIZE`). M is the default. Only labs above
M get FRR-only models. S can run SR Linux. Larger labs are never blocked on smaller VMs; the resource
meter warns instead. No "open source only" switch.

## Consequences
Labs declare a size. The pre-start fit estimate (ADR-0009) tells the learner whether a lab will fit.
