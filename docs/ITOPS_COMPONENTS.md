# IT operations components: ops-probe, pyite-pager, ntfy, Gatus, pyite-bots

The programs and servers the IT operations labs (`labs/ops-*`) start on their nodes, as the images ship them
(`images/host`, `images/auto`). None starts by itself: a lab's `configs/<node>.sh` writes the config and starts it.
Module labs depend only on what is written here; change both together.

Ports on `mon` (pyite/host, 192.168.0.12): Prometheus 9090, Alertmanager 9093, Grafana 3000, Loki 3100,
**pyite-pager 9095**, **ntfy 2586**, **Gatus 8080**. On `cust1`/`cust2`: **ops-probe 9115**.
None of these start by themselves: the lab's `configs/<node>.sh` writes the config and starts each one.

Starting a daemon on pyite/host (no systemd there; tini is PID 1), the pattern every lab uses:

```sh
setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' </dev/null >/dev/null 2>&1 &
```

(BusyBox `setsid` has no `-f`, so the trailing `&`.)

(same for `ntfy serve`, `gatus`, `ops-probe`). Each program also has `--check` / `check` to validate its config
without starting, so `configs/*.sh` can fail fast. On pyite/auto (systemd) `pyite-bots` is a disabled unit.

---

## 1. `ops-probe` (pyite/host, `/usr/local/bin/ops-probe`, stdlib Python 3)

The customer's view of the shop: HTTP GETs on a fixed interval, metrics for Prometheus, one JSON line per probe.

```
ops-probe [--config FILE] [--target NAME=URL ...] [--any NAME=MEMBER,MEMBER ...]
          [--interval 1] [--timeout 0.8] [--listen 0.0.0.0:9115] [--log /var/log/ops-probe.jsonl]
          [--expect-status 200] [--label key=value ...] [--check]
```

- `--target web1=http://198.51.100.10/healthz` (repeatable). A probe succeeds when the HTTP status equals
  `--expect-status` (default 200) within `--timeout` seconds. Redirects are not followed. No retries.
- `--any shop=web1,web2`: an aggregate target, up in a round when **any** member succeeded in that round.
  It gets the same metrics and log lines as a real target (`kind: "any"`).
- `--label customer=cust1` adds a constant label to every metric (optional; Prometheus' `instance` already
  tells customers apart).
- `--config FILE` (YAML, read with the image's PyYAML) holds the same settings; CLI flags override:

  ```yaml
  interval: 1
  timeout: 0.8
  listen: 0.0.0.0:9115
  log: /var/log/ops-probe.jsonl
  labels: {customer: cust1}
  targets: {web1: "http://198.51.100.10/healthz", web2: "http://198.51.100.74/healthz"}
  any: {shop: [web1, web2]}
  ```

- Rounds start on the interval grid (every `interval` seconds of the wall clock, so two customers' rounds line
  up); all targets in a round are probed in parallel.

**Metrics** (`GET /metrics`, Prometheus text format; `GET /healthz` returns `ok`):

| Metric | Type | Labels | Meaning |
|---|---|---|---|
| `ops_probe_success` | gauge | `target` (+ `--label`s) | 1 if the last probe succeeded, else 0 |
| `ops_probe_duration_seconds` | gauge | `target` | last probe's time to the response's status line (the timeout value on a timeout) |
| `ops_probe_http_status` | gauge | `target` | last HTTP status, 0 when no response |
| `ops_probe_probes_total` | counter | `target` | probes sent |
| `ops_probe_failures_total` | counter | `target` | probes that failed (the **loss counter**) |
| `ops_probe_info` | gauge (1) | `target`, `url`, `kind` (`http`/`any`) | what each target is |

Loss over a window in PromQL: `increase(ops_probe_failures_total{target="shop"}[30s]) / increase(ops_probe_probes_total{target="shop"}[30s])`
or `1 - avg_over_time(ops_probe_success{target="shop"}[30s])`.

**Log** `/var/log/ops-probe.jsonl`, one line per target per round, appended, flushed each line:

```json
{"ts": "2026-12-24T18:02:03.000Z", "node": "cust1", "target": "web1", "kind": "http",
 "url": "http://198.51.100.10/healthz", "ok": false, "status": 0, "ms": 800.0, "error": "timeout"}
{"ts": "2026-12-24T18:02:03.000Z", "node": "cust1", "target": "shop", "kind": "any",
 "members": ["web1", "web2"], "ok": true, "up": ["web2"]}
```

`ts` is the round's start, UTC, millisecond precision, `Z`. `node` is the hostname. `error` is one of `timeout`,
`refused`, `unreachable`, `reset`, `status` (wrong status), `other: <text>`; null when ok. `ms` is null for `any`.

## 2. `pyite-pager` (pyite/host, `/usr/local/bin/pyite-pager`, stdlib Python 3 + the image's PyYAML)

Between Alertmanager and ntfy: decides who gets the page (rotation), escalates when nobody acknowledges,
takes acknowledgements, notes and "acted / no action" marks, and writes the pager log.

### 2.1 Config `/etc/pyite-pager/pager.yaml`

```yaml
listen: 0.0.0.0:9095
public_url: http://192.168.0.12:9095   # what ntfy's Acknowledge button calls (must be reachable by whoever taps it)
ntfy: http://127.0.0.1:2586             # ntfy server base URL
log: /var/log/pyite-pager.jsonl
timezone: UTC                           # IANA name; rotation clock times are read in it (tzdata is in the image)
people:                                 # every name that can be paged, and its ntfy topic
  you: {topic: page-you}
  jo:  {topic: page-jo}
  lee: {topic: page-lee}
rotation:                               # who is primary on call; ONE of `shifts` or `cycle`
  cycle: {minutes: 5, people: [you, jo], anchor: "00:00"}   # you 00:00-00:05, jo 00:05-00:10, you ... all day
  # shifts:                             # or explicit clock windows, first match wins, end exclusive
  #   - {who: you, from: "08:00", to: "20:00"}
  #   - {who: jo,  from: "20:00", to: "08:00"}               # wraps past midnight
  # fallback: lee                      # when no shift matches (default: the first escalation step)
escalation:                             # after the primary; seconds since the page was made (its created_at), unacknowledged
  - {after: 120, to: jo}
  - {after: 240, to: lee}
severity:                               # Alertmanager label `severity` -> ntfy priority (1-5); default 3
  critical: 5
  warning: 3
  info: 2
notify_resolved: true                   # send "resolved" to everyone paged when Alertmanager says resolved
office_hours: {from: "09:00", to: "17:00", days: [Mon, Tue, Wed, Thu, Fri]}   # optional: stamps after_hours on each page
quiet: []                               # optional [{from: "22:00", to: "07:00", min_severity: critical}]: below it, logged as `suppressed`, not sent
```

- A step whose person was already paged for this page is skipped (so jo on call doesn't get the jo step twice;
  the next step's timer still counts from when the page was made).
- Escalation stops when the page is acknowledged or resolved. After the last step nothing more happens (the page
  stays open).
- Clock times use the config's `timezone`; a lab that wants the "wrong time zone" ticket sets it here or in
  Alertmanager's `time_intervals` (`location:`), whichever the module chooses.

### 2.2 What makes a page

`POST /alertmanager` takes Alertmanager's webhook (`webhook_configs: [{url: http://127.0.0.1:9095/alertmanager}]`,
payload version 4). Optional query `?to=<person>` makes that person primary and skips the rotation (for labs that
rotate with Alertmanager `time_intervals` and one receiver per person); `?source=<name>` is recorded.

- **One page per webhook notification** whose `status` is `firing` (not per alert): all its firing alerts are
  listed in the page. Nothing is deduplicated before sending, so a badly grouped route really pages twice
  (the fatigue and "every page arrives three times" labs need that).
- `dup_of`: the id of the earliest page still open (not resolved, not acked) that shares a fingerprint with this
  one, else null. The Runs "shift" tiles count duplicates from this field.
- A `resolved` notification marks every open page holding those fingerprints resolved once all of its
  fingerprints are resolved (`resolve` event), stops its escalation, and sends "resolved" if `notify_resolved`.
- Page ids are `P0001`, `P0002`, ... in order; the counter and all state are rebuilt from the log on restart.
- Rotating with Alertmanager `active_time_intervals` (one route and receiver per person, `?to=`) works (trial T3).
  Caution, not yet tried: outside its interval a route is muted, so the resolved notification of a page sent in an
  earlier shift may never come and the page stays unresolved in the pager. The pager's own `rotation` has no such gap.
- In amtool, quote annotation values the new matchers parser way: `--annotation='summary="The shop is down"'`.

### 2.3 What reaches ntfy

`POST {ntfy}/` with ntfy's JSON publish body, to the person's topic:

```json
{"topic": "page-you", "title": "[P0003] critical: ShopDownFromCustomer",
 "message": "ShopDownFromCustomer cust1 shop: The shop does not answer from cust1\n(2 alerts) on call: you",
 "priority": 5, "tags": ["rotating_light", "P0003"],
 "actions": [{"action": "http", "label": "Acknowledge", "url": "http://192.168.0.12:9095/api/pages/P0003/ack?by=you",
              "method": "POST", "clear": true}]}
```

Title: `[<id>] <severity>: <alertname>` (first alert's; `+N more` when several names). Message: one line per alert
from `annotations.summary` (else the labels), then the escalation step (`on call: you`, `escalated: jo, step 1`).
The Acknowledge button acknowledges as the person it was sent to.

### 2.4 HTTP API (port 9095, no auth; lab LAN only)

| Request | Body (JSON or form) | Result |
|---|---|---|
| `POST /alertmanager[?to=&source=]` | Alertmanager webhook | `200 {"pages": ["P0003"]}` |
| `GET /api/pages[?open=1]` | | list of page objects (§2.6), oldest first |
| `GET /api/pages/<id>` | | one page object |
| `POST /api/pages/<id>/ack[?by=]` | `{"by": "you", "note": "looking"}` (`by` required, `note` optional) | the page; 409 if already acked (the first ack wins) |
| `POST /api/pages/<id>/note` | `{"by": "you", "text": "..."}` | the page |
| `POST /api/pages/<id>/mark` | `{"by": "you", "outcome": "acted" \| "no-action"}` | the page; a later mark replaces the earlier one |
| `POST /api/test` | `{"severity": "critical", "summary": "test page", "to": null}` | a page from a synthetic alert `alertname=PagerTest` (fingerprint `test-<n>`), escalating like any other |
| `POST /api/handover` | `{"by": "you", "to": "jo", "note": "..."}` (`note` required) | the `handover` event |
| `GET /api/oncall` | | `{"now": "you", "until": "2026-12-24T18:05:00Z", "next": "jo", "timezone": "UTC"}` |
| `GET /metrics` | | `pyite_pager_pages_total`, `pyite_pager_sent_total{to}`, `pyite_pager_acks_total{by}`, `pyite_pager_escalations_total`, `pyite_pager_open_pages` |
| `GET /healthz` | | `ok` |

CLI (talks to the API, `--url` default `http://127.0.0.1:9095`):
`pyite-pager serve -c FILE`, `pyite-pager check -c FILE`, `pyite-pager pages [--open] [--json]`,
`pyite-pager ack ID --by NAME [--note TEXT]`, `pyite-pager note ID --by NAME TEXT`,
`pyite-pager mark ID --by NAME acted|no-action`, `pyite-pager test [--severity S] [--to NAME] [SUMMARY]`,
`pyite-pager handover --by NAME [--to NAME] --note TEXT`, `pyite-pager oncall`. From `ctl`: `--url http://mon:9095` (or the address).

### 2.5 The log `/var/log/pyite-pager.jsonl` (append-only events; checks and Runs read this)

One JSON object per line, every one with `ts` (UTC ISO, ms, `Z`), `event`, `page`:

| `event` | Other fields |
|---|---|
| `page` | `alerts`: [{`alertname`, `fingerprint`, `severity`, `labels`, `summary`, `startsAt`}], `fingerprints`, `severity` (highest), `group_key`, `receiver`, `source`, `primary`, `dup_of`, `after_hours` (true/false from `office_hours` in the config's timezone; null without it) |
| `send` | `to`, `step` (0 = primary, 1.. = escalation step), `topic`, `ok`, `error` (ntfy failure text or null), `kind`: `page` \| `resolved` |
| `suppressed` | `to`, `reason`: `quiet` |
| `escalate` | `step`, `to`, `after` (seconds the step waited), `skipped` (true when `to` was already paged: nothing sent) |
| `ack` | `by`, `note`, `via`: `api` \| `ntfy` \| `cli` |
| `note` | `by`, `text` |
| `mark` | `by`, `outcome`: `acted` \| `no-action` |
| `resolve` | `fingerprints` |
| `handover` | `page`: null, `by`, `to` (or null), `note`, `open_pages` (ids still open at the handover) |

### 2.6 Page object (`GET /api/pages`, `pyite-pager pages --json`): the log folded per page

```json
{"id": "P0003", "alert": "ShopDownFromCustomer", "alerts": [...], "fingerprints": ["a1b2c3d4e5f60718"],
 "severity": "critical", "created_at": "...Z", "primary": "you", "sent": [{"to": "you", "step": 0, "at": "...Z", "ok": true}],
 "to": ["you", "jo"], "escalated": true, "acked_at": "...Z", "acked_by": "jo", "notes": [{"by": "jo", "text": "...", "at": "...Z"}],
 "mark": "acted", "resolved_at": null, "dup_of": null, "open": false}
```

`open` = not acked and not resolved. These are the brief's fields: page id, alert, fingerprint(s), sent_at
(`sent[].at`), to, acked_at, acked_by, escalated, mark.

## 3. ntfy (pyite/host, `/usr/local/bin/ntfy`, upstream release binary, sha256 per arch)

The push server the pages land on; its web app is served by the server itself (no internet). Config the lab
writes to `/etc/ntfy/server.yml` (the image ships this exact file as `/etc/ntfy/server.yml.pyite`, copy it):

```yaml
base-url: "http://192.168.0.12:2586"   # the lab's address for mon
listen-http: ":2586"
cache-file: "/var/lib/ntfy/cache.db"
cache-duration: "12h"
attachment-cache-dir: ""               # no attachments
upstream-base-url: ""                  # no relay to ntfy.sh (the default is empty; set explicitly)
enable-signup: false
enable-login: false
web-root: "/"                          # the web app, from the binary
log-level: info
log-format: json
log-file: "/var/log/ntfy.log"
```

No `firebase-key-file`, no `web-push-*`, no `smtp-*`: those features stay off. Start:
`mkdir -p /var/lib/ntfy && setsid sh -c 'exec ntfy serve -c /etc/ntfy/server.yml' </dev/null >/dev/null 2>&1 &`. Learner views pages in the
web app at `http://mon:2586/page-you` or `ntfy subscribe http://mon:2586/page-you` (the ntfy CLI is the same binary;
`ntfy` is in pyite/host only: from `ctl` use curl: `curl -s http://mon:2586/page-you/json?poll=1`).
With `--network none` the web app loads from the server and its scripts and styles are local; two links in it point to
ntfy.sh's docs (they only fail offline). Gatus reloads its config file by itself (a new announcement showed in about
10 s); announcements are in `GET /api/v1/config`. ntfy's own CLI: `ntfy publish http://mon:2586/smoke hello`.

## 4. Gatus (pyite/host, `/usr/local/bin/gatus`, copied from the official image by multi-arch digest)

Status page with its own health checks, announcements and maintenance. Gatus reads
`GATUS_CONFIG_PATH` (default `config/config.yaml`; set it), reloads the file by itself when it changes.

```yaml
web: {port: 8080}
skip-invalid-config-update: true      # else Gatus EXITS when a learner saves an invalid file (README, "Reloading configuration on the fly")
storage: {type: sqlite, path: /var/lib/gatus/data.db}   # history kept across restarts
ui: {title: "Copperleaf Outfitters status", header: "Copperleaf Outfitters", dashboard-heading: "Shop status"}
announcements:                         # RFC 3339 UTC timestamps; type: outage | warning | information | operational | none; archived: true moves one to "Past Announcements"
  - {timestamp: 2026-12-24T18:05:00Z, type: outage, message: "Investigating: the shop does not load for some customers. Next update 18:20 UTC."}
maintenance: {start: "02:00", duration: 1h, timezone: UTC, every: [Sunday]}   # optional
endpoints:
  - {name: web1, group: shop, url: "http://198.51.100.10/healthz", interval: 10s, conditions: ["[STATUS] == 200"]}
  - {name: web2, group: shop, url: "http://198.51.100.74/healthz", interval: 10s, conditions: ["[STATUS] == 200"]}
external-endpoints:                    # results pushed in (e.g. from a customer), not checked by Gatus itself
  - {name: "from cust1", group: customers, token: "lab-only-token-cust1"}
```

Start: `mkdir -p /var/lib/gatus && GATUS_CONFIG_PATH=/etc/gatus/config.yaml setsid sh -c 'exec gatus >>/var/log/gatus.log 2>&1' </dev/null >/dev/null 2>&1 &`.
Gatus 5.38.0 (pinned). The keys above are checked against its README at tag v5.38.0 (Announcements, External
Endpoints, Maintenance, Storage, UI). Push to an external endpoint: `curl -X POST -H 'Authorization: Bearer <token>'
'http://mon:8080/api/v1/endpoints/customers_from-cust1/external?success=true&error=&duration=12ms'` (key = `<group>_<name>`,
spaces as `-`). Gatus' own ntfy alert provider defaults to https://ntfy.sh: a lab that uses it must set
`alerting.ntfy.url: http://127.0.0.1:2586`. Offline: its page and assets load with `--network none` (no absolute asset URL). If announcements don't fit `inc-drill-comms`,
the fallback (PLAN Q3) is a static page from labeled Gitea issues; I'll say so here.

## 5. `pyite-bots` (pyite/auto, `/usr/local/bin/pyite-bots`, Python 3 with PyYAML and Jinja2 from Debian; HTTP by urllib)

The colleagues (sam, priya, jo, lee) as one deterministic program: polls the lab's Gitea API, matches events
against the lab's rules file, posts as the named bot. Lab-specific behavior is only the rules file.

### 5.1 Running it

- Unit `pyite-bots.service` (disabled; `ConditionPathExists=/etc/pyite-bots/rules.yaml`), runs
  `/opt/pyite/venv/bin/python3 /usr/local/bin/pyite-bots serve -c /etc/pyite-bots/rules.yaml` as root on the
  `git` node, `Restart=on-failure`. The lab's `configs/git.sh` (after Gitea is up and users/tokens exist) writes
  the rules file and runs `systemctl start pyite-bots`. Works on any pyite/auto node that reaches Gitea.
- Logs: `/var/log/pyite-bots.jsonl` (one line per action, below) and `journalctl -u pyite-bots` (errors, startup).
- State: `/var/lib/pyite-bots/state.json` (what has been seen and fired); delete it and restart to replay.
- CLI: `pyite-bots check -c FILE` (validate rules and templates, exit 1 with the reason),
  `pyite-bots once -c FILE` (one poll cycle, for tests), `pyite-bots fire RULE_ID -c FILE [--repo O/R --number N]`
  (run a rule's actions now; for a lab's scheduled scripts, e.g. "sam posts the blaming draft"; the event is the
  given issue/PR), `pyite-bots log [--json]`.

### 5.2 Rules file `/etc/pyite-bots/rules.yaml`

```yaml
gitea: http://127.0.0.1:3000
reader_token_file: /root/.gitea-admin-token   # reads events (an admin token sees every repo); optional, else the first bot's
poll_seconds: 3
existing: skip            # skip (default): events already there when the bot first starts never fire; replay: they do
bots:                     # Gitea users the lab created, with tokens (scopes write:issue, write:repository, read:user)
  sam:   {token_file: /root/.gitea-sam-token}
  priya: {token_file: /root/.gitea-priya-token}
  jo:    {token_file: /root/.gitea-jo-token}
  lee:   {token_file: /root/.gitea-lee-token}
repos: [ops/tracker, netops/network]          # only these are polled
ssh:                                          # for `run:` (commands on lab nodes)
  user: root
  key: /root/.ssh/id_ed25519
  timeout: 15                                 # seconds per command; on timeout rc = 124
  max_lines: 40                               # output kept (last lines), longer is cut with "[... N lines cut]"
rules:
  - id: sam-status
    on: comment                               # see triggers
    repo: ops/tracker
    labels: [incident]                        # the issue must carry all of these (at the time of the event)
    match: '^/ask sam status\s*$'             # Python regex, MULTILINE, on the comment body; groups -> event.m
    as: sam
    run:                                      # optional; run before the actions, in order; cmd is a template (event, run, bot, now)
      bgp: {node: edge1, cmd: "vtysh -c 'show bgp summary'"}
    do:
      - comment: |
          Edge1 right now:
          ```
          {{ run.bgp.out }}
          ```
      - label_add: [inc:ops-lead-sam]
```

**Triggers** (`on:`) and their filters (all optional unless noted):

| `on:` | Fires when | Filters |
|---|---|---|
| `issue_opened` | a new issue (not a PR) | `repo`, `labels`, `title_match`, `body_match`, `user` |
| `issue_closed` / `issue_reopened` | state changes | `repo`, `labels` |
| `comment` | a new comment on an issue or PR, by someone who is not a bot | `repo`, `labels`, `match` (required), `user`, `kind: issue \| pr \| any` (default any) |
| `pr_opened` | a new pull request | `repo`, `base`, `head_match`, `title_match`, `labels` |
| `pr_updated` | an open PR's head commit changed | same as `pr_opened` |
| `label_added` / `label_removed` | a label appears on / leaves an issue or PR | `label` (required), `repo` |
| `timer` | once, `after` seconds after the bot first started (survives restarts via state) | `after` (required); event is `--repo/--number` style `target: {repo, number}` if given |
| `manual` | only via `pyite-bots fire` | |

Rule options: `once: true` (fires once ever, whatever the event), `if:` (a Jinja2 expression on `event`, the rule
fires only when truthy), `as:` (required: which bot posts), `delay: N` (seconds to wait before acting, so a
colleague "takes a moment"; default 0).

**Actions** (`do:` list, run in order; each may have its own `if:` evaluated after `run:`):
`comment: TEMPLATE`, `label_add: [names]`, `label_remove: [names]`, `approve: TEMPLATE` (PR review APPROVED),
`request_changes: TEMPLATE`, `close: true`, `reopen: true`, `assign: [users]`,
`open_issue: {repo, title, body, labels}`, `merge: {style: merge}` (PRs; only if mergeable). A missing label is an
action error (logged), not created.

**Templates**: Jinja2, `StrictUndefined` (a syntax error fails `pyite-bots check`; an undefined name fails that action
at run time, logged). `run.<name>.cmd` is a template too (e.g. `rb-follow --ref {{ event.pr.sha }} {{ event.m.path }}`),
rendered before it runs, with the outputs of earlier `run:` entries. Regex helpers (Python `re`): the test
`event.body is search('(?m)^### Rollback trigger\\s+.*\\d')` and the filter `event.body | re_search('trigger\\s+(.*)', 1)`
(first match or group, else `''`). Inside a Jinja string literal a backslash is an escape: write `\\s`, `\\d` (in a
YAML single-quoted string exactly so). Event data are read at poll time: `issue_closed` sees the labels the issue has
when the bot notices the close; a `comment` event's `event.body`/`title`/`labels` are the issue's or PR's current ones.
Context:
`event` = {`kind` (the trigger), `repo`, `number`, `title`, `body`, `user` (who did it), `labels`, `url`,
`comment` (body, for comment), `m` (regex groups; `m[0]` whole match, `m.name` named groups), `pr` (`head`, `base`,
`sha`) for PRs}, `run.<name>` = {`out`, `rc`, `node`, `cmd`}, `now` (UTC ISO), `bot` (the posting bot's name).

Also in `event`: `is_pr`, `label` (for label triggers), `comment_id`. A new issue or PR also yields one
`label_added` event per label it was opened with (issue forms set labels at creation). Label and state events fire
whoever made the change (polling can't tell who); comments and opened issues/PRs by a bot user never fire.

**Determinism**: each cycle collects events from every repo, sorts by (time, repo, number, comment id), and for
each event tries rules in file order; a rule fires at most once per event; a bot's own posts (any bot user) never
trigger rules. Polls see changes within `poll_seconds`; nothing is random.

### 5.3 Log `/var/log/pyite-bots.jsonl`

```json
{"ts": "...Z", "rule": "sam-status", "bot": "sam", "trigger": "comment", "repo": "ops/tracker", "number": 7,
 "comment_id": 31, "action": "comment", "ok": true, "error": null, "result_id": 32}
```

Plus one `{"action": "run", "node": "edge1", "rc": 0, "ms": 412}` line per command. Checks can read it to prove
a bot answered (but should prefer the Gitea record itself).
