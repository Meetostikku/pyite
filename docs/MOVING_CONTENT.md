# Moving and renaming content

Labs, series and modules move: a module goes to another subject area, a series to the module where it
fits better, a lab gets a clearer name. This page says what to change so that learners keep their
progress and nothing links to a lab that isn't there. The format behind it is in
[LAB_FORMAT.md](LAB_FORMAT.md) ("Order comes from lists") and [WORKBOOK_ICD.md](WORKBOOK_ICD.md) §2.

## What stays the same, and what follows the path

| | Comes from | When you move or rename |
|---|---|---|
| **uid** (`uid:` in lab.yaml, series.yaml, module.yaml) | written once when the lab is made | never changes. Progress, check-in results and imported packs are kept under it, so they carry over |
| **id** (`ospf-lsdb-spf`), what `labctl`, links, containers and file names use | the module's `track:` plus the folder name | changes when the folder name or the module's track changes. Keep the old id in `aliases:` |
| **Order** | the `modules:`, `labs:` and `steps:` lists | follows the list line you move |
| **Area** (Networking, Linux, ...) | the area whose `modules:` list in `labs/areas.yaml` names the module | follows the module's line |

So a move is mostly folders and list lines. The work is in what *names* the lab: links in workbooks,
check-in questions, video entries and generated files.

## Move a module to another area

Move the module's key from one area's `modules:` list to the other's, in `labs/areas.yaml`, at the place
it belongs in that area's order. Nothing else changes: ids, uids and progress stay. Then check the module's
`after:` (the "do this module first" hint in module.yaml) still makes sense in its new area, and update
text that calls it part of the old subject ("the Networking course").

## Move a lab or a series to another module

1. **Move the folder**, with `git mv` so history follows it:
   `git mv labs/<old-module>/<folder> labs/<new-module>/<folder>`.
2. **Move its list line**: take it out of the old module's `labs:` in module.yaml and add it to the new
   module's, where it belongs in the course order (before the first lab that builds on it).
3. **Keep the id, or keep the old one as an alias.** If the new module has the same `track:` as the old one,
   the id doesn't change. If it has another track, the id changes: add the old id to the lab's (or the
   series') `aliases:` so old links and `labctl start <old-id>` still work. A new module can also take the
   old module's track on purpose, so a whole group of labs keeps its ids (the Automation modules split from
   one module this way).
4. **Move its FRR version** too, if it has one: the same folder under the new module's `-frr` module (for
   example `labs/ospf-frr/`), and its line there. The FRR module must exist; it has the original's track and
   `id_suffix: frr`.
5. **Move its check-in questions.** A question in `labs/_checkins/<module>.yaml` whose `lab:` is the moved
   lab belongs to the new module's check-in now. `labctl validate` fails a pool with fewer than `ask:` + 2
   questions (aim for about 1.5 times `ask:`), so write new ones if the old module's pool runs short.
6. **Write the generated files again**: `labctl/labctl clab <new-id> --write` writes the containerlab file
   (named after the id) and its VS Code lab guide. If the id changed, `git rm` the old `<old-id>.clab.yml`,
   its `.annotations.json` and `.clab.md`.
7. **Fix the text.** Search the workbooks for the old id and update cross-links (`grep -rn "<old-id>" labs docs`);
   aliases keep the old links working, but a reader should see the current name. Read the moved lab's own
   text for "this module", "lab 4" or "in the last module", which no tool catches.

## Rename a lab

Rename its folder (`git mv`) and its list line together, add the old id to `aliases:`, and do steps 6 and 7
above. If the lab has lesson videos, rename its key in `videos.yaml` (`lessons:` is keyed by the lab id);
the file keys themselves can stay as they are.

## Check before the pull request

```bash
labctl/labctl validate
```

`validate` fails a folder that isn't listed, a list line with no folder, a uid or id claimed twice, and a
generated file that is out of date. Then run `scripts/dev/precheck.sh`.

## Learners

Nothing to do for them. Their progress is kept by uid, so a moved or renamed lab shows as done where it was
done, and a module's check-in result follows the module. A browser keeps its open and folded panels by
module key, so a learner may see a module unfolded once after it moves.
