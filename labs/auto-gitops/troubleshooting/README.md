# Git and review troubleshooting

## Before you start

- `gitops-repo-push`, `gitops-repo-review`, `gitops-repo-hooks`, `gitops-repo-secrets`: the repository, its protected `main`, pull requests and reviews, the pre-commit hooks, the agents on r1 and r2.
- `bash-git`: branches, merges and `git log`.

## Scenario

A week after the move to Gitea, three tickets wait in the team's queue. Each comes from someone who saw a symptom, not a cause. Your job is to find the cause, fix it with the smallest change, and confirm the fix the way the person who filed the ticket would.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: `/root/routers`, your application programming interface (API) token in `~/.config/gitea/token`, Git's login in `~/.git-credentials` | `eth1` `192.168.0.10/24` |
| `git` | Gitea 28.5 on `http://git:3000/`; alex-bot approves sam's pull requests when `tools/render.py --check` passes | `eth1` `192.168.0.20/24` |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001, applying `r1/frr.conf` from `main` every 10 seconds | `eth1` `192.168.0.1/24`, `eth2` `10.0.1.0/31` |
| `r2` | FRR 10.4, AS65002, applying `r2/frr.conf` the same way | `eth1` `192.168.0.2/24`, `eth2` `10.0.1.1/31` |

The Border Gateway Protocol (BGP) session r1–r2 carries each router's prefixes to the other. Your Gitea account is `sam` (test password in `/root/gitea-login.txt`); `main` needs one approval and refuses direct pushes, as you set it up.

> **What's real here.** Gitea, Git, pre-commit and the agents are the real programs; every message you read comes from them. alex is a small program on `git` (alex-bot) that reviews your pull requests.

## Concepts for this lab

### A method for a Git problem

Git problems feel mysterious because several programs are involved: your Git, Gitea, its hooks, the agents. The method is the same for each ticket:

1. **Reproduce the symptom** with the person's own command, and read every line it prints: Git passes on the server's messages with `remote:` in front.
2. **Name the parties.** For a push: your Git, the login it sends, Gitea's permission check, the branch rule. For a lost change: the commits on `main`. For a hook: the file Git runs and where Git looks for it.
3. **Compare what you expected with what is.** Ask Gitea what it knows (its API), ask Git what it is set to (`git config --show-origin`), ask the history what changed (`git log`, `git show`).
4. **Fix the cause, not the symptom**, through the team's normal path: on `main`, that means a pull request.
5. **Confirm** with the original command, and with the network's own state.

### Where Git's settings come from

`git config` reads several files and the last one wins: the system file, your global `~/.gitconfig`, the repository's `.git/config` (git-config(1)). `git config --show-origin --list` prints every setting with the file it came from, which settles "why does Git do that on this machine and not on mine".

### Commits a merge brings in

A merge commit has two parents. `git log -S <text>` lists commits that change how often a text occurs; by default it shows no diff for merge commits, and `git log -p` doesn't show their changes either. To see what a merge changed compared to one side, diff it against that parent: `git diff <merge>^1 <merge>` is what the merge did to the branch it was merged into (`^1` is the first parent, `^2` the second; gitrevisions(7)), and `git diff <merge>^2 <merge>` what it did to the branch that was merged.

## Part 1 — Ticket 1: the push is refused

> **Ticket.** "I can't push my branch to Gitea from ctl. curl with my token works fine, so Gitea is up and my account is fine. — sam"

### Where to look

Reproduce it first. Push a test branch and read every line:

```bash on:ctl
cd /root/routers
git push origin origin/main:refs/heads/test-push
```

`origin/main:refs/heads/test-push` pushes the commit `origin/main` points at to a new branch `test-push` on Gitea; nothing else changes.

```show
title: "The parties in a push"
text: Step through what decides whether a push is accepted.
simplifies: "The HTTP exchanges are drawn as single dots; Git first asks what the server has, then sends."
simulate:
  - caption: "Git on ctl needs a login for http://git:3000. It asks its credential helper, which reads a file, and sends what it finds with the request."
    send: [{path: [ctl, sw1, git], label: "push + login", color: "#e8590c"}]
  - caption: "Gitea finds the account and the token, then asks two questions: may this token do this kind of request, and may this account write to this repository?"
  - caption: "Only then does the branch rule apply, for main. A new branch has no rule. Gitea's answer travels back through Git."
    send: [{path: [git, sw1, ctl], label: "accepted or refused", color: "#1c7ed6"}]
```

curl works with `~/.config/gitea/token`. So compare: what does Git send, and is it the same thing? Git's credential store keeps one line per server, a Uniform Resource Locator (URL) `http://user:password@host` (git-credential-store(1)). Ask Gitea about each token the same way:

```bash on:ctl
curl -sS -H "Authorization: token $(cat ~/.config/gitea/token)" http://git:3000/api/v1/user | jq '{login}'
curl -sS -u sam:sam-lab-pw1 http://git:3000/api/v1/users/sam/tokens | jq -c '.[] | {name, scopes, token_last_eight}'
```

The second command lists your tokens with their scopes and the last eight characters of each, so you can tell which one is in which file (Gitea API, List the authenticated user's access tokens; Gitea docs, API usage on scopes).

**Predict.** If the token in one file differs from the other, which of the scopes in `gitops-repo-push`'s table does a push need?

**Task 1.** Make `git push` from ctl work again, without putting a secret into the remote's URL. Test it with **Push a test branch**.

**What the check confirms.** On ctl, with Git's stored login and no prompt, it pushes `origin/main` as a new branch to Gitea and deletes the branch again.

## Part 2 — Ticket 2: the office prefix is gone

> **Ticket.** "Since Thursday evening, Dec 17, nothing from the office network 10.2.2.0/24 behind r2 reaches r1's side. Nobody asked for the office to be removed. — network operations"

### Where to look

Start with the network. Run **BGP routes on r1**: which prefixes from AS65002 are there? Then go backwards along the path a change takes: r2's agent applies `main`, so what does `main` say?

```bash on:ctl
cd /root/routers
git fetch origin
git show origin/main:hosts/r2.yaml | tail -4
git log --oneline -S 10.2.2.0/24 origin/main -- hosts/r2.yaml
git log --graph --oneline -8 origin/main
```

Run **What r2's agent did** as well: the log line names the commit r2 applied last.

```show
title: "Live: r2's BGP UPDATE messages to r1"
text: "Start this card. Each time r2's agent applies a new r2/frr.conf, BGP UPDATEs cross r1–r2: a withdrawal when a prefix leaves, an announcement when it comes back."
live:
  link: r2:eth2
  filter: BGP
  match: UPDATE
```

`git log -S` lists the commit that added the prefix. If no ordinary commit removed it, look at the merge commits, which `-S` doesn't show by default. Compare each one with its first parent, the `main` it was merged into:

```bash on:ctl
git log --merges --oneline origin/main
git diff <merge>^1 <merge> -- hosts/r2.yaml r2/frr.conf
```

| Command | What it shows |
|---|---|
| `git log --merges` | only commits with more than one parent |
| `git diff <merge>^1 <merge>` | what the merge did to `main` as it was just before |

**Predict.** Two branches changed the same line, the `originate:` list in `hosts/r2.yaml`. What does Git do when it merges them, and who decides what the merged file says?

**Task 2.** Make r2 announce both `10.2.2.0/24` and `10.2.3.0/24` again, through a pull request: `main`'s rule stays as it is. Test it with **BGP routes on r1**.

**What the check confirms.** r1 has a BGP route from r2 for each of the two prefixes; `hosts/r2.yaml` on Gitea's `main` lists both; and `main`'s rule still refuses pushes and force pushes.

## Part 3 — Ticket 3: the hook never runs

> **Ticket.** "alex-bot asked for a render on one of my pull requests: the rendered file was stale. But we have a render hook exactly for that, and pre-commit run --all-files does fail on such a change. Why didn't my commit fail? — sam"

### Where to look

Reproduce it with **Commit unrendered data, in a throwaway copy**, which commits a data change without rendering in a temporary worktree. Then run the hooks by hand on the same kind of change:

```bash on:ctl
cd /root/routers
pre-commit run --all-files
ls -l .git/hooks/pre-commit
head -5 .git/hooks/pre-commit
```

pre-commit by hand and a real commit disagree. pre-commit by hand doesn't need Git's hook mechanism at all; a commit does. So the question is narrower: when Git makes a commit, which file does it run?

```show
title: "How Git finds its pre-commit hook"
text: Step through what Git does at git commit.
simplifies: "Only the pre-commit hook is drawn; Git looks up every hook the same way."
stage:
  nodes:
    commit: {at: [60, 120], icon: "⌨", label: "git commit"}
    cfg: {at: [280, 40], icon: "⚙", label: "Git's configuration"}
    dir: {at: [280, 200], icon: "📁", label: "hooks folder"}
    hook: {at: [500, 200], icon: "🪝", label: "pre-commit"}
  links:
    - commit-cfg
    - commit-dir
    - dir-hook
simulate:
  - caption: "Git reads its configuration first: the system, global and repository files, last one wins."
    send: [{from: commit, to: cfg, label: "settings", color: "#1c7ed6"}]
  - caption: "From the settings Git knows which folder holds the hooks. By default that is .git/hooks of this repository."
    send: [{from: commit, to: dir, label: "which folder?", color: "#1c7ed6"}]
  - caption: "If that folder has an executable file named pre-commit, Git runs it. If it has none, Git commits without running anything, and says nothing."
    send: [{from: dir, to: hook, label: "run if there", color: "#2b8a3e"}]
```

githooks(5) says where Git looks for hooks and which setting changes that. Compare with what this machine says, and where each setting comes from:

```bash on:ctl
git config --show-origin --list | grep -i hook
GIT_TRACE=1 git commit --allow-empty -m "trace" 2>&1 | grep -i hook; git reset -q --soft HEAD~1
```

`GIT_TRACE=1` makes Git print each program it runs (git(1)); a hook that runs shows up there.

**Predict.** If Git looks for hooks in another folder, what does `pre-commit install` say when you run it again?

**Task 3.** Make a commit on ctl that changes `hosts/` without rendering fail again, while a rendered one still goes through. Test it with **Commit unrendered data, in a throwaway copy**.

**What the check confirms.** In a temporary worktree of `main` on ctl, a commit of `hosts/r2.yaml` without rendering fails, and the same change rendered commits.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check gitops-troubleshooting
```

## Security lens

- Tokens are separate keys to the same account. List them now and then (**Settings → Applications**), delete the ones nobody can name, and give each the scopes its job needs.
- A conflict resolution is a change nobody proposed. Gitea shows the merge commit's diff like any other; review it, or resolve conflicts on the branch before merging so the pull request's diff contains the resolution.
- A hook that never runs fails silently. A check on the server side (alex-bot here, a Gitea Actions job in a real team) is what makes the rule hold whatever each clone is set to.
- Git's global settings apply to every repository on the machine. A setting someone else left in `~/.gitconfig` or the system file can change what runs at every commit.

## Further consideration

1. Ticket 2's merge was made on a laptop and pushed, back when `main` wasn't protected. With today's rule, where in the team's process would the same conflict have to be resolved, and who would see the result?
2. Ticket 3 was caught by alex-bot. What would you need for a check on the server that refuses the pull request outright, instead of a review a person can overrule?

## Reference

- [git-push(1)](https://git-scm.com/docs/git-push): refspecs `src:dst`, `--delete` (Part 1)
- [git-credential-store(1)](https://git-scm.com/docs/git-credential-store): the file format, one line per server (Part 1)
- [gitcredentials(7)](https://git-scm.com/docs/gitcredentials): how Git asks helpers for a login (Part 1)
- [Gitea docs, API usage](https://docs.gitea.com/development/api-usage/): tokens and scopes (Part 1)
- [Gitea API, List the authenticated user's access tokens](https://docs.gitea.com/api/operations/user-get-tokens/): `name`, `scopes`, `token_last_eight` (Part 1)
- [Gitea API, Get the authenticated user](https://docs.gitea.com/api/operations/user-get-current/) (Part 1)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/) (Part 2)
- [git-log(1)](https://git-scm.com/docs/git-log): `-S`, `--merges`, `--graph`, merge commits without diffs by default (Concepts, Part 2)
- [git-diff(1)](https://git-scm.com/docs/git-diff): comparing two commits (Concepts, Part 2)
- [gitrevisions(7)](https://git-scm.com/docs/gitrevisions): `<rev>^1`, `<rev>^2` (Concepts, Part 2)
- [git-merge(1)](https://git-scm.com/docs/git-merge): how conflicts are presented and resolved (Part 2)
- [githooks(5)](https://git-scm.com/docs/githooks): where Git looks for hooks (Part 3)
- [git-config(1)](https://git-scm.com/docs/git-config): the files, their order, `--show-origin` (Concepts, Part 3)
- [git(1)](https://git-scm.com/docs/git): `GIT_TRACE` (Part 3)
- [pre-commit documentation](https://pre-commit.com/): `pre-commit install`, `pre-commit run --all-files` (Part 3)
- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): `show bgp ipv4 unicast` (Part 2)
