# Architecture Decision Records

One file per significant decision: why we chose it, what else we considered, and what it costs us.
Records are never edited to change a decision; a new record supersedes the old one.

Status values: Proposed, Accepted, Superseded by ADR-NNNN, Deprecated.
Copy `0000-template.md`, take the next number, and link the issue that prompted it.

| ADR | Decision | Status |
|---|---|---|
| [0001](0001-record-decisions.md) | Record architecture decisions | Accepted |
| [0002](0002-licensing.md) | Apache-2.0 for code, CC BY-SA 4.0 for content | Accepted |
| [0003](0003-containerlab-in-a-vm.md) | Labs run under containerlab inside a Linux VM | Accepted |
| [0004](0004-lab-series.md) | Topics are series of small step labs on one topology | Accepted |
| [0005](0005-nos-by-edition.md) | SR Linux + FRR in the community edition; FRR only in the commercial edition | Accepted |
| [0006](0006-machine-sizes.md) | T-shirt machine sizes, M default, never block bigger labs | Accepted |
| [0007](0007-server-side-checkins.md) | Check-ins are graded on the server | Accepted |
| [0008](0008-narration-browser-voice.md) | Play lab narrates with the browser's voice and captions | Accepted |
| [0009](0009-cgroup-metering.md) | Resource meter reads container cgroups, not `docker stats` | Accepted |
| [0010](0010-agent-permissions.md) | AI agents run with narrow, per-run permissions | Accepted |
| [0012](0012-ui-es-modules.md) | UI moves to ES modules, still with no build step | Proposed |
| [0013](0013-lab-layout-and-packs.md) | Labs are a course tree with numbered folders and number-free ids; extra labs come in packs | Accepted |
| [0014](0014-one-vm-per-host-os.md) | One PYITE VM on every host OS (Lima on macOS and Linux, Multipass HCS on Windows) | Accepted |
| [0015](0015-crafted-traffic.md) | Crafted traffic: a stdlib sender on lab hosts, flow id and sequence number in every payload | Accepted |
