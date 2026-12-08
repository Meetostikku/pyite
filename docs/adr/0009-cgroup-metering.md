# ADR-0009: Resource meter reads container cgroups, not `docker stats`

- Status: Accepted
- Date: 2026-11-24

## Context
Learners need to know when the VM is close to full. `docker stats` reported 0 memory for SR Linux nodes.

## Decision
`labctl/pyite/resources.py` samples every 5 s from `/sys/fs/cgroup/system.slice/docker-<id>.scope`:
memory.current minus inactive_file, and cpu.stat usage. SR Linux `-netns` sibling containers fold into
their node. Measured footprints are learned into `.run/footprint.json` and used for pre-start estimates.

## Alternatives considered
- `docker stats`: wrong for SR Linux, slower.
- cAdvisor or Prometheus: another service to run on small machines.

## Consequences
Tied to cgroup v2 paths of the Docker systemd driver; a different runtime needs a new reader.
