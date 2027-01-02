# Fix the runbook in a pull request, with the team's runbook lint

## Introduction

**Where the module stands.** `rb-primer` told the module's story, and `rb-run-follow` showed how a runbook
goes stale: priya's runbook named a prefix list that a change had renamed, and following it found the step
that no longer matched. That fixed the router, not the runbook.

**The problem this lab is about.** A runbook is a document, and a document changes the way code does: by
someone editing it, with nobody checking. This lab treats the runbook like code. The change is a pull
request; a program, the **lint**, checks that the runbook still has every part a reader needs; and a
colleague reviews it before it can merge. The lint can't tell whether a command is right, only whether the
runbook gives its reader a way to notice when it isn't.

**Where the word came from.** "Lint" is older than runbooks. S. C. Johnson's paper *Lint, a C Program
Checker*, dated July 26, 1978 and collected in volume 2 of the Seventh Edition Unix manual, describes a command that
examines C programs, "detecting a number of bugs and obscurities" ([Johnson, Lint, a C Program
Checker](https://wolfram.schneider.org/bsd/7thEdManVol2/lint/lint.html)). The team's `rb-lint` borrows
the name for the same kind of job: it reads a runbook without running it.

**Where this lab fits.** This is the second of five labs in the `rb-run` series. It picks up where
`rb-run-follow` left off. Next, `rb-run-write` has you write a new runbook, which sam's bot then follows
literally, the other half of what a lint can't check.

## Before you start

- `rb-run-follow`: you followed `runbooks/isp-prefix-missing.md` for priya's ticket, fixed `edge2`, and noted in
  `~/runbook-run.md` that step 3 no longer matches. This lab fixes the runbook itself.
- `rb-primer`: the parts of a runbook and what each is for. This lab puts them under a lint.
- `cicd-primer`: pull requests, checks and runners in Gitea. Here they guard a document instead of code.
  You should be able to make a branch, commit and push with Git.

## Scenario

`edge2` is fixed and priya's ticket has your note, but the runbook still names `TO-ISP2`, and the next person
who follows it meets the same dead end. The runbook lives in `netops/network`, whose `main` is protected: every
change is a pull request, the workflow `runbook-lint` checks the layout of every runbook it touches, and one
approval is needed to merge. sam reviews runbook changes; his bot runs the same lint and approves only when it
passes. You fix the stale step, make step 4 safe, add what the lint says is missing, and get it merged.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | your workstation: your clone of `netops/network` in `/root/network`, the tools `rb-lint` and `pr`, your Gitea token in `~/.config/gitea/token` | `eth1` `192.168.0.10/24` |
| `git` | Gitea on `http://git:3000/`, its Actions runner (account `ci`), and the colleagues' bots (pyite-bots) | `eth1` `192.168.0.11/24` |
| `edge2` | FRRouting (FRR) 10.4, the router the runbook is about; fixed in `rb-run-follow` | `eth1` `192.168.0.2/24`, `eth2` `100.64.2.1/31` |

The rest of Copperleaf's network (`edge1`, the cores, the Internet Service Providers (ISPs) `isp1` and `isp2`, the
web servers and the customer probes) runs as `rb-run-follow` left it; `rb-run-follow`'s Scenario has every address.

## Concepts for this lab

### What rb-lint checks, and why each rule exists

A **lint** is a program that checks how a file is written, not whether what it says is true. `tools/rb-lint.py`
reads a Markdown runbook and checks its *structure*, never its commands. On `ctl` it is
installed as `rb-lint`; its own help (`rb-lint --help`) lists the rules. Each rule is there because one part of
a runbook answers a question the person following it would otherwise have to guess (`rb-primer`, "The parts of
a runbook"):

| Rule | The question it protects | What goes wrong without it |
|---|---|---|
| eight `##` sections: Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation, Owner, each present once and not empty | is this the right runbook, may I start, how do I know it worked, how do I undo it, who do I call | the reader decides alone at the worst moment |
| steps numbered `### 1. title`, `### 2. title`, … in order | where am I, and what did "go to step 4" mean | branches point at the wrong step |
| every step has a ` ```sh ` block | what exactly do I type | the reader paraphrases a command |
| every step has a line "Expected output" and then a ` ```text ` block | what should I see when all is well | nothing to compare with, so no way to notice a stale step |
| at least one decision point: a line starting `**If**` inside Steps | what if I see something else | the reader improvises, or stops for no reason |
| `Owner: <name>` and `Last tested: YYYY-MM-DD` | who keeps it true, and when was it last proven | nobody knows whether to trust it |

It prints one line per problem, `FILE:LINE: what is wrong`, and exits with 0 when every file passes, 1 when one
has a problem.

The lint is deliberately narrow. It can't know that `TO-ISP2` was renamed: only following the
runbook showed that. What it can do is make sure that every runbook has the parts that let a reader *notice*
that kind of problem, and know what to do next. In `rb-run-write`, sam's bot follows a runbook literally to check
the other half.

### Decision points and escalation, written so they can be followed

A **decision point** is a fork written as a condition: "**If** you see this, do that." Diátaxis, the
documentation framework the primer uses, describes a how-to guide's sequence as one that may "fork and
overlap", written as "If you want x, do y" (`rb-primer`, "The parts of a runbook"). In a runbook the condition is
always about output: name what the reader sees, and say where to go: another step, Verify, or Escalation.

The **Escalation** section is where every "stop" leads. It answers three things: *when* to stop (a step prints
something no expected output or decision point names, or Verify fails), *who* to call and in what order, and
*what to tell them* (the ticket, the step, what it printed). Without it, "stop" in a decision point is an
instruction nobody can carry out at 3 a.m. Copperleaf's published `contacts.md` gives the order: "lee (on call),
then sam", and the ISPs' Network Operations Centers (NOCs).

### A pull request with a check and a required review

`main` of `netops/network` is protected (Gitea branch protection, set when the lab started): no direct push, one
approval from someone other than the author, approvals dismissed when new commits arrive, and a review that
requests changes blocks the merge until its reviewer reviews again (Gitea docs, Protected branches). Two things
read every pull request that touches `runbooks/`:

- **The check.** `.gitea/workflows/runbook-lint.yaml` runs on `pull_request` for changes under `runbooks/` (and to
  the lint itself). Its one job, `lint`, checks out the commit under test and runs `python3 tools/rb-lint.py
  runbooks/` on the runner. Gitea shows the result on the commit as the status `runbook-lint / lint
  (pull_request)` (`cicd-reading-workflows` reads workflows like this one).
- **The review.** pyite-bots plays sam. When a pull request is opened or updated, his rule runs `rb-review
  <head commit>` on `ctl`: `rb-lint` on each runbook the pull request changes, in sam's own clone. Exit 0: he
  approves. Anything else: he requests changes and quotes the lint's output.

A bot that approves on a green lint is a structure check with a name on it, not a human review; the Security
lens comes back to that.

## Part 1 — What the lint says about the runbook

### The idea

The runbook passed a review in October without a lint: `runbook-lint` arrived in November (`git log` shows sam's
commit of 2026-11-20). So nobody has run it against this file yet. Start where the workflow will: run the lint on
`ctl`, on `main`'s copy.

**Predict.** You know the file has a stale step. Will `rb-lint` report it?

```bash on:ctl
cd /root/network && git switch main && git pull -q --ff-only
git log --format='%as %an %s' -- runbooks/ tools/rb-lint.py
rb-lint runbooks/isp-prefix-missing.md; echo "rc=$?"
```

| Part | What it does |
|---|---|
| `git pull -q --ff-only` | bring your `main` up to date with Gitea's, only by moving forward |
| `git log --format='%as %an %s' -- runbooks/ tools/rb-lint.py` | who changed the runbooks and the lint, and when (`%as`: the author's date) |
| `rb-lint runbooks/isp-prefix-missing.md` | the layout check, the same script the workflow runs |
| `echo "rc=$?"` | its exit code: 0 passes, 1 has problems |

```show
title: "rb-lint on main's copy of the runbook"
text: "Two problems, both structural. The stale TO-ISP2 is not one of them."
simplifies: "The git log shows the two commits that touch these files; the lint's two long lines are cut at ..., the whole output is under What happened."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "rb-run on the Yoga VM (rbf), ctl, Dec 24: main's runbook as rb-run-fix starts"}
simulate:
  - caption: "The runbook came first, in October; the lint came in November. Nobody has linted this file before."
    run:
      cmd: "git log --format='%as %an %s' -- runbooks/ tools/rb-lint.py"
      out: |
        2026-11-20 sam runbook-lint: every runbook gets the same sections, checked on each pull request
        2026-10-14 priya runbooks: isp-prefix-missing, from Monday's isp2 incident
      hl: {"2026-11-20 sam": info, "2026-10-14 priya": info}
  - caption: "rb-lint finds no Escalation section: the runbook says nothing about who to call. The line number is the end of the file, where the section is missing."
    run:
      cmd: "rb-lint runbooks/isp-prefix-missing.md; echo \"rc=$?\""
      out: |
        runbooks/isp-prefix-missing.md:101: missing section '## Escalation' (every runbook has: ...)
        runbooks/isp-prefix-missing.md:18: Steps has no decision point: a line that starts with **If** ...
        runbooks/isp-prefix-missing.md: 2 problems
        rc=1
      hl: {"missing section '## Escalation'": bad}
  - caption: "And no decision point: not one step says what to do when its output is not the expected one. Line 18 is the Steps heading. Exit code 1."
    run:
      hl: {"Steps has no decision point": bad, "rc=1": bad}
```

### What happened

```text
runbooks/isp-prefix-missing.md:101: missing section '## Escalation' (every runbook has: Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation, Owner)
runbooks/isp-prefix-missing.md:18: Steps has no decision point: a line that starts with **If** and says what to do when a step's output is not the expected one
runbooks/isp-prefix-missing.md: 2 problems
```

The Predict: no. Every step has a command and an expected output, so the stale step 3 is, structurally, a
perfect step. The lint checks that the runbook *can* be followed and checked; whether its picture of the network
is still true takes a person following it, or a program that runs each step exactly as
written (a literal follower, in the next lab).

That is also why the two problems it does find
matter for this ticket. In `rb-run-follow`, step 3's output matched nothing, and the runbook had no line telling
you what to do then: no `**If**` for it, and no Escalation section to go to. You worked it out from the change
history. The lint asks for exactly the two parts that would have told you.

Step 2's text, "when it is missing, step 3 shows why", is a fork too, in prose. The lint counts only lines that
start with `**If**`, so that every fork looks the same and a reader scanning a step at night finds it.

```quiz
question: "rb-lint passes a runbook. What does that tell you?"
choices:
  - text: "It has every part a reader needs, laid out the same way; not that its commands still match the network"
    correct: true
    why: "The lint reads structure only; stale step 3 passed it. Following the runbook tests the content."
  - text: "Every command in it works on today's network"
    why: "The lint never runs a command; the stale TO-ISP2 step is structurally perfect."
  - text: "It was tested recently"
    why: "The lint checks that a Last tested date is there and is a date, not that it is recent."
```

## Part 2 — Fix the stale step, and make step 4 prove itself

### The idea

Fix the content first, on a branch, and open the pull request with only that, so you see how the check and
sam answer a runbook that still fails the lint. Three changes:

1. **The name.** `TO-ISP2` becomes `ISP-OUT` everywhere (steps 3 and 4).
2. **Step 3 reads which list the session uses**, not only the list by name. If the list is renamed again, the
   first expected line, `neighbor 100.64.2.0 prefix-list ISP-OUT out`, is what fails to match.
3. **Step 4 shows its own result.** Its expected output was empty, so a change to the wrong list "matched"
   (`rb-run-follow`, Part 2). Now the step shows `ISP-OUT` after the change, and its expected output is the
   corrected rule.

**Task 1.** Make a branch, rename the list, and edit steps 3 and 4:

```bash on:ctl
cd /root/network && git switch -c fix-runbook
sed -i 's/TO-ISP2/ISP-OUT/g' runbooks/isp-prefix-missing.md
git diff --stat
nano runbooks/isp-prefix-missing.md
```

| Part | What it does |
|---|---|
| `git switch -c fix-runbook` | a new branch from `main`, and you on it |
| `sed -i 's/TO-ISP2/ISP-OUT/g' FILE` | replace every `TO-ISP2` with `ISP-OUT` in the file itself (`-i`: in place; `g`: every match on a line) |
| `git diff --stat` | how many lines changed: the five that named `TO-ISP2` (three in step 3's expected output, step 3's command, and step 4's command) |
| `nano FILE` | an editor in the terminal: Ctrl+O saves, Ctrl+X leaves (`vi` works too) |

In the editor, step 3's ` ```sh ` block gets a first line, so that it holds two commands:

```text
ssh edge2 'show running-config' | grep 'neighbor 100.64.2.0 prefix-list'
ssh edge2 'show ip prefix-list ISP-OUT'
```

and its "Expected output" line and block start with the session's line:

```text
Expected output (the session to isp2 filters what it sends through ISP-OUT, and ISP-OUT permits our /24):
```

```text
  neighbor 100.64.2.0 prefix-list ISP-OUT out
ZEBRA: ip prefix-list ISP-OUT: 1 entries
...
```

(the `...` here stands for the rest of the block as `sed` left it: keep those lines). Step 4's ` ```sh ` block
gets a second command after the configuration, and its expected output is no longer empty:

```text
ssh edge2 'configure terminal
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24'
ssh edge2 'show ip prefix-list ISP-OUT'
```

```text
Expected output (FRR takes the rule without a word; then the list shows it):
```

```text
BGP: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
```

Lint it, commit it, and open the pull request:

```bash on:ctl
rb-lint runbooks/isp-prefix-missing.md
git commit -am "isp-prefix-missing: ISP-OUT, and step 4 shows the list it changed"
pr open "isp-prefix-missing: the renamed list, a safe step 4, decision points and an escalation"
```

| Part | What it does |
|---|---|
| `git commit -am "…"` | commit every change to files Git already tracks (`-a`) with this message (`-m`) |
| `pr open "TITLE"` | `ctl`'s helper: push the branch and open a pull request into `main` through Gitea's application programming interface (API); `cat /usr/local/bin/pr` shows how |

Why does an expected output of two lines make step 4 safe, when the configuration command is the same? Because the person
following it now compares something. If `ISP-OUT` were renamed again, the configuration line would create a new
list, as in `rb-run-follow`, and the `show` of `ISP-OUT` would print `% Can't find specified prefix-list` instead
of the corrected rule: a mismatch, at the very step that went wrong, before step 5 sends anything to `isp2`.

```show
title: "Step 4, before and after"
text: "The same configuration line; the difference is what the step expects to see."
simplifies: "Only step 4's command and expected output; the rest of the runbook is unchanged by this edit."
scene:
  - type: terminal
    id: old
    host: "step 4 on main (priya, 2026-10-14)"
    prompt: "$"
    from: "netops/network main, runbooks/isp-prefix-missing.md"
  - type: terminal
    id: new
    host: "step 4 on fix-runbook"
    prompt: "$"
    from: "fix-runbook, runbooks/isp-prefix-missing.md (the file, not a run)"
simulate:
  - caption: "Before: one configuration command, and an expected output that is empty. Any accepted command 'matches', including one that creates a new list."
    run:
      old:
        cmd: |
          ssh edge2 'configure terminal
          ip prefix-list TO-ISP2 seq 10 permit 198.51.100.0/24'
        out: "Expected output (nothing: FRR prints nothing when it takes a command)"
        hl: {"nothing": bad}
  - caption: "After: the right name, and the same configuration line. FRR still takes it without a word."
    run:
      new:
        cmd: |
          ssh edge2 'configure terminal
          ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24'
        out: ""
  - caption: "Then a show of the list straight after the change. The expected output is the corrected rule, so the step proves it changed the list the session uses."
    run:
      new:
        cmd: "ssh edge2 'show ip prefix-list ISP-OUT'"
        out: |
          Expected output (FRR takes the rule without a word; then the list shows it):
          BGP: ip prefix-list ISP-OUT: 1 entries
             seq 10 permit 198.51.100.0/24
        hl: {"seq 10 permit 198.51.100.0/24": ok}
```

### What happened

```text
runbooks/isp-prefix-missing.md:106: missing section '## Escalation' (every runbook has: Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation, Owner)
runbooks/isp-prefix-missing.md:18: Steps has no decision point: a line that starts with **If** and says what to do when a step's output is not the expected one
runbooks/isp-prefix-missing.md: 2 problems
```

`pr open` prints one line: the new pull request's number and title, its branches (`fix-runbook -> main`) and
its link in Gitea. From a run of this lab (Dec 24, 2026), `pr checks 1` a few seconds later:

```text
pull request #1, head bc66913491:
  check  runbook-lint / lint (pull_request): failure (Failing after 0s)
  review sam: REQUEST_CHANGES on bc66913491
```

sam's words are in his review, not in a comment, so `pr comments 1` prints nothing; Gitea shows the review on
the pull request's page. In that run it read:

```text
rb-lint doesn't pass at bc66913491:
…
runbooks/isp-prefix-missing.md:106: missing section '## Escalation' (every runbook has: Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation, Owner)
runbooks/isp-prefix-missing.md:18: Steps has no decision point: a line that starts with **If** and says what to do when a step's output is not the expected one
runbooks/isp-prefix-missing.md: 2 problems
…
```

The content is right and the lint still fails: the two problems from Part 1 are still there, at new line
numbers. Within seconds the runner has run `runbook-lint` on your commit, and sam's bot has run the same lint
and asked for changes, quoting what it said. The protected `main` now refuses a merge twice over: no approval,
and an official request for changes.

```quiz
question: "Why did sam's bot request changes on a pull request that fixes the stale step?"
choices:
  - text: "Its rule runs rb-lint on the changed runbook, and rb-lint still finds no Escalation section and no decision point"
    correct: true
    why: "The bot checks structure, the same way the workflow does; the content fix doesn't add the missing parts."
  - text: "Because the runbook-lint workflow failed, and the bot copies the workflow's result"
    why: "The bot runs rb-review on ctl itself; it reaches the same verdict from the same lint, independently."
  - text: "Because the sed replaced too many names"
    why: "sed changed only TO-ISP2; rb-lint never looks at names."
```

## Part 3 — Decision points, escalation, and the merge

### The idea

Now add what the lint asks for, and say in each `**If**` where to go. Three decision points cover what
`rb-run-follow` actually ran into, and one line in Escalation says what "go to Escalation" means.

**Task 2.** Add the decision points and the Escalation section, set Last tested, and push to the same branch.
In the editor, after step 1's expected output block:

```text
**If** the line shows a state (Active, Idle, Connect) instead of a number: the session is not Established, and
this runbook doesn't fix that. Go to Escalation.
```

After step 3's expected output block:

```text
**If** the `out` line names another list, or `show ip prefix-list` prints `% Can't find specified prefix-list`:
the runbook is out of date. Don't run step 4: it would create a new list that no session uses. Go to Escalation.

**If** ISP-OUT's seq 10 permits anything but 198.51.100.0/24: that is the fault. Note the rule as it is (Rollback
needs it), then go to step 4.
```

Before `## Owner`:

```text
## Escalation

Stop and escalate when a step prints something that is neither its expected output nor named in an **If** line,
or when Verify fails. Network on call: lee, then sam (netops/docs, contacts.md). Tell them the ticket, the step
you stopped at and what it printed. When step 2 shows edge2 sends our /24 and isp2 still doesn't have it, the
problem is on isp2's side: call isp2's NOC, noc@isp2.example, +1 555 0102, circuit 100.64.2.0/31.
```

And in `## Owner`, `Last tested:` becomes today's date, the day you followed it in `rb-run-follow` (`date +%F`
prints it). Then:

```bash on:ctl
rb-lint runbooks/isp-prefix-missing.md
git commit -am "isp-prefix-missing: decision points and an escalation section"
git push -q
pr checks 1
```

| Part | What it does |
|---|---|
| `git push -q` | send the new commit to `fix-runbook` on Gitea: the pull request updates, and the check and sam run again |
| `pr checks 1` | the checks and reviews on pull request 1, newest commit first (`pr list` gives the number if yours differs) |

```show
title: "One pull request, two commits: the check and sam answer each"
text: "Step through Tasks 1 to 3."
simplifies: "The runner's checkout, the commit statuses' updates and the bot's polling (every 3 seconds) are left out."
scene:
  type: ladder
  parties: [{you: "you (ctl)"}, {gitea: Gitea}, {runner: "runner (ci)"}, {sam: "sam (bot)"}]
simulate:
  - caption: "Task 1: you push fix-runbook and open the pull request. Gitea starts runbook-lint for it, because it changes runbooks/."
    send:
      - {from: you, to: gitea, label: "push, POST /pulls"}
      - {from: gitea, to: runner, label: "job lint", at: 0.8}
  - caption: "The runner's rb-lint finds the two problems and the check fails; sam's rule sees the new pull request, runs rb-review on ctl, and requests changes with the lint's output."
    send:
      - {from: runner, to: gitea, label: "runbook-lint: failure", color: "#c92a2a"}
      - {from: sam, to: gitea, label: "REQUEST_CHANGES", color: "#c92a2a", at: 0.8}
  - caption: "Task 2: you push the decision points and Escalation. The pull request updates; the check runs again and passes."
    send:
      - {from: you, to: gitea, label: "push (2nd commit)"}
      - {from: gitea, to: runner, label: "job lint", at: 0.8}
      - {from: runner, to: gitea, label: "runbook-lint: success", color: "#2b8a3e", at: 1.6}
  - caption: "sam's rule sees the update, rb-review exits with 0, and he approves the new commit. His approval replaces his request for changes."
    send:
      - {from: sam, to: gitea, label: "APPROVED", color: "#2b8a3e"}
  - caption: "Task 3: you merge. Gitea checks the protection rule (one approval on the last commit, no open request for changes) and moves main."
    send:
      - {from: you, to: gitea, label: "POST /pulls/1/merge"}
      - {from: gitea, to: you, label: "200 merged", color: "#2b8a3e", at: 0.8}
```

### What happened

From a run of this lab (Dec 24, 2026), `pr checks 1` after Task 2:

```text
pull request #1, head cd4680816f:
  check  runbook-lint / lint (pull_request): success (Successful in 0s)
  review sam: REQUEST_CHANGES on bc66913491
  review sam: APPROVED on cd4680816f
```

The check now reads the second commit, and so does sam's newest review. The request for changes stays in the
list, on the first commit; Gitea's record of it says dismissed. His approval said: "Read it; the
runbooks pass rb-lint at cd4680816f. Approved."

**Task 3.** Merge the pull request, bring your `main` up to date, and lint `main`'s copy, which is the copy the
next person follows:

```bash on:ctl
pr merge 1
git switch main && git pull -q --ff-only
rb-lint runbooks/isp-prefix-missing.md
```

```text
merged #1
runbooks/isp-prefix-missing.md: ok
```

`pr merge` asks Gitea to merge with a merge commit and retries while the approval is missing; here it went
through at once. Gitea checked the rule the protection sets: one approval on the last commit and no open request
for changes.

The runbook on `main` now names the real list, reads which list the session uses before changing
it, shows what step 4 changed, says what to do at each fork that `rb-run-follow` met, and says who to call. Its
Last tested date is today's, because you followed every step of it today.

```quiz
question: "After your second push, sam's earlier request for changes was on the old commit. Why did the merge still need his new review?"
choices:
  - text: "A request for changes keeps blocking until that reviewer reviews again; his approval of the new commit replaced it"
    correct: true
    why: "block_on_rejected_reviews keeps an official request for changes in force; a later review by the same person supersedes it."
  - text: "Because any approval from before the last push is dismissed, and his request was an approval"
    why: "A push dismisses earlier approvals (dismiss_stale_approvals), not requests for changes; those stay in force until their reviewer reviews again."
  - text: "It didn't: the green check alone allowed the merge"
    why: "main's protection asks for one approval; a check that passes is not an approval."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: how the check and the bot read the same file</summary>

- The workflow lints every runbook in `runbooks/` (`python3 tools/rb-lint.py runbooks/`), at the pull request's
  commit; sam's `rb-review` lints only the runbooks the pull request changes against `main`
  (`git diff --name-only --diff-filter=AM origin/main...<commit> -- 'runbooks/*.md'`). On this repository the two
  agree; on one with an older, broken runbook the workflow would fail where sam approves.
- The workflow also runs when `tools/rb-lint.py` itself changes, so a pull request that loosens the lint is
  checked by the loosened lint. That is a reason for the review, not the check, to be the gate on that file.
- `rb-lint` exits with 2 when a file can't be read; `rb-review` exits with 2 when the commit isn't a commit id.
  sam's bot treats every exit code but 0 as "request changes".

</details>

## Summary

- The lint checks a runbook's structure, never its commands, so the stale step 3 passed it; only following the runbook showed that it was wrong.
- Each part the lint asks for protects a question the reader would otherwise guess at, from what to type to whom to call.
- You renamed the list in the runbook and made step 3 read which list the session uses, so another rename would show as a mismatch.
- You made step 4 show the list it changed, so its expected output proves the change landed.
- A decision point names the output the reader sees and says where to go; Escalation says when to stop, whom to call and what to tell them.
- The change went through a pull request: the check and sam's bot refused the first commit, then passed the second.
- A request for changes blocks the merge until the same reviewer reviews again; a passing check is not an approval.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Lint | a program that checks how a file is written, not whether what it says is true | What rb-lint checks, and why each rule exists |
| Decision point | a fork written as a condition: if you see this output, do that | Decision points and escalation, written so they can be followed |
| Escalation section | when to stop, whom to call and what to tell them | Decision points and escalation, written so they can be followed |
| Protected branch | a branch that takes no direct push and needs an approval to merge | A pull request with a check and a required review |
| Check | a workflow's result on a commit, shown on the pull request | A pull request with a check and a required review |
| Request for changes | a review that blocks the merge until its reviewer reviews again | A pull request with a check and a required review |
| Expected output | what a step prints when all is well; on a change step it has to show the result, not nothing | Part 2 — Fix the stale step, and make step 4 prove itself |

## Verify

```console
labctl check rb-run-fix
```

## Security lens

- sam's approval is a bot's: it proves the layout passed, not that a person read the commands. A runbook is a
  set of commands someone will paste into production routers; a pull request could add
  `ssh edge2 'configure terminal` / `no router bgp 64500'` as a step with a fine expected output, and the lint
  would pass it. Changes to `runbooks/` deserve a human reviewer too.
- Who merged what is on record: `curl -sS -H "Authorization: token $(cat ~/.config/gitea/token)"
  "http://git:3000/api/v1/repos/netops/network/pulls?state=closed" | jq -r '.[] | "\(.number) \(.merged_by.login) \(.title)"'`
  lists each merged pull request with who merged it.
- The lint itself is in the repository. A change to `tools/rb-lint.py` runs the changed lint on itself (see the
  fold above); protect it with a review rule of its own, or a code owner, so the gate can't be loosened in the
  same pull request that needs it loosened.

## Further consideration

- The lint checks that a Last tested date is a date, not how old it is. Should it fail a runbook not tested for
  six months? What would that make people do, and is that what you want?
- Decision points name what the reader sees. Which of today's runbook's decision points could a literal follower
  like `rb-follow` evaluate, and which need a person to judge?

## Reference

- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): required
  approvals, dismissing stale approvals, blocking on rejected reviews (Concepts; Part 3).
- [Gitea docs, Gitea Actions overview](https://docs.gitea.com/usage/actions/overview): workflows in
  `.gitea/workflows`, run by a registered runner on repository events (Concepts).
- [Diátaxis, How-to guides](https://diataxis.fr/how-to-guides/): a sequence that may "fork and overlap", written
  as "If you want x, do y" (Concepts, decision points).
- [S. C. Johnson, Lint, a C Program Checker (July 26, 1978), Seventh Edition Unix manual, vol. 2](https://wolfram.schneider.org/bsd/7thEdManVol2/lint/lint.html):
  the command that examines C programs, "detecting a number of bugs and obscurities" (Introduction).
- `rb-primer`: the parts of a runbook and the question each answers; following a runbook: match, branch, or stop
  (Concepts; Parts 1 and 3).
- `netops/network`, `tools/rb-lint.py` and `runbooks/README.md`: the team's rules, as the lint enforces them
  (Concepts; Part 1).
