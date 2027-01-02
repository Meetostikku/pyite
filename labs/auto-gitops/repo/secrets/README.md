# A password in the history: find it, rotate it, rewrite it out, keep it out

## Introduction

**What this lab is about.** `gitops-primer` told the story of GitOps, and explained why a secret that was ever
committed counts as published: Git keeps every version, so deleting the file in a new commit leaves the value in the
history, and in every clone made since. This lab meets that case on the router repository. A password sits in an old
commit, and you find it, replace it on the routers, rewrite it out of the history and add a check against the next one.

**Where it came from.** The password protects the Border Gateway Protocol (BGP) session between the routers with the
Transmission Control Protocol (TCP) MD5 signature option (Message Digest 5). It was defined in Request for Comments
(RFC) 2385, written by A. Heffernan of cisco Systems, August 1998 ([RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html)).
Its replacement, the TCP Authentication Option, was written by J. Touch (the Information Sciences Institute of the University of Southern California), A. Mankin (Johns Hopkins University) and R. Bonica (Juniper Networks), June 2010 ([RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html)).

**Where this lab fits.** This is the fourth hands-on lab of the GitOps module. It follows `gitops-repo-hooks`, whose
pre-commit setup gets a third hook here, and comes before `gitops-troubleshooting`.

## Before you start

- `gitops-repo-hooks`: pre-commit installed in your clone, two hooks on `main`.
- `gitops-primer`: why a secret that was ever committed counts as published.

You also need to know that a Git commit is named by a hash and points at its parent, and that a Border Gateway Protocol (BGP) session is the connection over which two neighboring routers exchange routes.

## Scenario

Reading old commits, you notice the r1–r2 BGP password in clear in one of alex's commits from November. The next commit moved it to the routers, but Git keeps every version: anyone who ever cloned the repository has the password. The repository is private, so nobody outside the team has seen it, but the rule is the same: a secret that was committed is a secret to replace.

You find the commit, give the routers a new password, rewrite the history so the old value is gone from Gitea, and add a hook so it doesn't happen again.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: `/root/routers` | `eth1` `192.168.0.10/24` |
| `git` | Gitea on `http://git:3000/` | `eth1` `192.168.0.20/24` |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001; its secrets in `/etc/gitops/secrets` | `eth1` `192.168.0.1/24`, `eth2` `10.0.1.0/31` |
| `r2` | FRR 10.4, AS65002; the same file | `eth1` `192.168.0.2/24`, `eth2` `10.0.1.1/31` |

The BGP session between r1 and r2 is protected by a Transmission Control Protocol (TCP) MD5 password (Message Digest 5).

## Concepts for this lab

### A TCP MD5 password

`neighbor 10.0.1.1 password …` makes FRR "set a MD5 password to be used with the tcp socket" to that peer (FRR docs, BGP). Every TCP segment of the session then carries a digest of the segment and the shared password (Request for Comments (RFC) 2385). A segment with a wrong or missing digest is dropped, so nobody without the password can reset or inject into the session. Both ends must hold the same value; change one end and the session stops until the other matches.

RFC 5925 (TCP Authentication Option, TCP-AO) is the newer replacement; the idea of a shared key on both ends is the same.

The problem TCP MD5 was written for is a forged packet, not a stolen secret. RFC 2385 opens with its motivation: to let BGP "protect itself against the introduction of spoofed TCP segments into the connection stream. Of particular concern are TCP resets." A reset ends the TCP connection, and the BGP session with it.

With the option, an attacker "would not only have to guess TCP sequence numbers, but would also have had to obtain the password", and the password "never appears in the connection stream" ([RFC 2385 §1](https://www.rfc-editor.org/rfc/rfc2385.html)). That last point is why this lab treats the value in Git as the leak: the wire never carries it, so the copies in files are what an attacker would go looking for.

The design paid for that protection in two places, and the RFC says so itself. Resets from a peer that doesn't know the key are ignored, and "Operationally this can be a problem since resets help BGP recover quickly from peer crashes" (§4.1). And the hash was fixed: since the memo was first issued, MD5 "has been found to be vulnerable to collision search attacks", but it stayed, because the option was already deployed and "there was no "algorithm type" field defined to allow an upgrade" ([RFC 2385 §4.4](https://www.rfc-editor.org/rfc/rfc2385.html)). The fold below says why the field was left out.

<details class="deeper"><summary>Going deeper: why TCP MD5 has no algorithm field</summary>

RFC 2385 left out an algorithm type field because that would have needed at least one more byte, and "it was felt at the time" that a 19-byte option would be "too much of a waste of the already limited option space" ([RFC 2385 §4.4](https://www.rfc-editor.org/rfc/rfc2385.html)).

The space really was tight: the TCP header leaves 40 bytes for options, and §4.3 adds up the opening segment, the one with the synchronize (SYN) flag, of a 4.4BSD (Berkeley Software Distribution) connection with the MD5 option to exactly 40, "which just makes it".

</details>

RFC 5925 obsoletes RFC 2385 and names what was missing. TCP MD5's simple keyed hash faced "escalating attacks on the algorithm itself", and it "lacks both key-management and algorithm agility" (RFC 5925 §1).

Its executive summary adds the consequence Part 2 of this lab shows: "key changes in TCP MD5 can lose segments in transit during the changeover", while TCP-AO adds a key ID so both ends can move to a new key with "zero segment loss" ([RFC 5925 §1.3](https://www.rfc-editor.org/rfc/rfc5925.html#section-1.3)).

### Rotate first, then clean

Once a value was pushed, you can't know who has it: every clone and every backup of the repository holds it. So the order is:

1. **Rotate**: give the secret a new value where it's used. The old value is now worthless. GitHub's guidance on removing sensitive data says the same: "first revoke or rotate the secret," and once it can no longer be used, rewriting history is often unnecessary (GitHub docs).
2. **Clean**: rewrite the history so the old value stops being handed out with new clones, and so nobody mistakes it for a current one.
3. **Prevent**: a check that refuses the next secret before it's committed.

Rewriting alone protects nothing: the clones made before it keep the value, and so do references the rewrite doesn't touch, such as Gitea's `refs/pull/<n>/head` for each pull request.

### Rewriting history with git filter-repo

A commit's hash covers its content and its parent's hash, so changing one old commit means writing new versions of it and of every commit after it. **git filter-repo** does that for a whole repository in one pass. `--replace-text <file>` takes a file of expressions, one per line, and replaces each one wherever it occurs in any file of any commit; `value==>replacement` chooses the replacement, otherwise it's `***REMOVED***` (git-filter-repo(1)).

Its manual describes what it does around the rewrite. It refuses to run in a repository that isn't a **fresh clone**, so a wrong command can't destroy work that exists nowhere else.

It turns the clone's `origin/*` branches into local branches, then **removes the `origin` remote**, so you can't push the new history by accident, or mix it with the old one. When it has finished it expires the reflogs (the clone's own record of the commits each branch has pointed at) and runs `git gc --prune=now`, so the old commits are gone from the clone.

Its section on sensitive data removal says the same as GitHub's docs: revoke or rotate the credential first, then clean the server and every other clone (git-filter-repo(1)).

Git itself ships an older tool, `git filter-branch`. Its own manual warns against it and recommends git filter-repo (git-filter-branch(1)).

The reasons are in that warning. filter-branch "has a plethora of pitfalls that can produce non-obvious manglings of the intended history rewrite", its performance is "glacially slow", and "These safety and performance issues cannot be backward compatibly fixed" ([git-filter-branch(1)](https://git-scm.com/docs/git-filter-branch)).

<details class="deeper"><summary>Going deeper: where git filter-repo came from</summary>

Elijah Newren wrote "An Introduction to git-filter-repo" for Git Rev News edition 54, on 21 August 2019 ([Git Rev News 54](https://git.github.io/rev_news/2019/08/21/edition-54/)), and its README opens the design rationale plainly: "None of the existing repository filtering tools did what I wanted" ([git-filter-repo README](https://github.com/newren/git-filter-repo)).

</details>

After the rewrite `main` on ctl and `main` on Gitea have no common recent history. Pushing it is a **force push**, one that Git refuses by default because the server's branch is not an ancestor of what you push, and that makes the server's branch lose commits ([git-push(1), the force option](https://git-scm.com/docs/git-push)). `main`'s rule forbids it for everyone.

Gitea's rule can allow pushes and force pushes for named users only (`enable_push_whitelist`, `enable_force_push_allowlist`; Gitea docs, Protected branches). You open the rule for yourself, push, and close it again at once.

## Part 1 — Find the commit

### The idea

`git log -S <string>` lists the commits that change how many times a string occurs: the commit that added it and the one that removed it ("pickaxe", git-log(1)). `--all` searches every reference, not only the current branch.

**Predict.** `git grep Rk7-bgp-2025` searches the working tree. Will it find anything?

**Task 1.** Find the commits that touch the value, and write the full hash of the first one to `/root/leak.txt`:

```bash on:ctl
cd /root/routers
git switch main && git pull --ff-only
git grep -n Rk7-bgp-2025 || echo "not in the current files"
git log --all --oneline -S Rk7-bgp-2025
git show --stat eaead08
git log --all -S Rk7-bgp-2025 --format=%H --reverse | head -n 1 > /root/leak.txt
cat /root/leak.txt
```

| Part | What it does |
|---|---|
| `git grep -n` | search the tracked files as they are now, with line numbers |
| `-S Rk7-bgp-2025` | only commits that add or remove an occurrence of the string |
| `--format=%H --reverse \| head -n 1` | full hashes, oldest first, keep the first |

### What happened

```text
not in the current files
9f2df30 Keep the BGP password on the routers, not in Git
eaead08 r1-r2: protect the BGP session with a TCP MD5 password
```

The Predict: nothing in the current files, which is exactly why such a leak goes unnoticed. The value lives in history only. `git show eaead08` shows it four times: two host files, two rendered files.

```show
title: "Where the value is, commit by commit"
text: "Step through Task 1: the current files, then main's history with git log -S."
simplifies: "Only the four commits from before the push; the later ones don't touch the password. git log -S prints newest first."
scene:
  - {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-secrets (What happened, Part 1)"}
  - type: tree
    layout: graph
    rows: [main]
    pins: {main: info}
    from: "gitops-repo-push, git log --oneline before the push"
    nodes:
      - {id: 12e41ea, row: main, label: r1 and r2 as data}
      - {id: eaead08, row: main, parents: [12e41ea], label: TCP MD5 password}
      - {id: 9f2df30, row: main, parents: [eaead08], label: password out of Git}
      - {id: c01bb3a, row: main, parents: [9f2df30], label: README}
start: {pins: {main: c01bb3a}}
simulate:
  - caption: "git grep searches only the files as they are now. The password is in none of them."
    run: {cmd: "git grep -n Rk7-bgp-2025 || echo \"not in the current files\"", out: "not in the current files", hl: {"not in the current files": ok}}
    mark: {c01bb3a: {text: clean, tone: ok}}
  - caption: "git log -S lists the commits that change how often the string occurs. 9f2df30 took it out again: the files now say ${BGP_R1_R2}."
    run: {cmd: git log --all --oneline -S Rk7-bgp-2025, out: "9f2df30 Keep the BGP password on the routers, not in Git", hl: {9f2df30: info}}
    mark: {9f2df30: {text: removes it, tone: info}}
  - caption: "eaead08 added it in clear: git show eaead08 shows it four times, in two host files and two rendered files."
    run: {cmd: "", out: "eaead08 r1-r2: protect the BGP session with a TCP MD5 password", hl: {eaead08: bad}}
    mark: {eaead08: {text: adds it (4 times), tone: bad}}
  - caption: "git grep -c counts the value in each file of one commit: four files in eaead08, and none in 9f2df30 or c01bb3a."
    run:
      cmd: for c in eaead08 9f2df30 c01bb3a; do echo "== $c"; git grep -c Rk7-bgp-2025 $c; done
      out: |
        == eaead08
        eaead08:hosts/r1.yaml:1
        eaead08:hosts/r2.yaml:1
        eaead08:r1/frr.conf:1
        eaead08:r2/frr.conf:1
        == 9f2df30
        == c01bb3a
      hl: {"eaead08:hosts/r1.yaml:1": bad, "eaead08:r2/frr.conf:1": bad}
      from: "gitops-repo-secrets run on pyite/auto, Git 2.47.3 (Dec 21)"
  - caption: "Every commit after 9f2df30 is clean, but each has eaead08 among its ancestors. Cloning any branch brings eaead08 along."
    mark: {c01bb3a: {text: "clean, eaead08 inside", tone: warn}}
```

```quiz
question: "The repository is private and the password was removed a day later. Why still rotate it?"
choices:
  - text: "Every clone and backup made since November holds the value, and you can't list them all or know they stay private"
    correct: true
    why: "Rotation is the one step that makes every copy harmless at once, wherever it is."
  - text: "Because Gitea publishes private repositories after a month"
    why: "It doesn't; private stays private. The copies outside Gitea are the problem."
  - text: "Only to make the history rewrite possible"
    why: "The rewrite works without rotation; rotation is what actually protects the routers."
```

## Part 2 — Rotate the password on both routers

### The idea

The new value goes where the agents read secrets, `/etc/gitops/secrets` on each router, and never into Git. Each agent fills in `${BGP_R1_R2}` again on its next poll; the result differs from what it applied, so it runs `frr-reload.py`. Change one end and the session drops until the other matches, so you change both, one right after the other.

```show
title: "Live: the BGP session while the password changes"
text: "Start this card, then run Task 2 on both routers. Watch BGP between r1 and r2: segments stop while only one side has the new password, then a new session opens with OPEN messages."
live:
  link: r1:eth2
  filter: tcp port 179
```

**Predict.** For a few seconds r1 has the new password and r2 the old. What happens to r1's TCP segments to r2 in that time?

**Task 2.** Put a new value in place on r1, then at once on r2, and watch the session come back:

```bash on:r1
sed -i 's|^BGP_R1_R2=.*|BGP_R1_R2=Vq4-bgp-2026|' /etc/gitops/secrets
```

```bash on:r2
sed -i 's|^BGP_R1_R2=.*|BGP_R1_R2=Vq4-bgp-2026|' /etc/gitops/secrets
```

Then on either router, after about 20 seconds:

```bash on:r1
tail -2 /var/log/gitops-agent.log
vtysh -c "show bgp summary"
```

`Vq4-bgp-2026` is a test value for this lab; in a real network you'd generate one (`openssl rand -base64 24`) and keep it in a secrets store.

### What happened

```text
2026-12-19 02:29:39 applied r1/frr.conf from main@86b5d43be9
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65002        35        36       12    0    0 00:00:14            2        4 r2
```

The agent's line names the same commit as before: `main` didn't change, the secret did. `Up/Down` is a few seconds: the session restarted with the new password. The Predict: r2 dropped them, since their digests didn't match its password (RFC 2385). In the live card that's a short silence before the new session.

```show
title: "What happened: one end with the new password, then both"
text: "Step through Task 2 on the r1–r2 link: the seconds when only r1 has the new password, and the new session."
start:
  ports: {r1:eth2: {text: BGP up, tone: ok}, r2:eth2: {text: BGP up, tone: ok}}
tables:
  "TCP MD5 password for the r1–r2 session":
    columns: [router, password]
    rows:
      - [r1, old]
      - [r2, old]
simulate:
  - caption: "You change the value on r1. Its agent applies it on the next poll, and r1 now signs its BGP segments to r2 with the new password."
    tables: {"TCP MD5 password for the r1–r2 session": {set: [[r1, Vq4-bgp-2026]]}}
  - caption: "r2 checks each segment's MD5 digest against its own, old password. They don't match, so r2 drops them. The live card shows a short silence."
    send: [{from: r1, to: r2, label: BGP · new digest, color: "#c92a2a", drop: digest mismatch}]
    ports: {r1:eth2: {text: no session, tone: bad}, r2:eth2: {text: no session, tone: bad}}
  - caption: "You change r2 right after, and its agent applies the same password. Both ends match again."
    tables: {"TCP MD5 password for the r1–r2 session": {set: [[r2, Vq4-bgp-2026]]}}
  - caption: "A new session opens with OPEN messages. show bgp summary on r1: Up/Down 00:00:14, 2 prefixes from r2, and the agent still names the same main commit."
    send: [{from: r1, to: r2, label: OPEN, color: "#1c7ed6"}, {from: r2, to: r1, label: OPEN, color: "#1c7ed6", at: 0.8}]
    ports: {r1:eth2: {text: BGP up, tone: ok}, r2:eth2: {text: BGP up, tone: ok}}
```

```quiz
question: "Why does Git never see Vq4-bgp-2026?"
choices:
  - text: "The repository holds ${BGP_R1_R2}; each router's agent fills in the value from its own /etc/gitops/secrets"
    correct: true
    why: "That split is what made rotation one command per router, with no commit, no review and nothing to clean later."
  - text: "Gitea encrypts passwords in commits"
    why: "Git stores file content as it is; nothing in Gitea encrypts it."
  - text: "The pre-commit hook removed it"
    why: "No commit was made in this Part; the hook comes in Part 4."
```

## Part 3 — Rewrite it out of the history

### The idea

Clone the repository fresh, rewrite the clone so the old value reads `REMOVED`, check that it's gone, and force-push every branch over Gitea's. Then the clean clone replaces ctl's old one. Every commit hash from `eaead08` on changes.

```show
title: "Rewrite, then force-push with the rule opened for one person"
text: "Step through Task 3, in one run of this lab: old hashes against new ones."
simplifies: "Only the first four commits of each history; the four later ones change hash the same way. filter-repo's progress lines are trimmed. Your hashes differ."
scene:
  - {type: terminal, host: "root@ctl: /root/routers-clean", prompt: "#", from: "gitops-repo-secrets run on pyite/auto, Git 2.47.3 (Dec 21)"}
  - type: tree
    layout: graph
    rows: [old main, rewritten main]
    from: "gitops-repo-secrets run, git log --oneline before and after (Dec 21)"
    nodes:
      - {id: 12e41ea, row: old main, label: r1 and r2 as data}
      - {id: eaead08, row: old main, parents: [12e41ea], label: TCP MD5 password}
      - {id: 9f2df30, row: old main, parents: [eaead08], label: password out of Git}
      - {id: c01bb3a, row: old main, parents: [9f2df30], label: README}
      - {id: 5823d6c, row: rewritten main, parents: [12e41ea], label: TCP MD5 password, hidden: true}
      - {id: 56fcd93, row: rewritten main, parents: [5823d6c], label: password out of Git, hidden: true}
      - {id: be7f297, row: rewritten main, parents: [56fcd93], label: README, hidden: true}
simulate:
  - caption: "In a fresh clone, filter-repo first removes the origin remote, so the new history can't be pushed by accident or mixed with the old one."
    run:
      cmd: git filter-repo --replace-text /root/replace.txt
      out: |
        NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
                in the manual if you want to push back there.
                (was http://git:3000/netops/routers.git)
      hl: {"Removing 'origin' remote": warn}
    mark: {eaead08: {text: has the value, tone: bad}}
  - caption: "It rewrites all 8 commits with the value replaced by REMOVED. 12e41ea had no password, so it keeps its hash; from eaead08 on, every commit is a new one."
    run:
      cmd: ""
      out: |
        Parsed 8 commitsHEAD is now at b0b348b pre-commit: yamllint and a render check (#3)
      hl: {"Parsed 8 commits": info, b0b348b: info}
    add: [5823d6c, 56fcd93, be7f297]
    mark: {12e41ea: {text: same hash, tone: ok}, 5823d6c: {text: was eaead08, tone: info}, 56fcd93: {text: was 9f2df30, tone: info}, be7f297: {text: was c01bb3a, tone: info}}
  - caption: "git log -S finds the value in no commit any more. Searching for REMOVED lists the two rewritten commits: the one that added the text and the one that took it out."
    run:
      cmd: git log --all -S Rk7-bgp-2025 --oneline; git log --all -S REMOVED --oneline
      out: |
        56fcd93 Keep the BGP password on the routers, not in Git
        5823d6c r1-r2: protect the BGP session with a TCP MD5 password
      hl: {5823d6c: ok, 56fcd93: ok}
    mark: {eaead08: null}
  - caption: "sam opens main's rule for himself only (push and force push for the user sam), force-pushes every branch, and closes the rule again at once."
    run:
      cmd: 'curl … -X PATCH …/main … ; git push --force --branches origin; curl … -X PATCH …/main …'
      out: |
        {"enable_push":true,"enable_force_push":true}
        To http://git:3000/netops/routers.git
         + 24c3533...b0b348b main -> main (forced update)
        {"enable_push":false,"enable_force_push":false}
      hl: {"(forced update)": warn, '{"enable_push":false,"enable_force_push":false}': ok}
  - caption: "Gitea's main is now the rewritten history. Every other clone still has the old commits and must clone again."
    mark: {c01bb3a: {text: only in old clones, tone: muted}, be7f297: {text: main on Gitea, tone: ok}}
```
**Predict.** The rewritten files are the same as before except from the commit `eaead08` to the one after it. Will the routers' agents apply anything after the force push?

**Task 3.** Rewrite a fresh clone and check it:

```bash on:ctl
cd /root
git clone http://git:3000/netops/routers.git routers-clean
cd routers-clean
printf 'Rk7-bgp-2025==>REMOVED\n' > /root/replace.txt
git filter-repo --replace-text /root/replace.txt
git log --all -S Rk7-bgp-2025 --oneline
git remote -v
```

| Part | What it does |
|---|---|
| `git clone … routers-clean` | the fresh clone filter-repo insists on, next to your old one |
| `Rk7-bgp-2025==>REMOVED` | one expression: this literal text, replaced by `REMOVED` |
| `git log --all -S …` | should print nothing: no commit adds or removes the value any more |
| `git remote -v` | prints nothing: filter-repo removed `origin` |

Now put `origin` back on purpose, and replace every branch on Gitea, with the rule opened for you and closed after:

```bash on:ctl
git remote add origin http://git:3000/netops/routers.git
T=$(cat ~/.config/gitea/token); P=http://git:3000/api/v1/repos/netops/routers/branch_protections/main
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH "$P" \
  -d '{"enable_push": true, "enable_push_whitelist": true, "push_whitelist_usernames": ["sam"],
       "enable_force_push": true, "enable_force_push_allowlist": true, "force_push_allowlist_usernames": ["sam"]}' | jq -c '{enable_push, enable_force_push}'
git push --force --branches origin
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH "$P" \
  -d '{"enable_push": false, "enable_push_whitelist": false, "push_whitelist_usernames": [],
       "enable_force_push": false, "enable_force_push_allowlist": false, "force_push_allowlist_usernames": []}' | jq -c '{enable_push, enable_force_push}'
git fetch origin && git branch -u origin/main main
```

Last, the old clone still holds the old value. Replace it with the clean one, and install the hooks again, since hooks are not cloned:

```bash on:ctl
cd /root && rm -rf routers && mv routers-clean routers
cd /root/routers && pre-commit install
```

### What happened

```text
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was http://git:3000/netops/routers.git)
Parsed 8 commits
HEAD is now at 1f0c9a7 pre-commit: yamllint and a render check (#3)

New history written in 0.03 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.06 seconds.
```

Your hashes differ. `git log --all -S Rk7-bgp-2025` printed nothing and `git remote -v` nothing either, as the manual says. `git log --all -S REMOVED --oneline` lists the two rewritten commits: the one that added the value and the one that removed it. Run filter-repo again in the old `/root/routers` and it refuses: "this does not look like a fresh clone". Run *main's history on Gitea* from **Tests**: same messages, new hashes.

The Predict: yes, once, though nothing changed in effect. Gitea's `last_commit_sha` for each router's file is now a new hash, so each agent logs a new `applied … from main@…` line; `frr-reload.py` finds no difference and the session stays up.

What the rewrite did *not* reach: each pull request's `refs/pull/<n>/head` on Gitea, which still points at the old commits, and every clone made before today. Gitea doesn't accept pushes to `refs/pull/`; the old references go only when the pull requests themselves are deleted. That's why Part 2 came first.

```quiz
question: "A teammate pulls in their old clone after your force push. What should they do?"
choices:
  - text: "Clone again, or reset their main to origin/main after saving any work of their own, and remove the old commits"
    correct: true
    why: "Their clone still holds the old history with the old value; a plain pull would try to merge the two histories and bring it back."
  - text: "Nothing: git pull handles rewritten history"
    why: "git pull would merge the old and new histories, and pushing that would put eaead08 back on Gitea (if the rule allowed it)."
  - text: "Run git filter-repo themselves with the same expressions"
    why: "Their clone isn't fresh, so filter-repo refuses; and the clean copy is already on Gitea, so take it from there."
```

## Part 4 — Keep it out

### The idea

The repository's rule is now: a password line names a secret, `${NAME}`, and the value lives on the router. A small script in the repository refuses any password line that isn't of that form, and pre-commit runs it on the host files and rendered files.

```show
title: "The no-secrets hook on two commits"
text: "Step through the try-it commit after Task 4, with a password written in clear."
simplifies: "Only the no-secrets hook's lines; the commit that adds the hook itself passes and prints nothing of its own."
scene: {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-secrets, pre-commit 4.7.0 on ctl (What happened, Part 4)"}
simulate:
  - caption: "The data and the rendered file now hold Check-in-clear-1 instead of ${BGP_R1_R2}. The hook fails and Git makes no commit."
    run:
      cmd: 'git commit -am "test"'
      out: |
        no passwords in clear....................................................Failed
        - hook id: no-secrets
        - exit code: 1
      hl: {Failed: bad}
  - caption: "The script says what to do instead and names each file and line it refused: the host file and the rendered file alike."
    run:
      cmd: ""
      out: |
        A password in clear. Write ${NAME} and keep the value in /etc/gitops/secrets on the routers:
        hosts/r1.yaml:13:    password: Check-in-clear-1
        r1/frr.conf:20: neighbor 10.0.1.1 password Check-in-clear-1
      hl: {"hosts/r1.yaml:13": warn, "r1/frr.conf:20": warn}
```
**Predict.** The hook greps for `password`. What would it do with a rendered file where someone wrote `neighbor 10.0.1.1 password ${BGP_R1_R2}`?

**Task 4.** On a branch `no-secrets`, add the script and the hook, and commit:

```bash on:ctl
git switch -c no-secrets main
cat > tools/no-secrets <<'SH'
#!/bin/sh
# no-secrets: refuse a commit that writes a password in clear. A password line must name a secret the routers
# keep themselves: password: "${NAME}" in hosts/, password ${NAME} in a rendered frr.conf.
[ $# -eq 0 ] && exit 0
bad=$(grep -nHE 'password:?[[:space:]]' "$@" | grep -vE 'password:?[[:space:]]+"?\$\{[A-Z0-9_]+\}"?[[:space:]]*$')
[ -z "$bad" ] && exit 0
echo 'A password in clear. Write ${NAME} and keep the value in /etc/gitops/secrets on the routers:'
echo "$bad"
exit 1
SH
chmod 755 tools/no-secrets
cat >> .pre-commit-config.yaml <<'YAML'
      - id: no-secrets
        name: no passwords in clear
        entry: tools/no-secrets
        language: unsupported_script
        files: ^(hosts/|r[0-9]+/)
YAML
git add tools/no-secrets .pre-commit-config.yaml
git commit -m "pre-commit: refuse passwords in clear"
```

| Part | What it does |
|---|---|
| `grep -nHE 'password:?[[:space:]]' "$@"` | every password line in the staged files pre-commit passes, with file name and line number |
| `grep -vE '…\$\{[A-Z0-9_]+\}…'` | keeps only the lines that are *not* a `${NAME}` placeholder |
| `language: unsupported_script` | run a script stored in the repository |

Try it: `sed -i 's|password: "${BGP_R1_R2}"|password: Check-in-clear-1|' hosts/r1.yaml && python3 tools/render.py && git commit -am "test"`, then `git checkout hosts r1`.

### What happened

```text
no passwords in clear....................................................Failed
- hook id: no-secrets
- exit code: 1

A password in clear. Write ${NAME} and keep the value in /etc/gitops/secrets on the routers:
hosts/r1.yaml:13:    password: Check-in-clear-1
r1/frr.conf:20: neighbor 10.0.1.1 password Check-in-clear-1
```

The Predict: it passes, since `${BGP_R1_R2}` matches the allowed form whether it's in a host file or a rendered one. A pattern this simple has gaps: a password under another key name, or a key in a file outside `hosts/` and `r1/`, passes. Dedicated scanners such as gitleaks know hundreds of secret formats; the idea is the same.

```quiz
question: "Which step of this lab would have stopped alex's commit eaead08 in November?"
choices:
  - text: "Part 4's hook, if alex had installed pre-commit in his clone"
    correct: true
    why: "The hook refuses the commit before it exists, so nothing reaches Gitea; it relies on each clone running pre-commit install."
  - text: "Branch protection"
    why: "Protection would have demanded a review of eaead08; a reviewer might have caught it, but nothing automatic would."
  - text: "Part 3's rewrite"
    why: "The rewrite cleans after the fact; it can't stop the next leak."
```

## Summary

- A secret that was ever pushed counts as known: every clone and every backup made since holds it. Rotate first, then clean the history, then prevent the next one.
- You found the leak with a search through every commit, although the current files no longer held the value.
- A TCP MD5 password must match on both ends. You changed r1 and then r2, and the session dropped and came back with the new value, which never entered Git.
- Changing one old commit changes its hash and the hash of every commit after it. That is why the rewritten history needs a force push and why old clones must be replaced.
- git filter-repo works on a fresh clone and removes the origin remote, so a wrong command can't destroy the only copy or push by accident.
- You opened main's rule for one person, pushed, and closed it again at once.
- The rewrite did not reach existing clones, backups or Gitea's references to old pull requests. That is why the rotation came first.
- You added a hook that refuses a password in clear and lets a named placeholder through. A pattern this simple has gaps, and dedicated scanners know many more formats.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| TCP MD5 password | a shared password both BGP peers hold; every TCP segment of the session carries a digest made with it | A TCP MD5 password |
| Digest | the value sent with each segment; a segment with a wrong or missing one is dropped | A TCP MD5 password |
| TCP-AO | the TCP Authentication Option, the newer replacement for TCP MD5, which can change keys without losing segments | A TCP MD5 password |
| Rotate | give the secret a new value where it is used, so the old one is worthless | Rotate first, then clean |
| Clean | rewrite the history so new clones no longer receive the old value | Rotate first, then clean |
| Pickaxe | the search that lists commits which change how many times a string occurs | Part 1 — Find the commit |
| git filter-repo | the tool that rewrites a whole repository in one pass | Rewriting history with git filter-repo |
| Fresh clone | a new copy of the repository; filter-repo refuses to run in anything else | Rewriting history with git filter-repo |
| Force push | a push Git refuses by default, after which the server's branch has lost commits |  Rewriting history with git filter-repo |
| Placeholder | the name of a secret written where its value would go; the router fills in the value | Part 4 — Keep it out |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check gitops-repo-secrets
```

## Security lens

- Rotation is the fix; the rewrite is clean-up. Treat any value that was ever pushed as known.
- The rewrite reached branches and tags on Gitea and on ctl. It didn't reach other clones, backups of Gitea, or `refs/pull/<n>/head`. List what still reaches a value with `git rev-list --all | xargs -n1 git grep -l Rk7-bgp-2025` in a mirror clone (`git clone --mirror` fetches `refs/pull/*` too).
- Opening a branch rule for one person is a deliberate, visible exception. Close it in the same minute, and say in the team channel why `main` changed hashes.
- TCP MD5 protects the session from someone who doesn't know the password; it doesn't hide the BGP updates themselves. RFC 5925's TCP-AO uses stronger algorithms and lets keys change without restarting the session.

## Further consideration

1. Part 2 restarted the BGP session. How does RFC 5925's key rollover change that, and what must both routers support for it?
2. The secrets file on each router is now the only copy of the password. Where should the canonical copy live, and how would the agents get it without the value ever entering Git?

## Reference

- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor PEER password`, `show bgp summary` (Concepts, Part 2)
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html): Protection of BGP Sessions via the TCP MD5 Signature Option, A. Heffernan, cisco Systems, August 1998; §1 the motivation (spoofed segments, resets; the password never in the stream), §4.1 ignored resets, §4.3 the 40 bytes of option space, §4.4 MD5 kept for lack of an algorithm type field (Introduction, Concepts, Part 2)
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): The TCP Authentication Option, J. Touch, A. Mankin, R. Bonica, June 2010; obsoletes RFC 2385; §1 escalating attacks, no key-management or algorithm agility; §1.3 key changes with zero segment loss (Introduction, Concepts, Security lens, Further consideration)
- [GitHub docs, Removing sensitive data from a repository](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository): rotate first, what a rewrite doesn't reach, git filter-repo (Concepts, Part 3)
- [git-log(1)](https://git-scm.com/docs/git-log): `-S`, `--all` (Part 1)
- [git-grep(1)](https://git-scm.com/docs/git-grep) (Part 1)
- [git-filter-repo(1)](https://github.com/newren/git-filter-repo/blob/main/Documentation/git-filter-repo.txt): `--replace-text`, the fresh clone check, why `origin` is removed, reflog expiry and gc, sensitive data removals (Concepts, Part 3)
- [git-filter-branch(1)](https://git-scm.com/docs/git-filter-branch): its warning ("a plethora of pitfalls", issues that "cannot be backward compatibly fixed"), "glacially slow" (PERFORMANCE), and recommendation of git filter-repo (Concepts)
- Elijah Newren, ["An Introduction to git-filter-repo"](https://git.github.io/rev_news/2019/08/21/edition-54/), Git Rev News edition 54, 21 August 2019 (Concepts, Going deeper fold)
- [git-filter-repo README](https://github.com/newren/git-filter-repo): "Design rationale behind filter-repo", "None of the existing repository filtering tools did what I wanted" (Concepts, Going deeper fold)
- [git-push(1)](https://git-scm.com/docs/git-push): `--force`, `--branches`; a push is refused by default unless the branch is an ancestor of the pushed commit, and forcing disables that check and "can cause the remote repository to lose commits" (Part 3)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): push and force-push allowlists (Concepts, Part 3)
- [Gitea API, Edit a branch protection](https://docs.gitea.com/api/operations/repo-edit-branch-protection/): `enable_push_whitelist`, `push_whitelist_usernames`, `enable_force_push_allowlist`, `force_push_allowlist_usernames` (Part 3)
- [pre-commit documentation](https://pre-commit.com/): `language: unsupported_script`, `files` (Part 4)
- [gitleaks](https://github.com/gitleaks/gitleaks): a dedicated secret scanner (Part 4)
- [OpenSSL, openssl-rand(1)](https://docs.openssl.org/master/man1/openssl-rand/): `-base64` (Part 2)
