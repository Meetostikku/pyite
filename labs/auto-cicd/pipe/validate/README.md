# Validate: FRR dry-runs every candidate, the plan kept as an artifact

## Introduction

**The pipeline so far.** `cicd-primer` tells the story of continuous integration (CI): merge at least daily,
and let an automated build with tests check each merge. In `cicd-pipe-runner` the first check arrived: every pull request is
linted and rendered before anyone merges it.

**What validate adds.** A linter knows the file's format, not the router's rules. The **validate** stage gives
each rendered configuration to the software that will run it, here FRRouting (FRR), and asks two questions
without changing anything: would you accept this, and what would you change? Concepts explains how FRR
answers both.

**Where it came from: the 2002 workshop.** The report of a 2002 workshop on network management,
Request for Comments (RFC) 3535, holds the operators' list of needs; `py-net-netconf` tells the
workshop's story. One of them is the idea behind this stage: keep sending a configuration
to a device apart from making it active, which Concepts quotes
([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)).

**Where this lab fits.** This is the second lab of the series *A pipeline from pull request to production*
in the module on pipelines for network changes (`auto-cicd`). It keeps the runner and the lint check from
`cicd-pipe-runner`, adds a secret for the staging routers and a validate stage whose plan is kept as an
artifact. `cicd-pipe-deploy` then puts merged changes on staging and, after an approval, on prod.

## Before you start

- `cicd-pipe-runner`: the runner, the workflow and the required lint check this lab builds on. Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own branches, pull requests and files from the earlier labs are replaced by the reference ones.
- `auto-iac-templates`: rendering router configuration from data and a template.

You also need to know what an Internet Protocol (IP) prefix and its length are, and that a server answers each Hypertext Transfer Protocol (HTTP) request with a status code, such as 200 or 401.

## Scenario

Every pull request is now linted and rendered. But a file can be perfect YAML Ain't Markup Language (YAML) and render cleanly and still be a configuration that FRRouting (FRR), the routers' software, won't take: a prefix length of 33, a keyword in the wrong place.

The team wants the real router software to judge each candidate before anyone merges it, and a record of exactly what each router would change. The staging routers s1 and s2 can do both through their deploy application programming interface (API); the pipeline needs a credential for them.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation; the deploy tokens in `/root/deploy-tokens.txt` | `192.168.0.10` |
| `git` | Gitea 28.5 with Actions | `192.168.0.20` |
| `runner` | the runner, registered in `cicd-pipe-runner`, label `pyite` | `192.168.0.30` |
| `s1`, `s2` | staging, FRR 10.4, deploy API on port 8080 | `192.168.0.11`, `.12` |
| `p1`, `p2` | prod, FRR 10.4, deploy API on port 8080 | `192.168.0.1`, `.2` |

## Concepts for this lab

### Lint checks the data; validate asks the platform

`lint` knows YAML's rules and the template's keys. It doesn't know FRR's rules: `render.py` happily writes `ip route 10.1.1.0/33 blackhole`, because to the template a prefix is just text. Only FRR knows that an IPv4 prefix length stops at 32. So the second stage, **validate**, gives each rendered file to the software that will run it and asks: would you accept this, and what would you change?

FRR answers both questions with two of its own tools:

- `vtysh --dryrun -f FILE`: "Check configuration for validity and exit" (`vtysh --help`). It parses every line as if it were typed, names each line it refuses, and exits non-zero if there was one.
- `frr-reload.py --test FILE`: compares the file with the running configuration and prints what a reload would do, as **Lines To Delete** and **Lines To Add**, without changing anything (FRR docs, frr-reload.py).

The deploy API on each router, `netapply` (read it on s1: `cat /usr/local/bin/netapply`), runs both for `POST /check`: 422 with vtysh's message if FRR refuses the file, else 200 with the diff. It stands in for the HTTP API a vendor's router offers. `tools/deploy.py staging check` sends each staging router its own file and saves the diffs in `build/staging/plan/`.

Asking a router "would you take this?" without making it act is something operators had to request. Their list of needs, from a 2002 workshop (Introduction), says: "It is important to distinguish between the distribution of configurations and the activation of a certain configuration" ([Request for Comments (RFC) 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)). On a device that can't tell the two apart, sending a file is already changing the network, and the first test of a change is the change itself.

The Network Configuration Protocol (NETCONF) later gave the idea a standard form. Its validate capability means "checking a complete configuration for syntactical and semantic errors before applying the configuration to the device". Notice how little it guarantees, though: a device that offers it "checks at least for syntax errors" ([RFC 6241 §8.6.1](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.6.1)). Keep the same modest expectation of this stage. A dry run shows that FRR understands every line. Whether the lines describe the network you wanted is a question for staging, in the next lab.

### Secrets: a credential the pipeline holds, and the repository doesn't

The deploy API wants `Authorization: Bearer <token>`, one token per environment, so a staging token can't change prod. The token must not be in the repository: everyone who can read the repository, and every copy of it, would hold it (`gitops-repo-secrets`). Gitea Actions **secrets** store it in Gitea instead, for a user, an organization or a repository, and a workflow reads it as `${{ secrets.NAME }}` (Gitea docs, Secrets). Names use letters, digits and underscores, and can't start with `GITEA_` or `GITHUB_`.

Three properties matter here. The API returns a secret's name, never its value, so nobody reads it back. A job gets it only where the workflow names it: give it to the one step that needs it, in that step's `env:`. And the runner masks it in the job log, printing `***` where the value would appear. Masking is a safety net, not a guarantee: a step that prints the value base64-encoded, or one character per line, gets it past the mask.

### Stages, needs and artifacts

`needs: lint` makes `validate` wait for `lint` and skip if it fails: there is no point asking FRR about a file that doesn't parse. Jobs without `needs` run side by side. Each job starts in a fresh directory, so `validate` checks out and renders again: what it validates is built from the commit itself, not from leftovers.

An **artifact** is a file a run keeps after its jobs end: a test report, a built image, here the plan. GitHub's `actions/upload-artifact` does it, but that is an action, fetched from outside.

`tools/upload-artifact.py` does the same with plain HTTP: the runner gives every step `ACTIONS_RUNTIME_TOKEN`, a signed token that names its run and job, and `ACTIONS_RESULTS_URL`; the script zips the files and sends them to Gitea's artifact service in three calls (create, upload, finalize; read the script). Gitea lists them under the run, each with the time it expires.

## Part 1 — The staging token as a secret

### The idea

The token is in `/root/deploy-tokens.txt` on ctl, where the team lead keeps it. It goes to Gitea once, through the API, and from then on only the pipeline uses it.

```show
title: "A secret's way from ctl to one step"
text: Step through where the staging token travels.
simplifies: "Each HTTP exchange is one dot; the job's other steps are left out."
tables:
  "who holds the staging token":
    columns: [where, holds it]
    rows:
      - [ctl /root/deploy-tokens.txt, "yes"]
      - [the repository, "no"]
simulate:
  - caption: "ctl stores the token as the repository's secret STAGING_DEPLOY_TOKEN. Gitea keeps it encrypted; the API will list its name, never its value."
    send: [{path: [ctl, sw1, git], label: "PUT actions/secrets", color: "#1c7ed6"}]
    tables: {"who holds the staging token": {set: [[Gitea, "yes, encrypted"]]}}
  - caption: "A job that names the secret in a step's env: gets it with the job, from Gitea."
    send: [{path: [git, sw1, runner], label: "job + secret", color: "#2b8a3e"}]
    tables: {"who holds the staging token": {set: [["runner, that one step", "while it runs"]]}}
  - caption: "The step sends it to s1's deploy API as Authorization: Bearer. The log shows *** instead."
    send: [{path: [runner, sw1, s1], label: "POST /check (Bearer)", color: "#e8590c"}]
```

```show
title: "The secret: stored, listed without its value, masked in the log"
text: "Task 1's two API calls on ctl, then the validate job's log from a later run: where the value shows, and where it doesn't."
simplifies: "The job log is cut to the one step that names the secret; the token's value itself is never shown anywhere."
scene:
  - {type: terminal, id: ctl, host: "root@ctl", prompt: "#", from: "cicd-pipe-validate, Gitea 28.5 API, README run of Task 1"}
  - {type: terminal, id: job, host: "the validate job's log", prompt: "Run", from: "cicd-pipe-validate, the validate job's log (Dec 21 series run, pull request #3)"}
simulate:
  - caption: "ctl reads the value from a file and sends it once, in the body of a PUT. Gitea answers 201 Created."
    run:
      ctl:
        cmd: "curl -sS -o /dev/null -w '%{http_code}\\n' … -X PUT …/actions/secrets/STAGING_DEPLOY_TOKEN -d …"
        out: "201"
        hl: {"201": ok}
  - caption: "Listing the secrets gives the name and when it was made, but no value: there is no field for it. A secret can be replaced or deleted, never read back."
    run:
      ctl:
        cmd: "curl -sS -H \"Authorization: token $T\" …/actions/secrets | jq -c '.[]'"
        out: '{"name":"STAGING_DEPLOY_TOKEN","description":"","created_at":"2026-12-19T04:15:21Z"}'
        hl: {"STAGING_DEPLOY_TOKEN": info}
  - caption: "In a run, only the step whose env: names the secret gets it, as DEPLOY_TOKEN. The log prints that environment with the value replaced by ***."
    run:
      job:
        cmd: python3 tools/deploy.py staging check
        out: |
          shell: bash -e {0}
          env:
            DEPLOY_TOKEN: ***
        hl: {"***": ok}
  - caption: "The token works, though nobody saw it: s1 and s2 accept the dry run with 200, not 401."
    run:
      job:
        out: |
          == s1 (http://192.168.0.11:8080): check -> 200
          (no change: the router already runs this configuration)
          == s2 (http://192.168.0.12:8080): check -> 200
          (no change: the router already runs this configuration)
        hl: {"check -> 200": ok}
```

**Predict.** Once the secret is stored, how would you check its value is the right one?

**Task 1.** Store the staging token as a secret of `netops/routers`, then list the secrets:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
V=$(sed -n 's/^staging: //p' /root/deploy-tokens.txt)
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X PUT http://git:3000/api/v1/repos/netops/routers/actions/secrets/STAGING_DEPLOY_TOKEN \
  -d "$(jq -n --arg v "$V" '{data: $v}')"
curl -sS -H "Authorization: token $T" http://git:3000/api/v1/repos/netops/routers/actions/secrets | jq -c '.[]'
```

| Part | What it does |
|---|---|
| `sed -n 's/^staging: //p'` | prints only the value after `staging: `, so the token never appears on the command line you typed |
| `PUT …/actions/secrets/NAME` | creates or replaces the secret (Gitea API, Create or update a secret in a repository) |
| `jq -n --arg v "$V" '{data: $v}'` | builds the body `{"data": "…"}` with the value quoted correctly |

### What happened

```text
201
{"name":"STAGING_DEPLOY_TOKEN","description":"","created_at":"2026-12-19T04:15:21Z"}
```

`201 Created`, and the list has the name and when it was created, but no value. The Predict: you can't read it back, by design. You check a secret by using it: a job that calls the API with it and gets 200, not 401, which the next task does.

```quiz
question: "A colleague adds a step that runs echo \"$DEPLOY_TOKEN\" | rev. What does the job log show?"
choices:
  - text: "The token reversed, in clear text: the mask only hides the exact value"
    correct: true
    why: "The runner replaces the secret's exact string with ***. A transformed copy is a different string, so anyone who can change the workflow can leak it."
  - text: "*** like any other use"
    why: "Masking matches the value as stored; reversing it produces text the mask doesn't recognize."
  - text: "Nothing: the runner refuses steps that echo secrets"
    why: "The runner runs every step as written; that is why who may change workflows matters."
```

## Part 2 — A validate job and its plan

### The idea

`validate` renders staging, sends each file to its router's `POST /check`, and keeps `build/staging/plan/` as the artifact `plan`. A pull request that adds a prefix to r1 gets, in its plan, the two lines s1 would add. Staging stands in for prod here: the two run the same FRR and the same template, so a file FRR refuses on s1 is one it would refuse on p1.

```show
title: "lint, then validate"
text: Step through one pull request's run after Task 2.
simplifies: "Each HTTP exchange is one dot; the checkouts are left out."
simulate:
  - caption: "lint runs first: yamllint and render.py. validate needs lint, so it waits."
    send: [{path: [runner, sw1, git], label: "lint: success", color: "#2b8a3e"}]
  - caption: "validate renders staging and sends s1 its file. s1 runs vtysh --dryrun, then frr-reload.py --test, and answers with the diff."
    send: [{path: [runner, sw1, s1], label: "POST /check", color: "#e8590c"}, {path: [s1, sw1, runner], label: "200 + diff", color: "#c2255c", at: 0.9}]
  - caption: "The same for s2 with its own file."
    send: [{path: [runner, sw1, s2], label: "POST /check", color: "#e8590c"}, {path: [s2, sw1, runner], label: "200 + diff", color: "#c2255c", at: 0.9}]
  - caption: "upload-artifact.py zips the two diffs and hands them to Gitea's artifact service: the run now has an artifact named plan."
    send: [{path: [runner, sw1, git], label: "CreateArtifact … Finalize", color: "#1c7ed6"}]
```

```show
title: "lint, then validate, step by step"
text: "The push run on main after Task 2, as its two jobs and their steps, in the order they ran."
simplifies: "The two jobs' steps only; each step is marked with its result line from the job log."
scene:
  type: lanes
  lanes: [{lint: "job: lint"}, {validate: "job: validate"}]
  slots: [{co: "check out"}, {render: "lint, render"}, {check: "dry run on FRR"}, {art: "keep the plan"}]
  from: "cicd-pipe-validate, pr runs and the validate job's log (README run; steps: Dec 21 run)"
  items:
    - {id: l.co, lane: lint, at: co, text: "git fetch, checkout"}
    - {id: l.lint, lane: lint, at: render, text: "yamllint, render.py"}
    - {id: v.co, lane: validate, at: co, text: "git fetch, checkout", hidden: true}
    - {id: v.render, lane: validate, at: render, text: "render.py staging", hidden: true}
    - {id: v.check, lane: validate, at: check, text: "deploy.py check", hidden: true}
    - {id: v.art, lane: validate, at: art, text: "upload-artifact.py", hidden: true}
simulate:
  - caption: "lint runs first. validate has needs: lint, so it waits."
    pins: {now: co}
    mark: {l.co: ok, l.lint: {text: success, tone: ok}}
  - caption: "lint passed, so validate starts, on a fresh directory: it checks out the same commit and renders staging's two files again."
    add: [v.co, v.render]
    pins: {now: render}
    mark: {v.co: ok, v.render: {text: "s1.conf, s2.conf", tone: ok}}
  - caption: "s1 and s2 dry-run their files: check -> 200 from both, and no change, because main is what staging runs."
    add: [v.check]
    pins: {now: check}
    mark: {v.check: {text: "200, 200: no change", tone: ok}}
  - caption: "The two empty diffs are kept as the run's artifact: plan, 316 bytes."
    add: [v.art]
    pins: {now: art}
    mark: {v.art: {text: "plan: 316 bytes", tone: info}}
```

**Predict.** `main` already matches what s1 and s2 run. What will the plan say for the push run on `main`?

**Task 2.** On a branch `validate`, add this job at the end of `.gitea/workflows/pipeline.yaml`, below `lint` (same indentation as `lint:`), then open the pull request and merge it:

```yaml
  validate:
    needs: lint
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Render staging
        run: python3 tools/render.py staging
      - name: FRR on s1 and s2 dry-runs each candidate
        env:
          DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py staging check
      - name: Keep the plan as an artifact
        run: python3 tools/upload-artifact.py plan build/staging/plan
```

```bash on:ctl
cd /root/routers && git switch main && git pull -q && git switch -c validate
nano .gitea/workflows/pipeline.yaml     # add the job above
yamllint -f parsable .gitea/workflows/pipeline.yaml
git commit -am "pipeline: validate each candidate on staging FRR, keep the plan"
pr open
pr merge 3
sleep 20; pr runs 1
```

| Part | What it does |
|---|---|
| `needs: lint` | start after `lint` succeeds; skipped if it fails (GitHub Docs, Workflow syntax, `jobs.<id>.needs`) |
| `DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}` | the secret, given to this one step; `deploy.py` reads it from the environment |
| `upload-artifact.py plan build/staging/plan` | the artifact's name, then the files to keep |

### What happened

`pr log` with the validate job's number:

```text
== s1 (http://192.168.0.11:8080): check -> 200
(no change: the router already runs this configuration)
== s2 (http://192.168.0.12:8080): check -> 200
(no change: the router already runs this configuration)
artifact plan: 316 bytes, id 2
```

The Predict: no change on either router. Main is what staging runs, so the dry run passes and the diff is empty; an empty plan is a useful answer too. The run's artifacts:

```bash on:ctl
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
r=$(curl -sS -H "Authorization: token $T" "$U/actions/runs?branch=main&event=push&limit=1" | jq -r '.workflow_runs[0].id')
curl -sS -H "Authorization: token $T" "$U/actions/runs/$r/artifacts" | jq -c '.artifacts[] | {name, size_in_bytes, expires_at}'
```

On s1, `tail /var/log/netapply.log` shows each `POST /check` from `192.168.0.30`, the runner. The token worked: a wrong one would have been logged as `401`.

```quiz
question: "Why does validate check out and render again instead of using the files lint rendered?"
choices:
  - text: "Each job starts in a fresh directory, possibly on another runner; and rebuilding from the commit means what is validated is exactly that commit"
    correct: true
    why: "Jobs share nothing on disk. Rendering again from gitea.sha ties the plan to one commit, not to whatever was left in a directory."
  - text: "lint's files are deleted because lint failed"
    why: "validate only runs when lint succeeded; its files are gone because jobs never share a working directory."
  - text: "render.py writes different files each time"
    why: "It is deterministic: the same commit renders the same files. Rendering again is about where the files come from, not what they are."
```

## Part 3 — A prefix FRR refuses

### The idea

Make `validate` a required check, then propose a change that passes lint but not FRR: a customer prefix typed as `10.1.1.0/33`.

```show
title: "Where the bad prefix is stopped"
text: Step through Task 3's pull request.
simplifies: "Each HTTP exchange is one dot."
tables:
  "checks":
    columns: [check, state]
    rows:
      - ["pipeline / lint (pull_request)", waiting]
      - ["pipeline / validate (pull_request)", waiting]
simulate:
  - caption: "lint: network.yaml is valid YAML, and render.py writes ip route 10.1.1.0/33 blackhole without a complaint."
    tables: {"checks": {set: [["pipeline / lint (pull_request)", success]]}}
  - caption: "validate sends s1 its file. vtysh --dryrun refuses the line, and s1's deploy API answers 422."
    send: [{path: [runner, sw1, s1], label: "POST /check", color: "#e8590c"}, {path: [s1, sw1, runner], label: "422 rejected", color: "#c92a2a", at: 0.9}]
    tables: {"checks": {set: [["pipeline / validate (pull_request)", failure]]}}
  - caption: "main requires both checks: the pull request can't merge, and nothing reached any router."
```

```show
title: "Where the bad prefix is stopped: in the logs"
text: "Task 3's pull request: its two checks, then the validate job's log, which names the line FRR refused."
simplifies: "The log is the deploy step's output only; the s2 lines and the job's last line are from a Dec 21 run of the series."
scene: {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "cicd-pipe-validate, pr checks and pr log, README run of Task 3 and a Dec 21 run"}
simulate:
  - caption: "lint passes: 10.1.1.0/33 is a well-formed YAML string, and the template renders it. validate fails."
    run:
      cmd: pr checks 4
      out: |2
          check  pipeline / lint (pull_request): success (Successful in 1s)
          check  pipeline / validate (pull_request): failure (Failing after 1s)
      hl: {"success": ok, "failure": bad}
  - caption: "The validate job's log: s1's deploy API answers 422, and passes on what FRR's own parser said."
    run:
      cmd: pr log …    # the validate job
      out: |
        == s1 (http://192.168.0.11:8080): check -> 422
        FRR rejects the configuration (vtysh --dryrun):
      hl: {"check -> 422": bad}
  - caption: "Both lines that carry the prefix are unknown commands to FRR: no form of either takes a /33. Nothing was applied: a dry run stops before frr-reload.py."
    run:
      out: |
        line 12: % Unknown command[21]: ip route 10.1.1.0/33 blackhole
        line 22: % Unknown command[31]:   network 10.1.1.0/33
        Configuration file[/etc/frr/frr.conf] processing failure: 2
      hl: {"10.1.1.0/33": bad}
  - caption: "s2 is still checked, and its file is unchanged. Then the step exits 1 for s1's refusal, and the job, its check and the pull request go red."
    run:
      out: |
        == s2 (http://192.168.0.12:8080): check -> 200
        (no change: the router already runs this configuration)
        ##[error]Process completed with exit code 1.
      hl: {"check -> 200": ok, "exit code 1": bad}
```

**Predict.** s1 refuses the file. Has anything changed on s1?

**Task 3.** Add `pipeline / validate (pull_request)` to `main`'s required checks, then open the bad change:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH \
  http://git:3000/api/v1/repos/netops/routers/branch_protections/main \
  -d '{"enable_status_check": true, "status_check_contexts": ["pipeline / lint (pull_request)", "pipeline / validate (pull_request)"]}' \
  | jq -c .status_check_contexts
git switch main && git pull -q && git switch -c r1-bad-prefix
sed -i '0,/originate: \[\]/s//originate:\n      - 10.1.1.0\/33/' network.yaml
git diff
git commit -am "r1: announce 10.1.1.0/33"
pr open
sleep 25; pr checks 4
```

`sed '0,/re/s//…/'` changes only the first `originate: []`, r1's (GNU sed).

### What happened

```text
  check  pipeline / lint (pull_request): success (Successful in 1s)
  check  pipeline / validate (pull_request): failure (Failing after 1s)
```

The validate job's log names the line:

```text
== s1 (http://192.168.0.11:8080): check -> 422
FRR rejects the configuration (vtysh --dryrun):
line 12: % Unknown command[21]: ip route 10.1.1.0/33 blackhole
line 22: % Unknown command[31]:   network 10.1.1.0/33
Configuration file[/etc/frr/frr.conf] processing failure: 2
```

The Predict: nothing changed on s1. `vtysh --dryrun` parses into nothing, and the deploy API stops before `frr-reload.py`.

FRR says "Unknown command" for both lines that carry the prefix, the static route and the Border Gateway Protocol (BGP) `network` statement, because no form of either command takes a /33: to its parser, the whole line matches nothing. `line 12` and `line 22` are the lines in s1's candidate file. Lint passed, validate failed: each stage caught what it can know. Leave the pull request open.

```quiz
question: "Why validate on staging's FRR rather than only on prod's, where the change is going?"
choices:
  - text: "A dry run on prod is harmless too, but staging runs the same software, and the pipeline's pull request jobs then never need the prod token"
    correct: true
    why: "Pull request runs execute whatever the pull request's workflow says. Keeping the prod token out of them keeps an unreviewed workflow away from prod."
  - text: "Prod's FRR can't do a dry run"
    why: "Every FRR has vtysh --dryrun. The reason is about who holds the prod token, not what prod can do."
  - text: "Staging accepts more configurations than prod"
    why: "They run the same FRR 10.4; a file one refuses, the other refuses too."
```

## Summary

- Lint knows the rules of YAML and the template's keys. Only the router's own software knows whether it would accept the rendered file, so validate asks FRR.
- FRR's shell can parse a file without applying it, and its reload script can print the lines it would delete and add. The routers' deploy API runs both for a check request.
- A dry run shows that FRR understands every line. It doesn't show that the lines describe the network you wanted.
- You stored the staging token as a secret. Gitea lists its name but never its value, and you check it by using it.
- The runner masks the secret's exact value in the log. A transformed copy gets past the mask, so whoever can change the workflow can leak it.
- You added a validate job that waits for lint, renders the files again from the commit under test, and keeps the plan as an artifact of the run.
- You made validate a required check and proposed a prefix with length 33. Lint passed, FRR refused the file, and nothing changed on the router.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Validate | the stage that gives each rendered file to the software that will run it and asks whether it would accept it | Lint checks the data; validate asks the platform |
| Dry run | parsing a configuration and naming each refused line, without changing anything | Lint checks the data; validate asks the platform |
| Lines To Delete, Lines To Add | the reload script's list of what a reload would change on the running router | Lint checks the data; validate asks the platform |
| Deploy API | the HTTP interface on each router that checks and applies a configuration file | Lint checks the data; validate asks the platform |
| Secret | a credential stored in Gitea, which a workflow reads by name | Secrets: a credential the pipeline holds, and the repository doesn't |
| Masking | the runner prints asterisks in the job log where the secret's value would appear | Secrets: a credential the pipeline holds, and the repository doesn't |
| Artifact | a file a run keeps after its jobs end | Stages, needs and artifacts |
| Plan | the diffs that show what each staging router would change, kept as an artifact | Part 2 — A validate job and its plan |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cicd-pipe-validate
```

## Security lens

- A pull request's run executes the pull request's own workflow, so whoever opens one can make a step print or send `STAGING_DEPLOY_TOKEN`. That is acceptable for a staging dry-run token on a team you trust, and it is why the prod token stays out of every job a pull request runs.
- The deploy API logs every request with its source address (`/var/log/netapply.log`). Requests from anything but the runner, or a run of `401`, mean someone is using or guessing a token.
- Rotate a deploy token by changing it on the routers and with one `PUT` of the secret: no commit, no history to rewrite.
- The plan artifact shows configuration lines. Here there are no passwords in them; a configuration with secrets in it would need its artifacts treated like the secrets.

## Further consideration

1. Validate here asks FRR line by line. What would it take to also validate the result, such as "after this change r2 still has a route to every loopback", before merging?
2. The plan is a diff against what staging runs now. When staging and prod differ, what does that plan tell you about prod, and how would you get a plan for prod without the prod token in pull request runs?

## Reference

- [FRR docs, frr-reload.py](https://docs.frrouting.org/en/latest/frr-reload.html): `--test` shows what a reload would change, `--reload` applies it (Concepts, Parts 2–3)
- J. Schoenwaelder, [RFC 3535, Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html#section-3), May 2003, section 3: operators ask for distribution and activation of configurations to be separate (Introduction, Concepts)
- [RFC 6241, Network Configuration Protocol (NETCONF)](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.6.1), June 2011, section 8.6.1: what the validate capability checks (Concepts)
- [FRR docs, VTY shell](https://docs.frrouting.org/en/latest/vtysh.html) and `vtysh --help` on s1: `-C`, `--dryrun`, "Check configuration for validity and exit" (Concepts, Part 3)
- [Gitea docs, Secrets](https://docs.gitea.com/usage/actions/secrets): levels, naming rules, `${{ secrets.NAME }}` (Concepts, Part 1)
- [Gitea API, Create or update a secret in a repository](https://docs.gitea.com/api/operations/update-repo-secret/) and [List an repo's actions secrets](https://docs.gitea.com/api/operations/repo-list-actions-secrets/): Task 1
- [Gitea API, List artifacts of a workflow run](https://docs.gitea.com/api/): `GET /repos/{owner}/{repo}/actions/runs/{run}/artifacts` (Part 2)
- [GitHub Docs, Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): `jobs.<id>.needs`, `steps[*].env` (Concepts, Part 2)
- [GitHub Docs, Using secrets in GitHub Actions](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets): secrets passed through `env:`, redaction in logs (Concepts, Part 1)
- [actions/upload-artifact](https://github.com/actions/upload-artifact) and [actions/toolkit, artifact package](https://github.com/actions/toolkit/tree/main/packages/artifact): what `tools/upload-artifact.py` does in plain HTTP (Concepts)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): several required checks (Part 3)
