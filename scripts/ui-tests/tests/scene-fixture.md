# Scene cards: test fixture

The UI tests (scene.spec.mjs, scene-overlap.spec.mjs) serve this as a reading lesson's workbook: one
card per scene type (WORKBOOK_ICD §6.1 "Scenes"), table arrows, spanning lanes items, and two pairs.
Its values are made up for the tests; a lab's scene cards show a real run.

## Lanes

```show
title: One run of site.yml, task by task
text: Each task runs on every host before the next task starts.
simplifies: Four of the play's tasks; the SSH sessions and the module copy are left out.
scene:
  type: lanes
  lanes: [srv1, srv2]
  slots: [{facts: Gathering Facts}, {key: copy key}, {sources: apt sources}, {hello: install hello}, {recap: PLAY RECAP}]
simulate:
  - caption: Gathering Facts runs on both hosts. Nothing changes.
    pins: {now: facts}
    mark: {srv1.facts: {text: ok, tone: ok}, srv2.facts: {text: ok, tone: ok}}
  - caption: The key is copied to both hosts.
    pins: {now: key}
    mark: {srv1.key: {text: changed, tone: warn}, srv2.key: {text: changed, tone: warn}}
  - caption: The sources file is written on both hosts.
    pins: {now: sources}
    mark: {srv1.sources: {text: changed, tone: warn}, srv2.sources: {text: changed, tone: warn}}
  - caption: srv2's apt run fails, so srv2 leaves the play; srv1 goes on alone.
    pins: {now: hello}
    mark: {srv1.hello: {text: changed, tone: warn}, srv2.hello: {text: failed, tone: bad}}
  - caption: The recap counts each host's tasks.
    pins: {now: recap}
    mark: {srv1.recap: {text: ok=4 changed=3, tone: ok}, srv2.recap: {text: ok=3 changed=2 failed=1, tone: bad}}
```

```show
title: A pipeline with a long job
simplifies: Three jobs; the runner's setup is left out.
scene:
  type: lanes
  lanes: [{build: build}, {test: test}, {deploy: deploy}]
  slots: [one, two, three, four]
  items:
    - {id: lint, lane: build, at: one, text: yamllint}
    - {id: unit, lane: test, at: two, span: 2, text: pytest + batfish}
    - {id: push, lane: deploy, at: four, text: apply, hidden: true}
simulate:
  - caption: lint passes.
    mark: {lint: ok}
  - caption: The tests take two slots and pass, using what lint checked.
    mark: {unit: ok}
    send: [{from: lint, to: unit, label: artifact}]
  - caption: deploy runs.
    add: [push]
    mark: {push: {text: applied, tone: ok}}
```

## Tree

```show
title: "Pull request #1 is merged"
simplifies: Short commit IDs and one-word messages.
scene:
  type: tree
  layout: graph
  rows: [main, add-r3-peer]
  pins: {HEAD: muted, main: info, add-r3-peer: ok}
  nodes:
    - {id: 3f2a1c0, row: main, label: initial}
    - {id: 8b41d7e, row: main, parents: [3f2a1c0], label: r2 peer}
    - {id: c9d0e12, row: add-r3-peer, parents: [8b41d7e], label: r3 peer, hidden: true}
    - {id: a77e5b3, row: add-r3-peer, parents: [c9d0e12], label: fix AS, hidden: true}
    - {id: 51ce9aa, row: main, parents: [8b41d7e, a77e5b3], label: "Merge #1", hidden: true}
start: {pins: {main: 8b41d7e, HEAD: 8b41d7e}}
simulate:
  - caption: Ben commits the r3 peer on a branch.
    add: [c9d0e12]
    pins: {add-r3-peer: c9d0e12, HEAD: c9d0e12}
  - caption: He fixes the AS number in a second commit.
    add: [a77e5b3]
    pins: {add-r3-peer: a77e5b3, HEAD: a77e5b3}
  - caption: He switches back to main, which hasn't moved.
    pins: {HEAD: 8b41d7e}
  - caption: The merge commit has two parents; main moves to it.
    add: [51ce9aa]
    pins: {main: 51ce9aa, HEAD: 51ce9aa}
```

```show
title: A role's files
simplifies: Only the folders this lab uses.
scene:
  type: tree
  nodes:
    - {id: roles, label: roles/}
    - {id: web, parent: roles, label: web/}
    - {id: tasks, parent: web, label: tasks/}
    - {id: tm, parent: tasks, label: main.yml}
    - {id: templates, parent: web, label: templates/, hidden: true}
    - {id: conf, parent: templates, label: nginx.conf.j2, hidden: true}
    - {id: handlers, parent: web, label: handlers/}
    - {id: hm, parent: handlers, label: main.yml}
    - {id: site, label: site.yml}
simulate:
  - caption: site.yml lists the role.
    mark: {site: {text: "roles: [web]", tone: info}}
  - caption: A template goes in templates/.
    add: [templates, conf]
    mark: {conf: {text: new, tone: ok}, tm: {text: "template: nginx.conf.j2", tone: info}}
  - caption: The handler restarts nginx when the template changed.
    mark: {hm: {text: "notify: restart nginx", tone: warn}}
```

## Table

```show
title: Interfaces and the devices they belong to
simplifies: Three fields per object.
scene:
  type: table
  refs: {"dcim.interfaces": {device: dcim.devices}}
tables:
  dcim.devices:
    columns: [name, role, status]
    rows: [[r1, router, active], [r2, router, planned]]
  dcim.interfaces:
    columns: [name, device, mtu]
    rows: [[r1-eth1, r1, "1500"]]
simulate:
  - caption: r1 has one interface; its device column points at r1.
  - caption: Two interfaces are added on r2.
    tables: {dcim.interfaces: {set: [[r2-eth1, r2, "1500"], [r2-eth2, r2, "9000"]]}}
  - caption: r2 goes live; its MTU 9000 interface differs from the standard.
    tables: {dcim.devices: {set: [[r2, router, active]]}}
    mark: {dcim.devices: {r2: {status: ok}}, dcim.interfaces: {r2-eth2: {mtu: bad}}}
  - caption: r1-eth1 is deleted.
    tables: {dcim.interfaces: {del: [r1-eth1]}}
```

## Ladder

```show
title: Two REST calls to NetBox
simplifies: TLS and TCP are left out.
scene:
  type: ladder
  parties: [{script: inventory.py}, {netbox: NetBox API}, {db: PostgreSQL}]
simulate:
  - caption: The script asks for the device named r1.
    send:
      - from: script
        to: netbox
        label: GET /api/dcim/devices/?name=r1
        pdu: {proto: HTTP GET, path: "/api/dcim/devices/?name=r1", Accept: application/json}
  - caption: NetBox answers 200 OK with one result.
    send: [{from: netbox, to: db, label: SELECT}, {from: db, to: netbox, label: 1 row, at: 0.8}, {from: netbox, to: script, label: "200 OK, id 7", at: 1.6}]
  - caption: The script sends only the field it changes.
    mark: {script: "status → active"}
    send: [{from: script, to: netbox, label: PATCH /api/dcim/devices/7/}]
  - caption: A second PATCH is lost on the way.
    send: [{from: script, to: netbox, label: PATCH (retry), drop: timeout}]
```

```show
title: A CANCEL crosses the 200 OK
simplifies: Provisional responses and the ACK's own timing are left out.
scene:
  type: ladder
  parties: [{alice: caller}, {proxy: proxy}, {bob: callee}]
  from: "test fixture (not a lab: no real run)"
simulate:
  - caption: Alice calls Bob through the proxy.
    send: [{from: alice, to: proxy, label: INVITE, time: "0 ms"}, {from: proxy, to: bob, label: INVITE, time: "+2 ms"}]
  - caption: Alice hangs up just as Bob answers, so the two messages cross on the way.
    send:
      - {from: proxy, to: bob, label: CANCEL, time: "+900 ms", late: 2}
      - {from: bob, to: proxy, label: 200 OK, time: "+901 ms", late: 1}
  - caption: Bob answers the CANCEL, but the call is already up.
    send: [{from: bob, to: proxy, label: 200 OK (CANCEL), time: "+903 ms"}]
```

```show
title: Long chips on the outer parties
simplifies: "A layout case (#1589): a chip wider than its party's box on the first and last lifeline."
scene:
  type: ladder
  parties: [a, b]
  from: "test fixture (not a lab: no real run)"
simulate:
  - caption: Each end gets a chip much wider than its box.
    mark: {a: {text: "certificate has expired", tone: bad}, b: {text: "listening on 6514/TLS ok", tone: ok}}
    send: [{from: a, to: b, label: hello}]
  - caption: The chips go away.
    mark: {a: null, b: null}
```

```show
title: A table whose title is wider than the table
simplifies: "A layout case (#1589): two narrow columns under a long title."
scene:
  type: table
  from: "test fixture (not a lab: no real run)"
tables:
  syslog pipeline metrics, per stage and minute:
    columns: [k, v]
    rows: [[in, "9"], [out, "8"]]
simulate:
  - caption: Nine in, eight out.
  - caption: One more goes out.
    tables: {"syslog pipeline metrics, per stage and minute": {set: [[out, "9"]]}}
```

## Terminal

```show
title: A branch and a commit
simplifies: Output trimmed to the lines that matter.
scene: {type: terminal, host: "ben@laptop: router-config", from: "test fixture (not a lab: no real run)"}
simulate:
  - caption: Ben makes a branch and switches to it.
    run: {cmd: git switch -c add-r3-peer, out: "Switched to a new branch 'add-r3-peer'", hl: {add-r3-peer: info}}
  - caption: He commits; Git answers with the new commit's ID.
    run:
      cmd: git commit -am "Peer r1 with r3"
      out: |
        [add-r3-peer c9d0e12] Peer r1 with r3
         1 file changed, 3 insertions(+)
      hl: {c9d0e12: ok}
  - caption: The last line says what the commit holds. Only the highlight moves; nothing is printed again.
    run: {hl: {"3 insertions(+)": info}}
```

## Pair

```show
title: ansible-playbook site.yml, and the grid
simplifies: Two tasks; output trimmed.
scene:
  - {type: terminal, host: "ansible@ctl: ~/site", from: "test fixture (not a lab: no real run)"}
  - type: lanes
    lanes: [srv1, srv2]
    slots: [{facts: Gathering Facts}, {key: copy key}]
simulate:
  - caption: Gathering Facts on both hosts.
    run: {cmd: ansible-playbook site.yml, out: "TASK [Gathering Facts] ***\nok: [srv1]\nok: [srv2]"}
    pins: {now: facts}
    mark: {srv1.facts: {text: ok, tone: ok}, srv2.facts: {text: ok, tone: ok}}
  - caption: The key is copied; srv2 fails.
    run: {out: "TASK [copy key] ***\nchanged: [srv1]\nfatal: [srv2]: FAILED!", hl: {"fatal: [srv2]: FAILED!": bad}}
    pins: {now: key}
    mark: {srv1.key: {text: changed, tone: warn}, srv2.key: {text: failed, tone: bad}}
```

```show
title: A merge and the file it changed
simplifies: One file; the diff is left out.
scene:
  - type: tree
    layout: graph
    rows: [main, fix]
    nodes:
      - {id: a1, row: main, label: initial}
      - {id: b2, row: fix, parents: [a1], label: fix MTU, hidden: true}
      - {id: c3, row: main, parents: [a1, b2], label: merge, hidden: true}
  - type: table
tables:
  "r2.yml on main":
    columns: [key, value]
    rows: [[mtu, "1500"]]
start: {pins: {main: a1}}
simulate:
  - caption: The fix is committed on a branch; main still says 1500.
    add: [b2]
    pins: {fix: b2}
  - caption: The merge brings it to main.
    add: [c3]
    pins: {main: c3}
    tables: {"r2.yml on main": {set: [[mtu, "9000"]]}}
    mark: {"r2.yml on main": {mtu: {value: ok}}}
```

```show
title: The same route on two routers
simplifies: Each output trimmed to the route's own lines.
scene:
  - {type: terminal, id: srl, host: "admin@r1 (SR Linux)", prompt: "A:r1#", from: "test fixture (not a lab: no real run)"}
  - {type: terminal, id: frr, host: "r2 (FRR)", prompt: "r2#", from: "test fixture (not a lab: no real run)"}
simulate:
  - caption: Both routers are asked for the same prefix.
    run:
      srl: {cmd: show network-instance default route-table ipv4-unicast prefix 10.0.0.2/32, out: "10.0.0.2/32  ospfv2  10  next-hop 10.1.2.2", hl: {ospfv2: info}}
      frr: {cmd: show ip route 10.0.0.2/32, out: "Routing entry for 10.0.0.2/32\n  Known via \"ospf\", distance 110, metric 10", hl: {"\"ospf\"": info}}
  - caption: Only FRR prints the administrative distance.
    run:
      frr: {cmd: "", out: "  * 10.1.2.2, via eth1", hl: {"10.1.2.2": ok}}
```
