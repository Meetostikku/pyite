# Lab packs

Your own labs, and sets of labs you import from someone else, live here, one folder per pack.
Everything in this folder except this README is ignored by git.
The layout is described in [ADR-0013](../docs/adr/0013-lab-layout-and-packs.md).

```
packs/
  my/                      your own labs: the lab builder and `labctl new <slug>` save here
    pack.yaml              id: my
    01-labs/
      module.yaml          track: ""  (ids are my.<slug>)
      01-triangle/         id: my.triangle
  acme/                    an imported pack: copy its folder here
    pack.yaml              id: acme, title, version, license, after: 09-internet-edge
    01-peering/
      module.yaml          title, track: peering
      01-ixp-basics/       id: acme.peering-ixp-basics
        lab.yaml           no id:, module: or order: (they come from the folders)
```

- **Order** is the two-digit folder numbers: module, then lab (or series), then series step.
  Gaps are fine, so you can insert a lab without renumbering.
- **Ids** come from the path and carry no numbers: `<pack>.<track>-<slug>`. Moving a lab to a new
  number keeps its id, so learner progress survives. If you rename a slug, keep the old id in
  `aliases:`.
- **Where a pack appears**: after the built-in course, unless `pack.yaml` says `after: <module>`.
- **Packs elsewhere**: list extra folders that contain packs in `PYITE_PACKS` (colon-separated).
- **Sharing**: `labctl export <lab or pack>` writes one `.pyite.tgz` file (in the UI: Panels ▾ ▸
  Export this lab). `labctl import <file or https URL>` installs one (in the UI: ☰ Labs ▸ Import
  labs, which also lists, exports and removes your packs). Import shows the labs, validate's
  problems and any settings that reach outside the lab's containers before it installs anything.
  A lab runs its own scripts on its nodes: import packs only from people you trust.
- Check your work with `labctl validate`.
