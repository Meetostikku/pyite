# ADR-0003: Labs run under containerlab inside a Linux VM

- Status: Accepted
- Date: 2026-11-24 (decided earlier)

## Context
Labs need real network operating systems, Linux networking (veth, bridges, netns), packet capture and
privileged containers. Learners use macOS, Windows and Linux.

## Decision
Run labs with containerlab inside one Linux VM (Lima on macOS, `vm/pyite.yaml`; Linux and Windows hosts:
ADR-0014), with the repo
mounted at `/pyite`. `labctl` and the UI server run in the VM; the browser talks to port 8080.

## Alternatives considered
- Docker Desktop directly: limited kernel features, licence terms for larger companies.
- Full VMs per router (GNS3/EVE-NG style): far heavier, fewer labs per machine.
- Hosted only: needs servers from day one.

## Consequences
One supported Linux environment for every host OS. The VM size limits lab size (ADR-0006). The UI
server runs as root in the VM, which is a trust boundary to document (ARCHITECTURE.md, threat model).
