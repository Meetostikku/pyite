# ADR-0013: Labs are laid out as a course tree; extra labs come in packs

- Status: Accepted
- Date: 2026-11-24
- Issue: none (raised in a working session)

## Context

Lab folders grew three shapes: `inet-06-multihoming-te` (track and position), `ospf-adjacencies`
(a series, no position) and `demo-triangle` (neither). The course order really comes from `module:`
and `order:` in each `lab.yaml`, so:

- a folder listing, a zip of the repo, or a file browser shows labs in alphabetical order, not in
  course order (`bgp-…` before `basics-…`, `ospf-07-troubleshooting` before `ospf-adjacencies`);
- the position is written twice (folder name and `order:`) and the two drift;
- the folder name is the lab id, and learner progress is saved under the id, so moving a lab to a
  new position renames it and loses everyone's progress on it;
- someone writing their own labs, or sharing a set of them, has no rule to follow and nothing
  stops their ids from colliding with ours.

## Decision

**1. Folders mirror the course, and their numbers are the order.**

```
labs/
  06-ospf/                     module: NN-<module>
    module.yaml                title, track: ospf, summary
    01-adjacencies/            series: NN-<slug>, holds series.yaml
      series.yaml
      configs/
      01-hellos/               step: NN-<slug>, holds lab.yaml
      02-dr-bdr/
    07-troubleshooting/        plain lab: NN-<slug>, holds lab.yaml
  09-internet-edge/
    module.yaml                track: inet
    06-multihoming-te/
  _checkins/                   unchanged: one file per module, named after the module folder
```

- Every folder under `labs/` that is part of the course starts with two digits and a dash
  (`NN-`). Numbers are unique among siblings; gaps are allowed, so a lab can be inserted without
  renumbering its neighbours.
- Order is the folder numbers, nothing else: module, then lab or series, then series step.
  `order:` in `lab.yaml`/`series.yaml` is no longer used.
- A module's key is its folder name (`06-ospf`), as today, so check-ins and the UI grouping don't
  change. `module:` is no longer written in `lab.yaml`.
- Slugs are lowercase letters, digits and single dashes.

**2. Ids are derived from the path and contain no numbers.**

| What | Id | Example |
|---|---|---|
| plain lab | `<track>-<slug>` | `09-internet-edge/06-multihoming-te` → `inet-multihoming-te` |
| series | `<track>-<slug>` | `06-ospf/01-adjacencies` → `ospf-adjacencies` |
| series step | `<series id>-<step slug>` | `06-ospf/01-adjacencies/01-hellos` → `ospf-adjacencies-hellos` |
| lab in a pack | `<pack>.<id>` | `packs/acme/02-peering/01-ixp-basics` → `acme.peering-ixp-basics` |

The track comes from `module.yaml` (`track: ospf`). Ids are unique across everything loaded;
`labctl validate` fails on a duplicate. Because an id has no position in it, renumbering a folder
never changes an id, and progress, links and check-ins keep working. A lab that has to change its
slug keeps its old ids in `aliases:`; `labctl` resolves an alias to the lab and the progress store
moves saved progress to the new id on load.

**3. Your own labs, and labs you share, come in packs.**

```
packs/                         in the repo, ignored by git except packs/README.md
  acme/
    pack.yaml                  id: acme, title, version, license, after: 09-internet-edge
    01-peering/
      module.yaml              track: peering
      01-ixp-basics/
```

- A pack has the same layout as `labs/`, plus `pack.yaml`. Its id is a short slug and prefixes
  every lab id in it with a dot (`acme.peering-ixp-basics`), so packs never collide with the
  course or with each other.
- Packs are found in `packs/` and in each folder listed in `PYITE_PACKS` (colon-separated).
  Importing a pack is copying its folder there, or (P06, 2026-11-25) `labctl import <file or URL>`
  and **Import labs** in the UI, which unpack a `.pyite.tgz` file safely; `labctl export` and
  Panels ▾ ▸ Export write one. A single lab exports as a pack holding just it (a series step brings
  its series), and its ids in the workbooks are rewritten to the new pack's.
- A pack's modules list after the course, in pack id order, unless `after:` names a course module
  to follow. Inside a pack, order is its folder numbers, as in `labs/`.
- Labs drawn in the lab builder are saved in the `my` pack (`packs/my/`), which is created on first
  save.

The dot is used instead of a slash because ids appear in URLs (`/api/labs/<id>/…`) and in
container names (`nf-<id>-<node>`), where a slash is not allowed.

## Alternatives considered

- **Flat folders with every number in the name** (`06-ospf-01-adjacencies/01-hellos`): a plain
  listing is in order, but the id would contain positions, so reordering would rename labs and
  lose progress, and names get long.
- **Keep folder names free, order from metadata only**: least churn, but listings still don't
  match the course and the position stays written in two places.
- **One "my labs" module for own labs**: simple, but no way to share or import a set of labs
  without id collisions.

## Consequences

- One-time migration of every lab folder (`scripts/dev/migrate-layout.py`, dry run by default). Old
  ids go into `aliases:`, so `labctl start inet-06-multihoming-te`, saved progress and old links
  still work. README references to old ids are rewritten.
- The migration must run when no lab is running and no agent or tester is working on lab
  folders, because it moves every folder at once.
- `labctl new`, the lab builder and `labctl prompt` create labs in the new layout.
- LAB_FORMAT.md, SERIES_DESIGN.md and WORKBOOK_ICD.md describe the new layout; this ADR is the
  source of truth until they are updated.
