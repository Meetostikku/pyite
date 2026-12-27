# Logs in a search engine: syslog into OpenSearch

## Before you start

- The `syslog-pipeline` series: a relay that names each sender, Request for Comments (RFC) 3164 against RFC 5424, and Loki's labels and LogQL. This lab sends the same kind of lines to a different kind of store.
- `syslog-primer`: why a log store needs a plan for its fields and for how long it keeps them.
- This lab needs the optional `opensearch` image set (3.4 gigabytes (GB)), which an install leaves out unless asked. If the lab is greyed in the list, its note gives the command that adds the set.

## Scenario

The site keeps its network logs in Loki, and it works well for "show me r1's Border Gateway Protocol (BGP) lines from the last hour". But the security team keeps asking a different kind of question: "every line, from any router and any program, that mentions 10.0.12.1", or "which lines contain both `Down` and `hold time`". In Loki each of those reads every line in the time range, because Loki indexes only the labels.

A search engine works the other way round. OpenSearch splits the text of every line into words when the line arrives and keeps a list of which lines hold each word, so a question about a word is answered from that list. That costs disk and memory up front. You'll build the path from two routers to OpenSearch, and see where each kind of store is the right one.

| Node | Role in this lab |
|---|---|
| r1, r2 | FRR routers with an eBGP session; their BusyBox syslogd sends every line to `shipper` over the User Datagram Protocol (UDP), port 514 |
| shipper | rsyslog: receives the routers' lines, names each sender, keeps a copy per sender, and (Task 2) writes each line to OpenSearch as a JavaScript Object Notation (JSON) document |
| search | OpenSearch 3.10.0, one node, on port 9200 over the Hypertext Transfer Protocol (HTTP) inside Transport Layer Security (TLS), HTTP Secure (HTTPS), with the image's demo certificate |
| dashboards | OpenSearch Dashboards 3.10.0, the web interface (port 5601), signed in to `search` |

Start the lab and give it about a minute: OpenSearch takes around 50 seconds to start in the lab's virtual machine (measured in this lab's trial), and Dashboards starts after it. On `shipper`, `os GET /_cluster/health` says when it's ready: `"status":"green"`.

## Concepts for this lab

**Documents, indexes and fields.** OpenSearch stores **documents**: JSON objects, each with named **fields**. Documents live in an **index**, which has a **mapping**: the type of each field. A log line becomes one document, here with five fields:

| Field | Type | What OpenSearch does with it | Questions it answers |
|---|---|---|---|
| `@timestamp` | `date` | keeps it as a point in time | time ranges, sorting, the histogram in Dashboards |
| `host`, `program`, `severity` | `keyword` | keeps the whole value as one term, not split into words | exact filters (`host` is `r1`), counts per value |
| `message` | `text` | **analyzes** it: splits the text into words (terms), in lower case | full-text search: lines that contain `down`, or the phrase `hold time` |

The split matters. A `keyword` field matches only its exact value: `r1` matches `r1`, never `R1` or `r1-eth2`. A `text` field matches words: a search for `Down` finds `Down` anywhere in the message, in any case. OpenSearch's documentation says to use `keyword` for exact values and `text` for full-text search, and not to search a `text` field with an exact-value query.

**The inverted index.** For every analyzed field, OpenSearch keeps, for each term, the list of documents that contain it. A question about a word reads that list, not the documents. Loki does the opposite: it indexes only each stream's labels, and keeps the lines themselves compressed in chunks, which a query reads and filters.

| | Loki | OpenSearch |
|---|---|---|
| What is indexed | the labels of each stream (a few, with few values) | every term of every analyzed field, and every keyword value |
| A question about a word in the text | reads every line of the chosen streams in the time range | reads the term's list of documents |
| A question about a label or keyword | reads the index, then the chunks of the matching streams | reads the keyword's list |
| Cost | small index, cheap storage; queries over long ranges read a lot | bigger on disk and in memory; fields must be planned |
| Fields | none fixed: parsed from the line when you ask | fixed when the index is made, from its mapping |

**Index templates.** A mapping is fixed when an index is created. A field that arrives without a mapping gets one guessed from its first value (dynamic mapping): a string becomes a `text` field with a `keyword` copy beside it, which is rarely what you want for a host name, and can't be changed in that index afterwards. An **index template** names the index patterns it's for (`netlogs-*`) and the settings and mappings each new matching index gets. OpenSearch applies a template only when an index is created; changing it has no effect on indexes that already exist.

**Daily indexes and retention.** Log pipelines usually write one index per day (`netlogs-2026.12.24`), so old days can be removed whole. OpenSearch's **Index State Management** (ISM) does that: a **policy** is a set of states, each with actions, and transitions between them on a condition such as an index's age. A policy's `ism_template` attaches it to new indexes whose names match; for an index that already exists, you attach it with the add policy call of ISM's application programming interface (API).

## Part 1 — Fields before the first document

`shipper` has a small command, `os`, that sends one request to OpenSearch's Representational State Transfer (REST) API as the lab's admin user: `os METHOD PATH [JSON]`. It's `curl -sk -u admin:$OS_PW https://192.168.50.10:9200PATH`, with the JSON as the body. `-k` skips the certificate check: the image's demo certificate is self-signed, which is fine in a lab and never in production.

```show
title: The fields a line becomes
text: "One BGP line from r1, as a document in an index made from the template: three exact values, a time, and the text split into terms."
simplifies: "The terms are what OpenSearch's standard analyzer makes of the message: lower case, split at spaces and punctuation."
scene: {type: table, from: "syslog-opensearch, Task 1: OpenSearch 3.10 mapping from the netlogs template"}
tables:
  "one document":
    columns: [field, type, kept as]
    rows:
      - ["@timestamp", "date", "2026-12-24T03:51:12Z"]
      - ["host", "keyword", "r1"]
      - ["program", "keyword", "bgpd"]
      - ["severity", "keyword", "info"]
      - ["message", "text", "adjchange · 10.0.12.1 · down …"]
simulate:
  - caption: "host, program and severity are keywords: each is one term, its whole value, for exact filters and counts."
    mark: {"one document": {"host": {"kept as": ok}, "program": {"kept as": ok}, "severity": {"kept as": ok}}}
  - caption: "message is text: split into terms in lower case, so a search for Down or for 10.0.12.1 finds it."
    mark: {"one document": {"message": {"kept as": info}}}
  - caption: "Without the template, host would be guessed as text with a keyword copy beside it, and the index would keep that guess for its life."
    mark: {"one document": {"host": {type: warn}}}
```

**Task 1.** On `shipper`, create an index template named `netlogs` for the pattern `netlogs-*`: no replicas (there's only one node, and a replica can't sit on the same node as its primary, so the index would stay yellow), and the five fields above:

```bash on:shipper
os PUT /_index_template/netlogs '{
  "index_patterns": ["netlogs-*"],
  "template": {
    "settings": {"number_of_replicas": 0},
    "mappings": {"properties": {
      "@timestamp": {"type": "date"},
      "host":       {"type": "keyword"},
      "program":    {"type": "keyword"},
      "severity":   {"type": "keyword"},
      "message":    {"type": "text"}
    }}
  }
}'
```

```text
{"acknowledged":true}
```

Read it back:

```bash on:shipper
os GET /_index_template/netlogs
```

**What happened.** OpenSearch stored the template. No index exists yet: the first document written to a name such as `netlogs-2026.12.24` creates that index, and at that moment OpenSearch finds the templates whose patterns match the name and gives the new index their settings and mappings.

```quiz
question: "You change the netlogs template's message field to keyword on the afternoon of the 24th. What happens to netlogs-2026.12.24?"
choices:
  - text: "Nothing: the template applies when an index is created, so the change shows in tomorrow's index"
    correct: true
    why: "A template is read once, when a matching index is created. Today's index keeps its mapping; a daily index is one reason this is easy to live with."
  - text: "Its message field becomes a keyword at once"
    why: "OpenSearch doesn't go back and change existing indexes when a template changes."
  - text: "OpenSearch rejects the change while an index matches"
    why: "The change is accepted; it simply applies to indexes created after it."
```

## Part 2 — Each line a JSON document

rsyslog's `omelasticsearch` output writes to Elasticsearch's and OpenSearch's bulk API: it turns each message into a JSON document with a template, and sends them in batches.

```show
title: A line's path to the index
text: "During Task 2: r1 logs a BGP change; syslogd sends it to shipper over UDP; rsyslog makes a document of it and sends it to search over HTTPS."
simplifies: "One line on its own; rsyslog really sends a batch of many documents in each bulk request."
scene:
  type: lanes
  lanes: [{r1: "r1 · syslogd"}, {shipper: "shipper"}, {search: "search"}]
  slots: [{line: "a line"}, {doc: "a document"}, {bulk: "a bulk request"}, {indexed: "indexed"}]
simulate:
  - caption: "bgpd logs the change; BusyBox syslogd sends it to shipper as one RFC 3164 datagram on UDP 514."
    pins: {now: line}
    mark: {r1.line: {text: "%ADJCHANGE … Down", tone: info}}
  - caption: "rsyslog names the sender from its address (r1) and fills the doc template: five JSON fields."
    pins: {now: doc}
    mark: {shipper.doc: {text: "host r1, program bgpd …", tone: info}}
  - caption: "In bulk mode it sends a batch to /_bulk over HTTPS, each document with the index named from the line's date."
    pins: {now: bulk}
    mark: {shipper.bulk: {text: "POST /_bulk", tone: info}}
  - caption: "The first document creates netlogs-2026.12.24 from the template; its message is split into terms."
    pins: {now: indexed}
    mark: {search.indexed: {text: "created from netlogs", tone: ok}}
```

**Task 2.** On `shipper`, replace `/etc/rsyslog.d/store.conf`, which holds the ruleset `to-store` that `from-routers` calls for every line (empty until now), with the output to OpenSearch, and restart rsyslog. Modules and templates are declared at the top level of rsyslog's configuration, outside any ruleset, which is why the file is included there and the action sits in a ruleset of its own:

```bash on:shipper
cat > /etc/rsyslog.d/store.conf <<'CONF'
module(load="omelasticsearch")
# one JSON document per line: the five fields of the netlogs template
template(name="netlogs-doc" type="list" option.jsonf="on") {
  property(outname="@timestamp" name="timereported" dateFormat="rfc3339" format="jsonf")
  property(outname="host" name="$.host" format="jsonf")
  property(outname="program" name="programname" format="jsonf")
  property(outname="severity" name="syslogseverity-text" format="jsonf")
  property(outname="message" name="$.msg" format="jsonf")
}
# the index: one per day, from the time the router reported
template(name="netlogs-index" type="string"
         string="netlogs-%timereported:::date-year%.%timereported:::date-month%.%timereported:::date-day%")
ruleset(name="to-store") {
  action(type="omelasticsearch" server="192.168.50.10" serverport="9200" usehttps="on"
         allowunsignedcerts="on" skipverifyhost="on" uid="admin" pwd=`echo $OS_PW`
         esVersion.major="8" template="netlogs-doc" searchIndex="netlogs-index" dynSearchIndex="on"
         bulkmode="on" errorfile="/var/log/opensearch-errors.json")
}
CONF
rsyslog-restart
```

Each part of the action:

| Parameter | What it says |
|---|---|
| `server`, `serverport`, `usehttps` | where OpenSearch is, and that it speaks HTTPS |
| `allowunsignedcerts`, `skipverifyhost` | don't check the demo certificate, nor the name in it: for a lab only |
| `uid`, `pwd` | the user and password, as HTTP basic authentication; the backquotes read the password from the environment when rsyslog starts |
| `esVersion.major="8"` | which bulk format to send. Without it, rsyslog 8.2404 adds a `_type` to each request, which OpenSearch 3 refuses with an error 400 ("unknown parameter [_type]"), as this lab's trial found. Since rsyslog 8.2510 the module asks the server at start instead, and the setting is deprecated |
| `template`, `searchIndex`, `dynSearchIndex` | the document template, and the name of a template that makes the index name for each message |
| `bulkmode`, `errorfile` | send batches through the bulk API, and write any document OpenSearch refuses to a file |

In the document template, `$.host` is the sender's name that `from-routers` looked up from its address, and `$.msg` the text with the leading space that RFC 3164 leaves after `tag:` taken off (`ltrim`); both are set in `from-routers` before it calls `to-store`, and a called ruleset gets the same message, variables included.

Then make r1 log something: on `r1`, `clear bgp 10.0.12.1`.

```show
title: shipper's bulk requests to search
text: "During Task 2: every few lines, a bulk request to OpenSearch on port 9200. It's HTTPS, so only its size and timing show; the documents are inside the encryption."
live:
  link: shipper:eth3
  filter: tcp port 9200
  label: bulk requests (HTTPS)
  color: "#1c7ed6"
```

A few seconds later, on `shipper`:

```bash on:shipper
os GET '/_cat/indices/netlogs-*?v'
os GET '/netlogs-*/_search?q=host:r1&size=2&pretty'
os GET '/netlogs-*/_mapping/field/host'
```

The first shows the day's index, `green`, with its document count; the second, two of r1's documents as you wrote them; the third, that `host` is a `keyword`, from the template. If nothing arrives, look at `/var/log/opensearch-errors.json` on `shipper`: each refused document is there, with OpenSearch's reason.

**What happened.** rsyslog kept writing each line to `/var/log/senders/` as before, and now also to OpenSearch. The first document of the day named an index that didn't exist, so OpenSearch created it, and the template gave it its mapping.

```quiz
question: "Why is the index name made from timereported, the time on the line, and not from the time rsyslog received it?"
choices:
  - text: "So a line lands in the index of the day it happened, even if it arrives late (a queue that held it through an outage)"
    correct: true
    why: "Retention removes whole days. A line from 23:59 that waited in a queue until 00:05 belongs with its own day's lines."
  - text: "Because OpenSearch refuses documents whose index name is in the past"
    why: "OpenSearch accepts any valid index name; the choice is about which day a line belongs to."
  - text: "Because rsyslog has no time of reception"
    why: "It has one (timegenerated); this lab chooses the reported time on purpose."
```

## Part 3 — Keeping a week

```show
title: A daily index through the netlogs-7d policy
text: "The policy's states: every index starts hot, and moves to delete when it's 7 days old."
simplifies: "Seven days in four steps; ISM checks its indexes on a schedule, so the move comes a little after the seventh day."
scene:
  type: lanes
  lanes: [{policy: "netlogs-7d"}]
  slots: [{created: "created"}, {hot: "hot"}, {old: "7 days old"}, {deleted: "deleted"}]
simulate:
  - caption: "An index created after the policy, with a name that matches its ism_template, gets the policy at once."
    pins: {now: created}
    mark: {policy.created: {text: "netlogs-2026.12.25", tone: info}}
  - caption: "It starts in the default state, hot, which has no actions: it takes writes and searches."
    pins: {now: hot}
    mark: {policy.hot: {text: "writes, searches", tone: ok}}
  - caption: "ISM checks each index on a schedule; once the index is 7 days old, the transition fires."
    pins: {now: old}
    mark: {policy.old: {text: "min_index_age 7d", tone: warn}}
  - caption: "The delete state's one action removes the whole index: a whole day of lines at once."
    pins: {now: deleted}
    mark: {policy.deleted: {text: "delete", tone: bad}}
```

**Task 3.** On `shipper`, create a policy `netlogs-7d` that deletes `netlogs-*` indexes 7 days after they're created, with an `ism_template` for new ones:

```bash on:shipper
os PUT /_plugins/_ism/policies/netlogs-7d '{
  "policy": {
    "description": "network logs: delete each daily index after 7 days",
    "default_state": "hot",
    "states": [
      {"name": "hot", "actions": [],
       "transitions": [{"state_name": "delete", "conditions": {"min_index_age": "7d"}}]},
      {"name": "delete", "actions": [{"delete": {}}], "transitions": []}
    ],
    "ism_template": {"index_patterns": ["netlogs-*"], "priority": 100}
  }
}'
```

Now ask ISM which policy today's index has:

```bash on:shipper
os GET '/_plugins/_ism/explain/netlogs-*'
```

Today's index has none: it was created in Part 2, before the policy, and an `ism_template` attaches only to indexes created after it. Attach the policy to the existing index yourself, and ask again:

```bash on:shipper
os POST '/_plugins/_ism/add/netlogs-*' '{"policy_id": "netlogs-7d"}'
os GET '/_plugins/_ism/explain/netlogs-*'
```

```text
{"updated_indices":1,"failures":false,"failed_indices":[]}
```

**What happened.** Tomorrow's index will get the policy when it's created; today's got it from the add call. ISM checks each managed index on a schedule, so the move from `hot` to `delete` happens some time after the index turns 7 days old, not to the second.

```quiz
question: "A team wants 90 days of firewall logs but only 7 of router logs, in the same OpenSearch. With daily indexes, what's the simplest way?"
choices:
  - text: "Separate index names per source (fwlogs-*, netlogs-*), each with its own template and its own ISM policy"
    correct: true
    why: "Retention works on whole indexes. Keeping each kind of log in its own indexes lets each have its own policy."
  - text: "One policy that deletes single documents by their host field"
    why: "ISM's actions work on whole indexes; deleting documents one by one is slow and leaves the space until the index is merged."
  - text: "Make firewall documents bigger so they last longer"
    why: "A document's size has nothing to do with how long its index is kept."
```

## Part 4 — Searching every word, and Dashboards

First make the routers log a few more changes: on `r2`, `clear bgp 10.0.12.0`, two or three times, a few seconds apart. Then, on `shipper`, ask three kinds of question, in OpenSearch's query language, which is JSON:

```bash on:shipper
# lines whose message contains the word down, from any router or program
os GET /netlogs-*/_count '{"query": {"match": {"message": "down"}}}'
# lines that contain the address as a phrase (its parts in order), from bgpd only
os GET /netlogs-*/_count '{"query": {"bool": {
  "must":   [{"match_phrase": {"message": "10.0.12.1"}}],
  "filter": [{"term": {"program": "bgpd"}}]}}}'
# the same exact-value question against a text field: no match
os GET /netlogs-*/_count '{"query": {"term": {"message": "neighbor 10.0.12.1"}}}'
```

```show
title: Three queries, three kinds of match
text: "What each query of Task 4 compares, and with what."
simplifies: "Counts only; a real search also scores and sorts what it finds."
scene: {type: table, from: "syslog-opensearch, Task 4: OpenSearch 3.10 queries"}
tables:
  "queries":
    columns: [query, field, compares]
    rows:
      - ["match down", "message (text)", "its words: down, any case"]
      - ["match_phrase 10.0.12.1", "message (text)", "the terms in order: 10.0.12.1"]
      - ["term bgpd (filter)", "program (keyword)", "the exact value, no score"]
      - ["term 'neighbor 10.0.12.1'", "message (text)", "one exact term: there's none"]
simulate:
  - caption: "match analyzes the search text the same way the field was analyzed, so Down, DOWN and down all find the same lines."
    mark: {"queries": {"match down": {compares: ok}}}
  - caption: "match_phrase needs the terms in that order, next to each other; filter adds an exact keyword test that only includes or excludes."
    mark: {"queries": {"match_phrase 10.0.12.1": {compares: ok}, "term bgpd (filter)": {compares: info}}}
  - caption: "term doesn't analyze: it looks for one stored term 'neighbor 10.0.12.1', and a text field only holds single words. Zero."
    mark: {"queries": {"term 'neighbor 10.0.12.1'": {compares: bad}}}
```

In a `bool` query, `must` clauses are required and count toward each document's score (how well it matches); `filter` clauses are required too, but give no score: they only include or exclude. Exact tests on keywords belong in `filter`.

**Task 4.** Make the lines searchable in OpenSearch Dashboards: an **index pattern** names the indexes Dashboards reads (`netlogs-*`) and the field that holds each document's time. Open **OpenSearch Dashboards** from the lab's web links (user `admin`, the password is in `shipper`'s `$OS_PW`), then **Dashboards Management**, **Index patterns**, **Create index pattern**: `netlogs-*`, time field `@timestamp`. Or make it through Dashboards' saved objects API, on `dashboards`:

```bash on:dashboards
curl -s -u "admin:$OS_PW" -X POST http://127.0.0.1:5601/api/saved_objects/index-pattern/netlogs \
  -H 'osd-xsrf: true' -H 'Content-Type: application/json' \
  -d '{"attributes": {"title": "netlogs-*", "timeFieldName": "@timestamp"}}'
```

Write requests to that API need the `osd-xsrf: true` header, so a web page on another site can't make your browser send one. Then open **Discover**, pick `netlogs-*`, and search `message:down and host:r2`: the histogram shows when each change happened, and every line is there to read.

**What happened.** Dashboards stored the index pattern as a saved object in its own index in OpenSearch. Discover turns what you type into the same JSON query you sent with `os`, with the time range as a filter on `@timestamp`.

```quiz
question: "Which of these is a better job for Loki than for OpenSearch, with the same lines?"
choices:
  - text: "Keeping a year of every router's logs cheaply, for the occasional question about one router and one day"
    correct: true
    why: "Loki's small index and compressed chunks make long storage cheap; a question narrowed by labels and time reads only a little. OpenSearch's index for every word costs disk and memory for a whole year."
  - text: "Finding every line that mentions an address, across all routers and programs, over a month"
    why: "That's OpenSearch's strength: the term's list of documents answers it without reading the lines."
  - text: "Counting lines per host and program"
    why: "Both do this well: Loki from its labels, OpenSearch from its keyword fields."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check syslog-opensearch
```

## Security lens

- **What an attacker could do:** the store holds the evidence. Anyone who can write to OpenSearch can add lines that never happened, and anyone with the admin password can delete a whole index, a day of evidence, in one request. A store reachable from the whole network, with a shared admin password and no TLS checks, as in this lab, is a lab shortcut, not a design.
- **How you'd notice:** compare what the store holds with what the shipper kept (`/var/log/senders/`): a gap in a daily index's document count, or an index gone before its policy's age, is worth a question.
- **How you'd stop it:** give the shipper its own user, allowed only to write to `netlogs-*`, give people read-only users, keep the admin password out of shared files, use certificates that the shipper checks (no `allowunsignedcerts`), and keep a copy of security-relevant logs where the same account can't delete them.
- **Retention is a decision:** the policy deletes on schedule, including the week an incident needs. Decide how long each kind of log must be kept for investigations before you decide by disk space.

## Further consideration

1. The shipper keeps a copy of every line in `/var/log/senders/` too. If OpenSearch is down for an hour, what happens to the lines rsyslog can't send, and what would you add to the action so that none are lost? (The `syslog-pipeline` series' transport step is one answer.)
2. `message` is a single text field. FRR's lines have a shape (`neighbor <address> in vrf <vrf> <state>`): which fields would you pull out at the shipper, as keywords, and what questions would that make cheap?
3. One node with a 512-megabyte (MB) heap is enough for a lab. What does a site that keeps 90 days of logs from a thousand devices need to plan for that this lab skips: replicas, shards per index, and the disk each day takes?

## Reference

- OpenSearch documentation, [Index templates](https://github.com/opensearch-project/documentation-website/blob/main/_im-plugin/index-templates.md): index patterns, settings and mappings, applied when an index is created (Concepts, Part 1).
- OpenSearch documentation, [Keyword field type](https://github.com/opensearch-project/documentation-website/blob/main/_mappings/supported-field-types/keyword.md), [Text field type](https://github.com/opensearch-project/documentation-website/blob/main/_mappings/supported-field-types/text.md) and [Term-level and full-text queries compared](https://github.com/opensearch-project/documentation-website/blob/main/_query-dsl/term-vs-full-text.md): analyzed and exact values, and the inverted index (Concepts, Part 4).
- OpenSearch documentation, [ISM policies](https://github.com/opensearch-project/documentation-website/blob/main/_im-plugin/ism/policies.md) and [ISM API](https://github.com/opensearch-project/documentation-website/blob/main/_im-plugin/ism/api.md): states, transitions, `ism_template`, and the add and explain APIs (Part 3).
- OpenSearch documentation, [Match](https://github.com/opensearch-project/documentation-website/blob/main/_query-dsl/full-text/match.md), [Match phrase](https://github.com/opensearch-project/documentation-website/blob/main/_query-dsl/full-text/match-phrase.md) and [Boolean query](https://github.com/opensearch-project/documentation-website/blob/main/_query-dsl/compound/bool.md): `match`, `match_phrase`, `must` and `filter` (Part 4).
- OpenSearch documentation, [Docker](https://github.com/opensearch-project/documentation-website/blob/main/_install-and-configure/install-opensearch/docker.md): `discovery.type=single-node` and `OPENSEARCH_INITIAL_ADMIN_PASSWORD` (Scenario).
- OpenSearch documentation, [Index patterns](https://github.com/opensearch-project/documentation-website/blob/main/_dashboards/management/index-patterns.md) and [Saved objects API](https://github.com/opensearch-project/documentation-website/blob/main/_dashboards/management/saved-objects-api.md): the time field, and the `osd-xsrf` header (Part 4).
- rsyslog documentation, [omelasticsearch](https://docs.rsyslog.com/doc/configuration/modules/omelasticsearch.html): its parameters, and `esVersion.major`, deprecated since the module detects the version at start (Part 2).
- [Grafana Loki documentation](https://grafana.com/docs/loki/latest/): Loki indexes only labels, and keeps lines compressed in chunks (Concepts).
