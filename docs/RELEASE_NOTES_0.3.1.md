# PYITE 0.3.1: every lesson, rewritten to explain why

*Monday, December 28, 2026*

PYITE (**Protocols You Investigate Through Emulation**) is a free, open-source lab for learning how
networks and the systems on them really work. Each lab builds a small network of real router, server and
phone software on your own computer, shows you what happens on the wire, and checks your work against
what the systems actually do.

Version 0.3.1 adds no new subjects. It goes back over everything that is already there. All eleven
subjects, every module, and 1,179 of the 1,180 labs and reading lessons were reworked so that each
lesson reads more like a good textbook: it explains *why* a protocol or tool works the way it does, not
only how to use it, and every fact in it was checked.

## Every lesson goes deeper

- **The why, and where it came from.** For each mechanism a lesson now says what problem it solves, what
  it costs, why it was designed that way, and how it came about (where SSH came from and what it
  replaced, for example), through every subject.
- **What you'll be able to do, up front.** Every lab and lesson opens with a short box under its title
  that lists what you'll be able to do when you've finished, in the web UI and in the VS Code guide.
  Troubleshooting labs leave the box out, because an objective there could give a fault away.
- **What you need first, in words.** 1,176 lessons now start with a section that says, in plain words,
  what you should already know and where to learn it (978 had one in 0.3.0).
- **Background.** 896 lessons gained a Background section that sets the scene before the hands-on part.
- **A Summary and Key terms at the end.** 1,166 lessons now close with a Summary and a list of Key terms,
  so you can check what you learned and come back to it later. None had one in 0.3.0.
- **Room to explain.** Lessons no longer have a total word limit, so a hard topic can take the space it
  needs. Each paragraph is still kept short.

## Every fact checked

Each module's text was read in full and checked against its sources, such as the RFCs, the projects'
own documentation and the labs' own output. Wrong or unsourced claims were corrected,
given a source, or taken out. Commands and outputs shown in the workbooks were checked against what the
labs really print, and some were run again to replace outputs that had gone stale. In total, 645 issues
in the project's tracker were fixed in this release.

## Fixes you might notice

- **Troubleshooting labs give less away.** In every subject, objectives, hints and workbook lines that
  named the fault were rewritten: a hint now points to a method, not to the place the fault is.
- **Objectives, hints and summaries match their lessons.** Each module's were checked against what its
  labs actually teach and corrected where they didn't.
- **Labs that waited without saying why** now say so: when a lab start or stop has to wait for another
  lab's start to finish, `labctl` tells you what it is waiting for.
- **About 20 labs no longer report "setup failed" by mistake.** Since 0.3.0 a lab reports a node whose
  setup failed. A setup line that removes a default route the node no longer has was wrongly counted as a
  failure. It no longer is (#2729).
- **Lab fixes from the review,** among them: a firewall SYN-proxy lab that now clears the flood's half-open
  connections, a hardening check that can no longer pass before the router refuses root logins, an incident
  lab's edge router announcing the full /24 to its second provider, flow-record timings taken from a
  clean run, and RFC links that jump to the right section.


## Lesson videos are paused

The narrated lesson videos from 0.3.0 are being recorded again with a new voice. The old recordings have
been withdrawn, so no lesson shows a video until the new ones are ready. They'll come in a later update;
nothing else in PYITE depends on them.

## How to update

**Already on 0.3.0?** In your PYITE folder, run `git pull`, then `./vm/up.sh` again (on Windows, run
`up.ps1` again). [INSTALL.md](INSTALL.md#frr-only-sizes-and-updates) has the details.

**New to PYITE?** Follow [INSTALL.md](INSTALL.md) for your system, then open the web UI at
<http://localhost:8080>. The [0.3.0 notes](RELEASE_NOTES_0.3.0.md) describe what's in the course.

## Known issues

All the known issues listed in the [0.3.0 notes](RELEASE_NOTES_0.3.0.md#known-issues) are still open.
The same "beta" notes apply too: macOS is the supported host, and Linux and Windows are experimental.

Report problems in the [GitHub issues](https://github.com/Meetostikku/pyite/issues), with the lab id and
the output of `labctl --version`. The [changelog](../CHANGELOG.md) lists every change.
