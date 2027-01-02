# Push the router repository to Gitea, protect main, open a pull request

## Introduction

**What this lab builds, and the problem it solves.** `gitops-primer` told the story of GitOps: Git holds the
desired state of everything, and every change to it is a pull request that someone has read. A bare Git repository
can't enforce any of that. Git itself has no idea who may change what, and anyone who can push can push anything.
A **forge** adds the accounts, the pull requests, the reviews and the rules around the repository. In this lab the
router repository moves to one, Gitea, and `main` is locked so that a change can only arrive as a reviewed pull request.

**Where it came from.** Gitea itself began as a fork, and the reason was about people, not code. In its first blog post, dated 8 December 2016, the project describes itself as "a community fork of the popular self-hosted Git service Gogs", started by former Gogs users and contributors "who found the single-maintainer management model of Gogs frustrating". They had tried to convince Gogs' author to give more people write access first; the fork came at the beginning of November 2016 ([Welcome to Gitea, Gitea blog](https://blog.gitea.com/welcome-to-gitea/)).

The same post describes how the project was run then: three owners elected yearly, and maintainers who decide "with a simple voting model which contributions get accepted". A project that wanted no single gatekeeper over its own code is a fitting tool for a team that wants no single gatekeeper over its routers.

**Where it's used today.** The same workflow runs on the hosted forges too. GitHub's branch protection rules can
require that "all pull requests receive a specific number of approving reviews" before a merge
([GitHub Docs: About protected branches](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches)).
GitLab calls a pull request a merge request, and its protected branches control who can push and merge, and whether
force pushes are allowed ([GitLab Docs: Protected branches](https://docs.gitlab.com/user/project/repository/branches/protected/)).

**Where this lab fits.** This is the first hands-on lab of the GitOps module, after the readings `gitops-primer` and
`gitops-reading-review`. Later labs build on what you set up here: `gitops-repo-review` reviews and merges pull
requests, `gitops-repo-hooks` adds checks before each commit, and `gitops-repo-secrets` cleans a password out of the
history.

## Before you start

- `bash-git`: commits, branches, merges, a shared repository and `git push`. This lab doesn't teach them again.
- `gitops-primer`: why an infrastructure change should be a reviewed diff, and what a forge, a pull request and a protected branch are. This lab builds that workflow.

You also need to be at home in a Linux shell, and to know what a Border Gateway Protocol (BGP) neighbor is: another router that a router exchanges routes with.

## Scenario

The network team keeps r1 and r2 in a Git repository on ctl: each router described as data, one template, and the FRRouting (FRR) configuration file each router applies. Until now only you could reach it. The team has a new server, `git`, running Gitea, a forge: a server that keeps Git repositories and adds accounts, pull requests and reviews around them. Today the repository moves there, `main` gets locked so that every change is reviewed, and you propose the first change the new way.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: Git, Python, curl, the repository in `/root/routers` | `eth1` `192.168.0.10/24` |
| `git` | Gitea 28.5 on port 3000, as `http://git:3000/` | `eth1` `192.168.0.20/24` |
| `r1` | FRR 10.4, autonomous system (AS) 65001, loopback `10.255.0.1/32` | `eth1` `192.168.0.1/24`, `eth2` `10.0.1.0/31` |
| `r2` | FRR 10.4, AS65002, loopback `10.255.0.2/32` | `eth1` `192.168.0.2/24`, `eth2` `10.0.1.1/31` |
| `sw1` | the management switch joining the four `eth1` ports | |

r1 and r2 run BGP over `r1–r2`, protected by a Transmission Control Protocol (TCP) MD5 password (Message Digest 5, a hash). Your Gitea account is `sam`, an owner of the `netops` organization; its test password is in `/root/gitea-login.txt`. Your colleague `alex` has an account too.

## Concepts for this lab

### A forge: Git, plus people and rules

Git itself has no idea who may change what. In `bash-git` anyone who could log in to the server as `git` could push anything.

A **forge** (Gitea here; GitHub and GitLab are others) keeps the same bare repositories on disk, and adds what a team needs around them: accounts and organizations, permissions per repository, **pull requests** (a request to merge one branch into another, with a place to discuss the diff), **reviews** (approve, or request changes), and **branch protection** (rules a push or a merge must pass). Gitea's documentation calls a pull request "a way to propose changes to a repository" (Gitea docs, Pull Request).

Gitea speaks Git over the Hypertext Transfer Protocol (HTTP) on port 3000, so `git clone http://git:3000/netops/routers.git` works like any other remote. Everything you can click in its web pages is also in its application programming interface (API) under `/api/v1/`, which returns JavaScript Object Notation (JSON). This lab uses the API from `curl`, so each step is one command you can read, and the web pages to look.

The `git` node was set up the way Gitea's binary installation guide lays it out: a `git` system account runs `gitea web -c /etc/gitea/app.ini`, with its data in `/var/lib/gitea`. The configuration file sets `INSTALL_LOCK = true`, so the web installer never opens, `OFFLINE_MODE = true` (no content delivery network and no avatars from the internet), and `[cron.update_checker] ENABLED = false`, which stops Gitea asking `dl.gitea.com` for new releases (Gitea config cheat sheet). The accounts were made with `gitea admin user create` (Gitea docs, Command Line). Read it all in `configs/git.sh`.

### Access tokens and scopes

A script or `git push` could send your password with every request. A leaked password then opens everything: the web pages, your settings, every repository. An **access token** is a long random string Gitea makes for one purpose, which you can delete without changing your password. Each token carries **scopes**, written `read:<area>` or `write:<area>` (`write` implies read): `repository`, `issue`, `user`, `organization` and a few more (Gitea docs, API Usage).

| Scope | What it lets the token do in this lab |
|---|---|
| `write:repository` | push and pull, open and merge pull requests, review, manage branch protection where you're an admin |
| `write:issue` | comment on pull requests, which Gitea stores like issue comments |
| `read:user` | read your own account details |

Gitea shows the token once, in the field `sha1` of its reply, and stores only a hash of it (Gitea docs, API Usage). Lose it and you make a new one. You send it as the header `Authorization: token <token>`.

GitHub made the same choice for all its users and no longer accepts account passwords for Git operations. Its announcement lists what a token has that a password doesn't ([GitHub blog](https://github.blog/security/application-security/token-authentication-requirements-for-git-operations/)):

- **Unique.** Tokens are "specific to GitHub and can be generated per use or per device".
- **Revocable.** They can be revoked one at a time, without changing any other credential.
- **Limited.** They "can be narrowly scoped to allow only the access necessary for the use case".
- **Random.** The dictionary and brute-force guessing that works on human-chosen passwords doesn't apply.

Each of those is a step in this lab: one token per machine, the fewest scopes, delete it when the machine goes.

<details class="deeper"><summary>Going deeper: when GitHub stopped taking passwords</summary>

GitHub announced the change on 15 December 2020 ([Token authentication requirements for Git operations, GitHub blog, Matthew Langlois](https://github.blog/security/application-security/token-authentication-requirements-for-git-operations/)). It stopped accepting account passwords for Git operations on 13 August 2021 ([GitHub changelog](https://github.blog/changelog/2021-08-12-git-password-authentication-is-shutting-down/)).

</details>

The token still has to live somewhere Git can read it. This lab uses Git's credential store, and its manual is blunt about the cost: the helper "will store your passwords unencrypted on disk, protected only by filesystem permissions." The manual offers the alternatives in the same breath: the in-memory credential cache, or a helper that uses the operating system's secure storage ([git-credential-store(1)](https://git-scm.com/docs/git-credential-store)). On a lab workstation the plain file is fine; on a machine others can reach, ask who else can read it.

### A pull-based GitOps agent

How does a commit become a change on a router? Each router here runs `gitops-agent`, a small Python program (read it on r1: `cat /usr/local/bin/gitops-agent`). Every 10 seconds it asks Gitea's API for `<hostname>/frr.conf` on `main`, fills in the secrets it keeps itself in `/etc/gitops/secrets`, and when the result differs from what it applied last, hands the file to FRR's `frr-reload.py --reload`, which computes the difference between the running configuration and the file and applies only that (FRR docs, frr-reload.py).

This is the **pull** model the OpenGitOps project describes: the desired state is declarative, versioned in Git, "pulled automatically" by software agents, and "continuously reconciled" (OpenGitOps principles). The router reaches out; nothing logs in to it to push a change. The agent reads with the account `router-bot`, which has read access to this one repository, through a token with the scope `read:repository`. Its log is `/var/log/gitops-agent.log`.

## Part 1 — The repository moves to Gitea

### The idea

First look at what you have, then give Git a way to log in to Gitea, add Gitea as a remote and push. Until something is on `main`, the routers' agents find nothing to apply.

```bash on:ctl
cd /root/routers
git log --oneline
ls -R hosts templates tools r1 r2
cat hosts/r1.yaml
```

```text
c01bb3a README: how a change reaches the routers
9f2df30 Keep the BGP password on the routers, not in Git
eaead08 r1-r2: protect the BGP session with a TCP MD5 password
12e41ea r1 and r2 as data, rendered from one template
```

`hosts/r1.yaml` holds the data that says what r1 should be: its AS, its router ID, its link to r2, its BGP neighbor, the list `originate` of extra prefixes to announce. `tools/render.py` feeds each host file through `templates/frr.conf.j2`, a Jinja2 template, and writes `r1/frr.conf` and `r2/frr.conf`, the files the agents apply. The neighbor's password reads `${BGP_R1_R2}`: the agent fills in the real value from the router's own `/etc/gitops/secrets`. Templates and rendering are taught in `auto-iac-templates`.

```show
title: "Before the push: r1's agent polls Gitea"
text: "Live: each dot is a packet of r1's agent asking http://git:3000/ for r1/frr.conf, every 10 seconds, on r1's management port. Before Task 1 Gitea answers 404."
live:
  link: r1:eth1
  filter: tcp port 3000
```

**Predict.** After your push, the agent gets r1's file from `main`. r1's running configuration is already that file. Will anything change on r1?

**Task 1.** Make a token for ctl, store it where Git finds it, add Gitea as `origin` and push `main`. The password is the one in `/root/gitea-login.txt`:

```bash on:ctl
mkdir -p ~/.config/gitea && chmod 700 ~/.config/gitea
curl -sS -u sam:sam-lab-pw1 -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/users/sam/tokens \
  -d '{"name": "ctl", "scopes": ["write:repository", "write:issue", "read:user"]}' \
  | jq -r .sha1 > ~/.config/gitea/token
chmod 600 ~/.config/gitea/token
git config --global credential.helper store
printf 'http://sam:%s@git:3000\n' "$(cat ~/.config/gitea/token)" > ~/.git-credentials
chmod 600 ~/.git-credentials
git remote add origin http://git:3000/netops/routers.git
git push -u origin main
```

| Part | What it does |
|---|---|
| `curl -u sam:…` | HTTP basic authentication: the only request in this lab that sends your password; it asks for a token (Gitea API, `POST /users/{username}/tokens`) |
| `-d '{"name": …, "scopes": […]}'` | the token's name, shown in your settings, and what it may do |
| `jq -r .sha1` | keeps only the token from the JSON reply; `-r` prints it without quotes |
| `credential.helper store` | Git's credential store: Git reads logins for a Uniform Resource Locator (URL) from `~/.git-credentials` (git-credential-store) |
| `printf 'http://sam:%s@git:3000\n'` | one line: the user and the token for every URL on `http://git:3000` |
| `git remote add origin URL` | the remote's URL holds no secret, so `git remote -v` and the repository's `.git/config` stay safe to show |

### What happened

```text
To http://git:3000/netops/routers.git
 * [new branch]      main -> main
branch 'main' set up to track 'origin/main'.
```

Run *What r1's agent did* from **Tests**:

```text
2026-12-19 02:18:44 made access token agent-r1 (read:repository) for router-bot
2026-12-19 02:18:44 no r1/frr.conf on main in netops/routers yet (404)
2026-12-19 02:25:02 applied r1/frr.conf from main@9f2df30da8
applied: 9f2df30da8c71e10bf8865bd56e8433171f84ce5
```

Within one poll the agent found its file, filled in the password and ran `frr-reload.py`. `9f2df30` is the commit that last changed `r1/frr.conf`: Gitea's contents API reports it as `last_commit_sha`.

The Predict: nothing changed on r1. `frr-reload.py` found no difference, so the BGP session stayed up (`show bgp summary` on r1 still shows its uptime). Applying the same file twice changes nothing; that is what lets the agent keep trying every 10 seconds without harm.

```show
title: "The push, and what r1's agent made of it"
text: "Step through Task 1's push on ctl and r1's agent log, as What happened prints them."
simplifies: "Only the push's last lines; the agent log is trimmed to its lines about this push. r2's agent logs the same for r2."
scene:
  - {type: terminal, id: ctl, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-push (What happened, Part 1)"}
  - {type: terminal, id: r1, host: "root@r1", prompt: "#", from: "gitops-repo-push, Tests: What r1's agent did"}
simulate:
  - caption: "main goes to Gitea as a new branch there, and your clone now tracks it as origin/main."
    run:
      ctl:
        cmd: git push -u origin main
        out: |
          To http://git:3000/netops/routers.git
           * [new branch]      main -> main
          branch 'main' set up to track 'origin/main'.
        hl: {"[new branch]": ok}
  - caption: "Before the push, r1's agent made itself a token that may only read the repository (read:repository), and found no file for r1 yet: Gitea answered 404, not found."
    run:
      r1:
        cmd: 'tail -n 8 /var/log/gitops-agent.log; echo "applied: $(cat /run/gitops/applied …)"'
        out: |
          2026-12-19 02:18:44 made access token agent-r1 (read:repository) for router-bot
          2026-12-19 02:18:44 no r1/frr.conf on main in netops/routers yet (404)
        hl: {"read:repository": info, "(404)": warn}
  - caption: "One poll after the push it found the file, filled in the password from the router's own secrets and applied it. 9f2df30 is the last commit that changed r1/frr.conf."
    run:
      r1:
        cmd: ""
        out: |
          2026-12-19 02:25:02 applied r1/frr.conf from main@9f2df30da8
          applied: 9f2df30da8c71e10bf8865bd56e8433171f84ce5
        hl: {"applied r1/frr.conf": ok, "9f2df30da8": info}
```

[Open Gitea](web:git:3000) and sign in as `sam` with the password from `/root/gitea-login.txt`: `netops/routers` shows your four commits.

```quiz
question: "A colleague asks why the token isn't simply in the remote's URL, http://sam:TOKEN@git:3000/…. What is the best reason?"
choices:
  - text: "The URL is stored in .git/config and printed by git remote -v, so the token would end up in screenshots, logs and copies of the repository"
    correct: true
    why: "A remote's URL is treated as ordinary, shareable data. The credential store is one file with mode 600 that nothing else prints."
  - text: "Gitea refuses tokens in URLs"
    why: "Gitea accepts them; Task 1's check would still see the push. The problem is where the URL travels, not whether it works."
  - text: "A token in the URL expires sooner"
    why: "A token's lifetime doesn't depend on how it is sent; it lasts until someone deletes it."
```

## Part 2 — Lock main

### The idea

With the push, `main` became the routers' configuration: a commit on it reaches r1 and r2 within 10 seconds. So nobody should be able to put a commit there that nobody else has read. A **branch protection rule** says what a push or a merge into a branch must pass, and Gitea applies it to every way in: Git over HTTP or Secure Shell (SSH), the web editor and the API (Gitea docs, Protected branches).

| Field | Value | Effect |
|---|---|---|
| `enable_push` | `false` | nobody pushes to `main`: changes arrive by merging a pull request |
| `enable_force_push` | `false` | nobody rewrites `main`'s history |
| `required_approvals` | `1` | a merge needs one approving review by someone with write access; Gitea doesn't let you approve your own pull request |
| `dismiss_stale_approvals` | `true` | a new commit on the pull request removes earlier approvals: the approval was for other content |
| `block_on_rejected_reviews` | `true` | a review that requests changes blocks the merge until it is answered |

```show
title: "What the rule does to a push"
text: Step through one push before the rule and one after.
simplifies: "The HTTP exchange of a push is drawn as one request and one answer."
simulate:
  - caption: "Before the rule: ctl pushes a commit to main. Gitea accepts it, and 10 seconds later the routers apply it. Nobody else has seen it."
    send: [{path: [ctl, sw1, git], label: "push main", color: "#e8590c"}, {path: [git, sw1, ctl], label: "main updated", color: "#2b8a3e", at: 0.9}]
  - caption: "The rule is created through the API: main no longer accepts pushes, and a merge needs one approval."
    send: [{path: [ctl, sw1, git], label: "POST branch_protections", color: "#1c7ed6"}]
  - caption: "The same push now: Gitea's pre-receive hook refuses it, and main doesn't move."
    send: [{path: [ctl, sw1, git], label: "push main", color: "#e8590c"}, {path: [git, sw1, ctl], label: "protected branch", color: "#c92a2a", at: 0.9}]
```

**Predict.** You are an owner of `netops`, and Gitea's admins can do almost anything. Will the rule stop *your* direct push?

**Task 2.** Protect `main` through the API, then try a direct push anyway:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/repos/netops/routers/branch_protections \
  -d '{"rule_name": "main", "enable_push": false, "enable_force_push": false,
       "required_approvals": 1, "dismiss_stale_approvals": true,
       "block_on_rejected_reviews": true}' \
  | jq '{rule_name, enable_push, required_approvals, block_on_rejected_reviews}'
git commit --allow-empty -m "test: straight to main"
git push origin main
git reset --hard origin/main
```

| Part | What it does |
|---|---|
| `rule_name: main` | the branch name pattern; a plain name matches that branch (Gitea docs, Protected branches) |
| `git commit --allow-empty` | a commit that changes no file, just to have something to push |
| `git reset --hard origin/main` | puts your `main` back where Gitea's is, dropping the test commit |

### What happened

```text
remote: error: Not allowed to push to protected branch main
To http://git:3000/netops/routers.git
 ! [remote rejected] main -> main (pre-receive hook declined)
```

The Predict: yes. The rule has no list of people allowed to push, so it holds for owners too. Gitea checks it in its **pre-receive hook**, the server-side hook that runs first on a push and rejects all of it when it exits non-zero (Pro Git §8.3). The answer traveled back through Git, so you read Gitea's reason on your own terminal. In the web pages, **Settings → Branches** of `netops/routers` shows the rule.

```show
title: "The push that bounces, as Git prints it"
text: "Step through Task 2's direct push to main, once the rule is in place."
simplifies: "Only the push's answer; the API call that made the rule and the reset are left out."
scene: {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-push, Gitea 28.5 (What happened, Part 2)"}
simulate:
  - caption: "Lines that start with remote: come from Gitea, not from your Git. Its pre-receive hook, the server-side check, names the reason: main is protected."
    run:
      cmd: git push origin main
      out: "remote: error: Not allowed to push to protected branch main"
      hl: {"Not allowed to push to protected branch main": bad}
  - caption: "Your Git reports the refusal for the one branch it tried. main on Gitea didn't move, owner or not."
    run:
      cmd: ""
      out: |
        To http://git:3000/netops/routers.git
         ! [remote rejected] main -> main (pre-receive hook declined)
      hl: {"[remote rejected]": bad, "(pre-receive hook declined)": warn}
```

```quiz
question: "With this rule, how can a change reach r1 now?"
choices:
  - text: "Only by a merged pull request with an approval from someone other than its author"
    correct: true
    why: "Push is off for everyone, so main moves only through merges, and a merge needs one approval, which can't be the author's own."
  - text: "By pushing with a token that has the write:repository scope"
    why: "Scopes say what a token may ask for; the branch rule still refuses the push, whoever sends it."
  - text: "By editing r1/frr.conf on r1 itself"
    why: "That changes r1's file but not main; the agent only applies main, and a manual change is gone at the next merge that touches the file."
```

## Part 3 — A change as a pull request

### The idea

A customer behind r1 gets the prefix `10.1.1.0/24`. r1 should route it to a blackhole (a route that drops all traffic) for now and announce it to r2. In this repository that is one line of data, rendered into two lines of FRR configuration. Because FRR announces a `network` only when the prefix is in its routing table (`bgp network import-check`, FRR docs, BGP), the template writes `ip route … blackhole` and `network …` together.

You make the change on a branch, push the branch, and ask for it to be merged. The pull request is the record: the diff, who asked, who approved, when it merged.

```show
title: "A branch, a pull request, a review"
text: Step through what Task 3 and alex do.
simplifies: "Each HTTP exchange is one dot; alex's reviews come from alex-bot, a program on git that plays him."
tables:
  "netops/routers":
    columns: [ref, points at]
    rows:
      - [main, "c01bb3a README"]
simulate:
  - caption: "ctl pushes the branch r1-customer. main is protected, but new branches are not: the push is accepted."
    send: [{path: [ctl, sw1, git], label: "push r1-customer", color: "#e8590c"}]
    tables: {"netops/routers": {set: [[r1-customer, "your commit"]]}}
  - caption: "ctl asks Gitea to merge r1-customer into main, some day: a pull request, number 1. Nothing moves on main."
    send: [{path: [ctl, sw1, git], label: "POST /pulls", color: "#1c7ed6"}]
    tables: {"netops/routers": {set: [["pull 1", "r1-customer → main, open"]]}}
  - caption: "r1's agent polls as always and gets main's r1/frr.conf: still without 10.1.1.0/24, so nothing to apply."
    send: [{path: [r1, sw1, git], label: "GET r1/frr.conf", color: "#1c7ed6"}, {path: [git, sw1, r1], label: "unchanged", color: "#2b8a3e", at: 0.9}]
  - caption: "alex reads the diff and approves. The pull request may now be merged; merging it is the next lab."
    tables: {"netops/routers": {set: [["pull 1", "open, 1 approval"]]}}
```

**Predict.** `hosts/r1.yaml` gains two lines. How many lines does `r1/frr.conf` gain, and why?

**Task 3.** On a branch `r1-customer`, add the prefix to r1's data, render, commit, push the branch and open a pull request:

```bash on:ctl
git switch -c r1-customer
sed -i 's|^originate: \[\]|originate:\n  - 10.1.1.0/24|' hosts/r1.yaml
python3 tools/render.py
git diff
git add hosts/r1.yaml r1/frr.conf
git commit -m "r1: announce the customer prefix 10.1.1.0/24"
git push -u origin r1-customer
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/repos/netops/routers/pulls \
  -d '{"title": "r1: announce the customer prefix 10.1.1.0/24", "head": "r1-customer",
       "base": "main", "body": "A customer behind r1 gets 10.1.1.0/24. r1 routes it to a blackhole for now and announces it to r2."}' \
  | jq '{number, state, mergeable, html_url}'
```

| Part | What it does |
|---|---|
| `sed -i 's\|^originate: \[\]\|originate:\n  - 10.1.1.0/24\|'` | replaces the empty list with a list of one prefix; `\n` in GNU sed's replacement is a new line |
| `python3 tools/render.py` | writes `r1/frr.conf` again from the data; it prints each file it rendered |
| `"head"`, `"base"` | the branch with the change, and the branch it should go into (Gitea API, `POST /repos/{owner}/{repo}/pulls`) |
| `mergeable` | whether Gitea can merge it without a conflict; whether it *may* is the branch rule's question |

### What happened

`git diff` showed the data and the rendered file changing together (trimmed):

```text
--- a/hosts/r1.yaml
+++ b/hosts/r1.yaml
-originate: []
+originate:
+  - 10.1.1.0/24
--- a/r1/frr.conf
+++ b/r1/frr.conf
+ip route 10.1.1.0/24 blackhole
+!
+  network 10.1.1.0/24
```

The Predict: three lines, the static route, a `!` separator and the `network` statement, because the template turns each `originate` entry into a route and an announcement.

```json
{"number": 1, "state": "open", "mergeable": true, "html_url": "http://git:3000/netops/routers/pulls/1"}
```

Run *BGP routes on r2* from **Tests**: no `10.1.1.0/24` yet. The change exists only on a branch; the agents read `main`. In Gitea, open **Pull Requests → #1 → Files changed** for the same diff. Within a few seconds alex approves it, and he opens a pull request of his own, which you review in the next lab.

```show
title: "Your branch next to main, as Git draws it"
text: "Step through Task 3's push and pull request, in a run of this lab."
simplifies: "Only the last four commits; the push's hint lines from Gitea and the rendering lines are left out. The pull request's reply is trimmed to three fields."
scene:
  - {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "gitops-repo-push run on pyite/auto, Git 2.47.3 (Dec 21)"}
  - type: tree
    layout: graph
    rows: [main, r1-customer]
    pins: {main: info, r1-customer: ok}
    from: "gitops-repo-push run, git log --graph --oneline --all -4 (Dec 21)"
    nodes:
      - {id: eaead08, row: main, label: TCP MD5 password}
      - {id: 9f2df30, row: main, parents: [eaead08], label: password out of Git}
      - {id: c01bb3a, row: main, parents: [9f2df30], label: README}
      - {id: e33d8bc, row: r1-customer, parents: [c01bb3a], label: "r1: 10.1.1.0/24", hidden: true}
start: {pins: {main: c01bb3a}}
simulate:
  - caption: "Before Task 3: main ends at c01bb3a, the README commit."
    mark: {c01bb3a: {text: main ends here, tone: info}}
  - caption: "The commit on the new branch r1-customer has c01bb3a as its parent. Only main is protected, so pushing a new branch is allowed."
    run:
      cmd: git push -u origin r1-customer
      out: |
        To http://git:3000/netops/routers.git
         * [new branch]      r1-customer -> r1-customer
      hl: {"[new branch]": ok}
    add: [e33d8bc]
    pins: {r1-customer: e33d8bc}
    mark: {c01bb3a: null}
  - caption: "The pull request asks to merge r1-customer into main. It is open, and Git could merge it without a conflict (mergeable). main hasn't moved."
    run:
      cmd: "curl -sS … …/pulls/1 | jq -c '{number, state, mergeable}'"
      out: '{"number":1,"state":"open","mergeable":true}'
      hl: {'"state":"open"': info, '"mergeable":true': ok}
    mark: {e33d8bc: {text: "pull request #1: open", tone: info}, c01bb3a: {text: main unchanged, tone: muted}}
```

```quiz
question: "alex approved pull request #1. Then you push one more commit to r1-customer. What happens to his approval, with this rule?"
choices:
  - text: "It is dismissed: he approved other content, so the pull request needs a new approval"
    correct: true
    why: "dismiss_stale_approvals removes approvals once new commits change what the pull request would merge."
  - text: "It stays, because he approved the pull request, not one commit"
    why: "That is what happens without dismiss_stale_approvals, and it is why the option exists: the approval would cover a change he never saw."
  - text: "The pull request closes and you open a new one"
    why: "A pull request follows its branch: new commits simply appear in it."
```

## Summary

- A forge keeps ordinary bare repositories and adds what Git lacks: accounts, permissions, pull requests, reviews and branch protection.
- An access token stands in for your password. It does only what its scopes allow, and you can delete it without changing anything else.
- You pushed the repository to Gitea with a token from Git's credential store, so the remote's URL holds no secret. The store itself is a plain file, protected only by its permissions.
- In the pull model nothing logs in to the router. Its agent asks Gitea for the file on main every 10 seconds and applies only the difference, so applying the same file twice changes nothing.
- You protected main and saw your own direct push refused, although you are an owner: the rule has no list of exceptions, and Gitea checks it on the server.
- You proposed a change as a branch and a pull request. The routers did nothing with it, because the agents read main and nothing else.
- One line of data became three lines of router configuration, because the template turns each prefix into a static route and an announcement. The pull request's diff shows both files.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Forge | a server that keeps Git repositories and adds accounts, pull requests and reviews around them | Scenario |
| Pull request | a request to merge one branch into another, with a place to discuss the diff | A forge: Git, plus people and rules |
| Branch protection | rules a push or a merge must pass | A forge: Git, plus people and rules |
| Access token | a long random string made for one purpose, which you can delete without changing your password | Access tokens and scopes |
| Scope | what a token may read or write, area by area | Access tokens and scopes |
| Credential store | Git's helper that reads logins for a URL from a plain file in your home folder | Part 1 — The repository moves to Gitea |
| GitOps agent | a program on the router that fetches its file from main and applies it when the result changes | A pull-based GitOps agent |
| Pull model | the router reaches out for its configuration; nothing logs in to it to push a change | A pull-based GitOps agent |
| Pre-receive hook | the server-side hook that runs first on a push and can reject all of it | Part 2 — Lock main |
| Mergeable | whether Gitea can merge a pull request without a conflict, not whether the rules allow it | Part 3 — A change as a pull request |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check gitops-repo-push
```

## Security lens

- Your token sits in clear text in `~/.git-credentials`. Anyone who reads that file can push as you. Give it the fewest scopes that work and delete it in **Settings → Applications** when ctl is retired; `git credential-cache` keeps logins in memory only, for a time you choose.
- The agents' token can only read `netops/routers`. If a router is taken over, the attacker reads the configuration but can't change `main`. Check what a token can do with `curl -H "Authorization: token …" http://git:3000/api/v1/user`.
- Whoever can merge to `main` changes the network. Gitea's merge allowlist (`enable_merge_whitelist`) can narrow that to a team; the audit trail is each pull request's reviews and `git log` on `main`.
- Gitea's own traffic stays inside the lab: `[cron.update_checker] ENABLED = false` and `OFFLINE_MODE = true`. A forge that phones home tells someone outside which version you run.

## Further consideration

1. The agents poll every 10 seconds. What would you gain and lose with a webhook, where Gitea calls the routers when `main` changes, instead of polling?
2. `main` now needs one approval. On a team of two, what happens when one of you is on holiday, and how do teams handle urgent changes without weakening the rule for everyone?

## Reference

- strk, [Welcome to Gitea](https://blog.gitea.com/welcome-to-gitea/), Gitea blog, 8 December 2016: "a community fork of the popular self-hosted Git service Gogs", "the single-maintainer management model of Gogs frustrating", the fork at the beginning of November 2016, three owners elected yearly and maintainers voting on contributions (Introduction)
- [Git password authentication is shutting down](https://github.blog/changelog/2021-08-12-git-password-authentication-is-shutting-down/), GitHub changelog, 12 August 2021: passwords no longer accepted for Git operations from 13 August 2021 (Concepts, Going deeper fold)
- Matthew Langlois, [Token authentication requirements for Git operations](https://github.blog/security/application-security/token-authentication-requirements-for-git-operations/), GitHub blog, 15 December 2020: account passwords no longer accepted for Git operations from 13 August 2021; tokens unique, revocable, limited and random (Concepts, Going deeper fold)
- [GitHub Docs: About protected branches](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches): branch protection rules can require that "all pull requests receive a specific number of approving reviews" before a merge (Introduction)
- [GitLab Docs: Protected branches](https://docs.gitlab.com/user/project/repository/branches/protected/): merge requests; who can push and merge, force push permissions (Introduction)
- [Gitea docs, Installation from binary](https://docs.gitea.com/installation/install-from-binary/): the `git` account, `/var/lib/gitea`, `/etc/gitea/app.ini`, `INSTALL_LOCK` without the web installer (Concepts)
- [Gitea docs, Configuration cheat sheet](https://docs.gitea.com/administration/config-cheat-sheet/): `INSTALL_LOCK`, `OFFLINE_MODE`, `ROOT_URL`, `DISABLE_REGISTRATION`, `[cron.update_checker] ENABLED` (Concepts, Security lens)
- [Gitea docs, Command line](https://docs.gitea.com/administration/command-line/): `gitea admin user create` (Concepts)
- [Gitea docs, API usage](https://docs.gitea.com/development/api-usage/): the `Authorization: token` header, creating a token with basic authentication, scopes, `sha1` shown once (Concepts, Part 1)
- [Gitea API, Create an access token](https://docs.gitea.com/api/operations/user-create-token/): `POST /users/{username}/tokens` (Part 1)
- [Gitea API, Get the metadata and contents of a file](https://docs.gitea.com/api/operations/repo-get-contents/): what the agent reads, `last_commit_sha` (Part 1)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): push and force-push settings, required approvals, dismissing stale approvals, blocking on rejected reviews, the merge allowlist (Part 2, Security lens)
- [Gitea API, Create a branch protection](https://docs.gitea.com/api/operations/repo-create-branch-protection/): the rule's fields (Part 2)
- [Gitea docs, Pull Request](https://docs.gitea.com/usage/issues-prs/pull-request/): what a pull request is, reviews (Concepts, Part 3)
- [Gitea API, Create a pull request](https://docs.gitea.com/api/operations/repo-create-pull-request/) and [Merge a pull request](https://docs.gitea.com/api/operations/repo-merge-pull-request/): `head`, `base`, `Do` (Part 3)
- [Pro Git, §8.3 Git Hooks](https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks): the server-side `pre-receive` hook (Part 2)
- [git-credential-store(1)](https://git-scm.com/docs/git-credential-store) and [git-credential-cache(1)](https://git-scm.com/docs/git-credential-cache): `~/.git-credentials` and its format, stored "unencrypted on disk, protected only by filesystem permissions", keeping logins in memory (Concepts, Part 1, Security lens)
- [OpenGitOps, principles](https://opengitops.dev/): declarative, versioned and immutable, pulled automatically, continuously reconciled (Concepts)
- [FRR docs, frr-reload.py](https://docs.frrouting.org/en/latest/frr-reload.html): `--reload` applies only the difference (Concepts, Part 1)
- [FRR docs, Static route commands](https://docs.frrouting.org/en/latest/static.html): a blackhole route "drops all traffic" (Part 3)
- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): `network`, `bgp network import-check`, `neighbor PEER password` (Scenario, Part 3)
- [curl(1)](https://curl.se/docs/manpage.html) and [jq manual](https://jqlang.org/manual/): `-u`, `-H`, `-X`, `-d`; `-r` and object construction (Parts 1–3)
