# Testing a network change: what to check, when, and against what

## Before you start

This module is the last of the Automation subject, and it builds on four earlier ones without teaching
them again:

- `py-net-scale`: Nornir, its inventory, `nr.run()` and its results. Every lab here collects router state
  with Nornir.
- `ans-primer`: testing in layers (syntax, lint, check mode, an `assert` after the change). This module
  takes that idea from one playbook to the whole network.
- `sot-primer`: intended state, actual state and drift, with NetBox as the record of how the network
  should be. Tests here are written from that record.
- `cicd-primer`: a pipeline as code, stages and gates. Tests are what a gate asks.

## The big picture

A change can be applied without a single error and still break the network. The router accepted every
line; nobody typed anything wrong; and ten minutes later a branch office can't reach the data centre,
because the change did one thing it was meant to do and one thing nobody thought about. The usual
answer is a person who logs in afterwards and "has a look". That works until the network has forty
routers, or the person is tired, or the broken thing is something nobody thought to look at.

This module replaces "have a look" with **tests**: small programs that ask the network a question and
fail loudly when the answer is wrong. You will check state before and after a change, write tests that
say what the network is for rather than what is typed into it, generate those tests from the source of
truth so they grow with the network, and run the change on a copy of the network first. This reading
lesson has nothing to run; the labs that follow do all of it on FRRouting (FRR) routers.

```mermaid
flowchart TD
  P["ntest-primer<br/>(this lesson)"] --> B["ntest-reading-batfish<br/>configuration analysis, shown not run"]
  B --> PP["ntest-check-prepost<br/>snapshot, change, snapshot, diff"]
  PP --> I["ntest-check-intent<br/>tests generated from the source of truth"]
  I --> T["ntest-check-twin<br/>the change on a copy first"]
  T --> TS["ntest-troubleshooting<br/>the change that passed and broke something"]
```

## Concepts for this lesson

- **Test.** A small program that sets up a situation, asks a question and compares the answer with what
  it expects. It passes or fails; there is no "mostly".
- **Assertion.** The line in a test that states what must be true, such as "r1 has a route to
  10.255.0.3/32". If it isn't true, the test fails at that line.
- **Pre-check and post-check.** Tests run just before a change (is the network healthy, so a failure
  later is the change's fault?) and just after it (did the change do what it should, and nothing else?).
- **Snapshot.** A saved copy of the network's state at one moment: each router's routes, neighbours and
  interfaces, written to a file.
- **Diff.** The list of differences between two snapshots.
- **Intent.** What the network is for, stated as an outcome: "every router reaches every loopback".
  Not how it is configured.
- **Twin.** A copy of the network, started from the source of truth, where a change can break things
  safely.
- **Gate.** A point in a pipeline that the change passes only if the tests at that point pass.

## Why a change needs a test

Picture a small network of three routers, r1, r2 and r3, each running Border Gateway Protocol (BGP) with
the other two and each announcing its own loopback address (10.255.0.1, .2 and .3; values made up for
this lesson, the labs use their own design). The change is simple: r2 should start announcing a new
customer prefix, 10.20.0.0/24. The engineer edits r2's outbound route filter so it lets the new prefix
through, applies it, and the router accepts it without a complaint.

But the new filter was written as "allow 10.20.0.0/24", and a route filter that lists what to allow
drops everything else: FRR's documentation says that when a prefix list is defined and no entry matches,
"default deny is applied". r2 stops passing on r3's loopback to r1. The change "worked": the new prefix is
there. Something else, which nobody asked about, is gone. A router accepting a configuration tells you
the configuration is *valid*. It tells you nothing about whether the network still does its job.

```show
title: Accepted is not the same as working
text: r2 gets a new outbound filter to announce a customer prefix. Watch what r1 learns before and after.
simplifies: Three routers and two of r1's routes; the BGP messages are one arrow each, and the timing of the withdrawal is left out.
stage:
  nodes:
    eng: {at: [460, 20], icon: "👤", label: engineer}
    r1: {at: [80, 200], kind: router}
    r2: {at: [460, 200], kind: router}
    r3: {at: [840, 200], kind: router}
  links: [eng-r2, r1-r2, r2-r3]
tables:
  "r1's routes":
    columns: [prefix, learned from]
    rows:
      - [10.255.0.2/32, r2]
      - [10.255.0.3/32, "r2 (from r3)"]
simulate:
  - caption: Before the change r1 learns r2's loopback, and r3's loopback passed on by r2.
    send: [{from: r2, to: r1, label: "UPDATE .2, .3", color: "#1c7ed6"}]
  - caption: The engineer applies the new filter on r2. The router accepts every line; the configuration is valid.
    send: [{from: eng, to: r2, label: "allow 10.20.0.0/24", color: "#e8590c"}]
    ports: {r2:eng: {text: accepted, tone: ok}}
  - caption: r2 now announces the new prefix to r1, as intended.
    send: [{from: r2, to: r1, label: "UPDATE 10.20.0.0/24", color: "#2b8a3e"}]
    tables: {"r1's routes": {set: [[10.20.0.0/24, r2]]}}
  - caption: The filter allows only what it lists, so r2 also withdraws r3's loopback from r1. Nobody asked it to.
    send: [{from: r2, to: r1, label: "WITHDRAW .3", color: "#c92a2a"}]
    tables: {"r1's routes": {del: [10.255.0.3/32]}}
    ports: {r1:r2: {text: lost .3, tone: bad}}
  - caption: "The change did what it was for and broke something else. Only a question about r3's loopback, asked after the change, would have caught it."
```

## Kinds of test, from fast to real

Software engineers sort tests by how much of the real system each one needs. The same sorting works for
a network, and it decides where each test runs.

- **Unit test.** Tests one piece on its own, with no network at all. For network automation the piece is
  usually a template or a function: "the template renders r2's filter with the new prefix and with every
  loopback", "the address plan has no overlapping prefixes". It runs on the controller in a second, on
  every push.
- **Integration test.** Tests the pieces together, against routers that run: a real network or a copy of
  it. "After the change, r1 has a route to every loopback." It needs a running network and takes longer.
- **Pre-check and post-check.** Integration tests run around a change on the network being changed. The
  pre-check proves the network was healthy before you touched it; the post-check proves what changed.

| Kind | Needs | Answers | Example |
|---|---|---|---|
| unit | the code and data only | is the configuration what we meant to write? | the rendered filter contains every loopback |
| integration | running routers (a twin, or the network) | does the network do its job with this change? | r1 has a route to 10.255.0.3/32 |
| pre-check | the network, before the change | is it healthy now, so a later failure is ours? | every BGP session is Established |
| post-check | the network, after the change | did the change do what it should, and nothing else? | the only new route is 10.20.0.0/24 |

The unit test in the table would have caught the filter mistake above, but only if someone thought to
write "and every loopback still passes". The post-check would have caught it without anyone thinking of
it, because it compares everything. Each kind catches what the others miss, so a careful change uses all
of them, cheapest first.

```quiz
question: "A unit test renders r2's new filter and checks that it contains 10.20.0.0/24. It passes. What has it proved?"
choices:
  - text: "That the template writes the new prefix into the filter, and nothing about how the routers behave with it"
    correct: true
    why: "A unit test needs no network: it checks the piece it tests. Whether r1 still reaches r3's loopback is a question for an integration test or a post-check."
  - text: "That the change is safe to apply"
    why: "It checked one line of the output. The broken filter in the story passes this test, because the new prefix is in it."
  - text: "Nothing, because unit tests don't apply to networks"
    why: "They apply to the code and data that build the configuration, which is where many mistakes start, and they run in a second on every push."
```

## pytest: tests as Python functions

The labs write tests with **pytest**, a Python testing tool. Its idea is small: a test is a Python
function whose name starts with `test`, in a file whose name starts with `test_`, and it fails if a plain
Python `assert` in it is false. pytest finds the files and functions by those names, runs them, and
reports each one.

Here is a test file for the story above (an example; the labs have their own):

```python
# test_routes.py
import pytest

LOOPBACKS = ["10.255.0.1/32", "10.255.0.2/32", "10.255.0.3/32"]

@pytest.fixture(scope="session")
def r1_routes():
    return collect_routes("r1")        # asks r1 for its routing table, once per run

@pytest.mark.parametrize("prefix", LOOPBACKS)
def test_r1_has_route(r1_routes, prefix):
    assert prefix in r1_routes, f"r1 has no route to {prefix}"
```

Line by line:

- `@pytest.fixture` makes `r1_routes` a **fixture**: something a test needs, prepared for it. A test asks
  for a fixture by naming it as an argument, and pytest runs the fixture and passes in what it returned.
- `scope="session"` shares that one value with every test in the run, so r1 is asked once, not once per
  test. The default scope, `function`, would ask again for every test.
- `@pytest.mark.parametrize("prefix", LOOPBACKS)` runs the test once for each item of the list, so this
  one function is three tests.
- `assert prefix in r1_routes, f"…"` is the check. The text after the comma is printed if it fails.

When r3's loopback is missing, the end of the run reads like this (example output, shortened):

```text
$ pytest -v test_routes.py
test_routes.py::test_r1_has_route[10.255.0.1/32] PASSED
test_routes.py::test_r1_has_route[10.255.0.2/32] PASSED
test_routes.py::test_r1_has_route[10.255.0.3/32] FAILED
...
FAILED test_routes.py::test_r1_has_route[10.255.0.3/32] - AssertionError: r1 has no route to 10.255.0.3/32
1 failed, 2 passed
$ echo $?
1
```

- `-v` prints one line per test. Each test's name ends with its parameter in brackets, so the failure
  names the broken thing itself: `[10.255.0.3/32]`.
- pytest rewrites the `assert` so a failure shows the values involved, not only "assertion failed". With
  two dictionaries it shows the entries that differ.
- `echo $?` prints pytest's **exit status**: 0 when every test passed, 1 when some failed, and 5 when it
  collected no tests at all. A pipeline reads that number, not the text: it is the gate.

```show
title: What pytest does with a test file
text: Step through one run of test_routes.py while r3's loopback is missing from r1.
simplifies: One file and one fixture; how collect_routes talks to r1 is one arrow.
stage:
  nodes:
    py: {at: [80, 160], icon: "🧪", label: pytest}
    fx: {at: [380, 40], icon: "📦", label: "fixture r1_routes"}
    r1: {at: [700, 40], kind: router}
    gate: {at: [380, 290], icon: "🚦", label: pipeline gate}
  links: [py-fx, fx-r1, py-gate]
tables:
  "test results":
    columns: [test, result]
    rows: []
simulate:
  - caption: pytest finds test_routes.py by its name and sees one test function, parametrized over three loopbacks, so three tests.
  - caption: The first test asks for r1_routes. pytest runs the fixture, which asks r1 for its routing table once.
    send: [{from: py, to: fx, label: "need r1_routes", color: "#1c7ed6"}, {from: fx, to: r1, label: "routing table?", color: "#1c7ed6", at: 0.5}]
  - caption: r1 answers, and the fixture's value is kept for the rest of the run because its scope is session.
    send: [{from: r1, to: fx, label: "routes", color: "#c2255c"}]
  - caption: The three tests each check one prefix against the same routes. Two pass; the one for 10.255.0.3/32 fails at its assert.
    tables: {"test results": {set: [["[10.255.0.1/32]", passed], ["[10.255.0.2/32]", passed], ["[10.255.0.3/32]", FAILED]]}}
  - caption: "pytest exits with status 1. The pipeline gate reads the 1 and stops the change; the report names the missing prefix."
    send: [{from: py, to: gate, label: "exit 1", color: "#c92a2a"}]
    ports: {gate:py: {text: closed, tone: bad}}
```

## Config tests and intent tests

There are two ways to write the question "is r1 connected to r3?", and they fail very differently.

A **config test** checks what is typed into the router: "r1's configuration has `neighbor 10.0.13.1
remote-as 65003`". It is easy to write, because the configuration is a file. But it passes when the line
is there and the session is down: the cable is unplugged, r3's side has a typo, a filter drops every
route. It tests that someone typed the line, which the router already checked when it accepted it.

An **intent test** checks the outcome the network exists for: "r1's session with r3 is Established", "r1
has a route to every loopback", "a ping from r1's loopback reaches r3's". The Internet Research Task
Force's definition of intent, in RFC 9315, is the right frame: a set of goals and outcomes "defined in a
declarative manner without specifying how to achieve or implement them". The RFC's own example of what is
*not* intent is "Configure a given interface with an IP address": that is configuration.

The difference matters most when the change is a redesign. Move r1 to r3 from BGP to a different
protocol and every config test breaks, though nothing is wrong. The intent test, "r1 reaches r3's
loopback", doesn't care how, and stays green. Intent tests survive the changes that config tests are
brittle against, and they catch the faults config tests can't see.

The sources of intent tests are the plain facts of the design: every link up at both ends, every
neighbour Established, every loopback in every routing table, every loopback reachable by ping. A route
in the table is a good sign; a ping that arrives is the proof, because a route can point at a path that
drops the packet.

```show
title: The same session, two tests
text: r1's BGP session with r3 is configured on both routers, but r3's side names the wrong address.
simplifies: One session and two tests; how each test reads r1 is one arrow.
stage:
  nodes:
    cfg: {at: [80, 40], icon: "📄", label: config test}
    int: {at: [80, 280], icon: "🎯", label: intent test}
    r1: {at: [420, 160], kind: router}
    r3: {at: [780, 160], kind: router}
  links: [cfg-r1, int-r1, r1-r3]
tables:
  "results":
    columns: [test, asks, result]
    rows: []
simulate:
  - caption: r1 is configured with r3 as a neighbour. r3 is configured with the wrong address for r1, so it never accepts r1's session.
    send: [{from: r1, to: r3, label: "OPEN", color: "#1c7ed6", drop: "unknown peer"}]
    ports: {r1:r3: {text: not Established, tone: bad}}
  - caption: The config test reads r1's configuration and finds the neighbor line. It passes.
    send: [{from: cfg, to: r1, label: "config has neighbor?", color: "#1c7ed6"}]
    tables: {"results": {set: [["config test", "is the line there?", passed]]}}
  - caption: The intent test asks r1 for the session's state. It is not Established, so the test fails.
    send: [{from: int, to: r1, label: "session state?", color: "#1c7ed6"}, {from: r1, to: int, label: "not Established", color: "#c92a2a", at: 0.6}]
    tables: {"results": {set: [["intent test", "is it Established?", FAILED]]}}
  - caption: "One test checked what was typed and passed; the other checked what the network does and caught the fault."
```

```quiz
question: "A team replaces the BGP sessions in its network with static routes. Overnight, half its tests turn red, though every router still reaches every other. What kind of tests were they?"
choices:
  - text: "Config tests: they checked how the network was configured, and the how changed while the outcome didn't"
    correct: true
    why: "A test of a configuration line breaks whenever that line changes, even when nothing is wrong. An intent test of reachability stays green through a redesign."
  - text: "Intent tests, which always break on a redesign"
    why: "Intent states the outcome without saying how it is achieved, so a change of protocol that keeps the outcome keeps the intent tests green."
  - text: "Unit tests, because they ran without routers"
    why: "Whether they ran with routers or not, the question is what they checked: lines of configuration, not outcomes."
```

## Snapshots and diffs: pre-checks and post-checks

Intent tests answer the questions you thought to ask. A snapshot diff answers the ones you didn't: it
saves everything before the change, everything after, and shows every difference. In the story, nobody
thought to ask about r3's loopback, and the diff would have shown its disappearance anyway.

**Collecting a snapshot.** Nornir runs one task on every router at once and keeps each router's result.
A task that sends `show ip route json`, `show bgp summary json` and the interface list, and saves the
parsed answers per router to a file, makes a snapshot. Two parts of Nornir's results matter here.
`result.failed` is true if any host failed, and `result.failed_hosts` lists them. A snapshot with a
router missing is not a snapshot of the network, so the collection step must fail if any host failed,
before any comparing starts.

**Comparing.** Load the two files and compare them router by router, route by route. Then sort every
difference into one of three piles:

1. **Expected:** the change was meant to do this. "r1 has a new route to 10.20.0.0/24." The change
   itself lists these, written down before it is applied.
2. **Noise:** values that change on their own and mean nothing: uptimes, message counters, timestamps.
   The comparison leaves those fields out on purpose, by name.
3. **Unexpected:** everything else. Any difference here fails the post-check.

The art is in piles 1 and 2. Ignore too little, and every post-check fails on an uptime, so people learn
to ignore failures. Ignore too much, and the real break falls into "noise". So the ignore list is short,
names fields exactly, and is reviewed like code, and the expected list belongs to the change, not to the
test suite.

```show
title: A post-check diff, sorted
text: Snapshots of r1 before and after the filter change, compared field by field.
simplifies: One router and four differences; the snapshot of r2 and r3 is left out.
stage:
  nodes:
    pre: {at: [80, 60], icon: "📸", label: pre snapshot}
    post: {at: [80, 260], icon: "📸", label: post snapshot}
    cmp: {at: [420, 160], icon: "⚖", label: compare}
    chg: {at: [420, 20], icon: "📝", label: "change: expected list"}
    out: {at: [780, 160], icon: "🚦", label: post-check}
  links: [pre-cmp, post-cmp, chg-cmp, cmp-out]
tables:
  "differences on r1":
    columns: [field, before, after, pile]
    rows: []
simulate:
  - caption: The compare step loads both snapshots and lists every difference on r1.
    send: [{from: pre, to: cmp, label: "before", color: "#1c7ed6"}, {from: post, to: cmp, label: "after", color: "#1c7ed6"}]
    tables: {"differences on r1": {set: [["route 10.20.0.0/24", "(none)", "via r2", "?"], ["route 10.255.0.3/32", "via r2", "(none)", "?"], ["BGP r2 uptime", "3d", "2m", "?"], ["BGP r2 messages", "8120", "8131", "?"]]}}
  - caption: The change listed the new prefix as expected, so that difference is fine.
    send: [{from: chg, to: cmp, label: "+10.20.0.0/24", color: "#2b8a3e"}]
    tables: {"differences on r1": {set: [["route 10.20.0.0/24", "(none)", "via r2", expected]]}}
  - caption: Uptime and message counters change on their own. The compare step leaves those named fields out.
    tables: {"differences on r1": {set: [["BGP r2 uptime", "3d", "2m", noise], ["BGP r2 messages", "8120", "8131", noise]]}}
  - caption: The lost route to r3's loopback is in neither list, so it is unexpected.
    tables: {"differences on r1": {set: [["route 10.255.0.3/32", "via r2", "(none)", UNEXPECTED]]}}
  - caption: "One unexpected difference fails the post-check, and the report says exactly which. Nobody had to think of asking about r3."
    send: [{from: cmp, to: out, label: "1 unexpected", color: "#c92a2a"}]
    ports: {out:cmp: {text: failed, tone: bad}}
```

Two more rules make pre and post checks trustworthy. Run the **pre-check first**, and stop if it fails:
if a session was already down before the change, the post-check can't tell whether the change is to
blame. And take the post snapshot after the network has **settled**: BGP and the Interior Gateway
Protocol (IGP) need time to send their updates, so a snapshot taken at once compares a network still
moving. A post-check that waits until the routing answers stop changing, with a time limit, is better
than one fixed pause.

```quiz
question: "A post-check fails because BGP session uptimes on every router reset after a change that restarted BGP. The team adds `uptime` to the ignore list. Next week a post-check passes while a session is down. What went wrong?"
choices:
  - text: "Nothing in the ignore list did it; the suite was missing a state check, because uptime was never the way to see a session down"
    correct: true
    why: "Ignoring uptime is right: it changes on its own. A session's state (Established or not) is a separate field, and it must stay in the comparison and in the intent tests."
  - text: "Ignore lists are always wrong; every field must be compared"
    why: "Then every restart fails the post-check on uptimes, people learn to ignore failures, and the real one gets ignored too."
  - text: "The pre-check should have been skipped"
    why: "The pre-check proves the network was healthy first; skipping it only makes the next failure harder to blame."
```

## Tests generated from the source of truth

The test file above has its three loopbacks typed in. Add a fourth router and the list is wrong, and no
test fails, because a test that doesn't exist can't fail. That is the same problem `sot-primer` solved for
the inventory: a second, hand-kept copy of data the source of truth already has.

So the labs generate the tests' parameters from the source of truth. A small function reads the design
(NetBox through its API with pynetbox, or a YAML design file) and returns the facts: every device, every
loopback, every link with its two ends, every BGP session with its peer. pytest's `parametrize` then makes
one test per fact. When a router is added in the source of truth, the next run has its tests, with no test
file edited. pytest also lets a `conftest.py` file next to the tests hold fixtures every test file there
can use, and a hook, `pytest_generate_tests`, that sets parameters while pytest collects the tests: a
natural place to read the design once.

```python
# conftest.py (example): the facts come from the design, not from this file
def pytest_generate_tests(metafunc):
    design = load_design()                      # NetBox via pynetbox, or design.yml
    if "loopback" in metafunc.fixturenames:
        metafunc.parametrize("loopback", design.loopbacks())
    if "session" in metafunc.fixturenames:
        metafunc.parametrize("session", design.bgp_sessions(), ids=str)
```

- `metafunc` describes the test pytest is collecting; `metafunc.fixturenames` is the list of arguments it
  asks for.
- `metafunc.parametrize("loopback", …)` makes one test per item, as the decorator did.
- `ids=str` names each test by its item, so a failure reads `test_session_up[r1-r3]`.

**The trap: an empty list.** If `load_design()` returns no loopbacks (a wrong NetBox filter, an expired
token, an empty file), pytest makes zero loopback tests, and zero tests can't fail. pytest's
documentation says a test given an empty parameter list is skipped. A run where every test was skipped,
or none was collected, can look green to a person skimming it. So the generated suite always starts with
one plain test of its own input: "the design has the routers we expect, and none of them is missing a
loopback". If the source of truth goes quiet, that test fails.

```show
title: From the source of truth to tests
text: The design has three routers; then r4 is added. Then the token expires.
simplifies: Loopback tests only; how the design is read is one arrow.
stage:
  nodes:
    sot: {at: [80, 160], icon: "📘", label: source of truth}
    gen: {at: [420, 160], icon: "⚙", label: pytest_generate_tests}
    run: {at: [780, 160], icon: "🧪", label: test run}
  links: [sot-gen, gen-run]
tables:
  "tests made":
    columns: [test, result]
    rows: []
simulate:
  - caption: pytest collects the tests. The hook reads the design and gets three loopbacks.
    send: [{from: sot, to: gen, label: ".1 .2 .3", color: "#1c7ed6"}]
  - caption: It makes one test per loopback, plus the input test that checks the design itself.
    send: [{from: gen, to: run, label: "4 tests", color: "#2b8a3e"}]
    tables: {"tests made": {set: [["design has routers", passed], ["loopback[10.255.0.1]", passed], ["loopback[10.255.0.2]", passed], ["loopback[10.255.0.3]", passed]]}}
  - caption: r4 is added to the source of truth. The next run has a test for its loopback, and no test file was edited.
    send: [{from: sot, to: gen, label: "+ .4", color: "#1c7ed6"}]
    tables: {"tests made": {set: [["loopback[10.255.0.4]", passed]]}}
  - caption: Later the token the hook uses expires, and the design comes back empty. Zero loopback tests are made.
    send: [{from: sot, to: gen, label: "(nothing)", color: "#c92a2a"}]
    tables: {"tests made": {del: ["loopback[10.255.0.1]", "loopback[10.255.0.2]", "loopback[10.255.0.3]", "loopback[10.255.0.4]"]}}
  - caption: "The input test is what fails now: the design has no routers. Without it the run would have shown no failures at all."
    tables: {"tests made": {set: [["design has routers", FAILED]]}}
    ports: {run:gen: {text: empty input, tone: bad}}
```

Generating from the source of truth has one more consequence, and it is a good one: the tests test the
*design*, so a router that drifted from the design fails them. That is the reconcile idea from
`sot-nb-reconcile`, now run on every change.

```quiz
question: "The intent suite is generated from NetBox. A new router, r5, is cabled and configured, but nobody has added it to NetBox yet. What does the suite say about r5?"
choices:
  - text: "Nothing: the tests come from NetBox, so there are no tests for a router NetBox doesn't have"
    correct: true
    why: "A generated suite tests the design. A router outside the design is invisible to it, which is one more reason every change starts in the source of truth."
  - text: "Its loopback test fails, because r5 isn't reachable"
    why: "There is no r5 loopback test to fail: the parameters came from NetBox, and r5 isn't in it."
  - text: "pytest finds r5 on the network by itself"
    why: "pytest runs the tests it is given; it doesn't discover routers."
```

## A twin, and what it can't prove

Pre and post checks catch a bad change after it has hit the network. Better to catch it before. A
**twin** is a copy of the network where the change can break things first. The labs build it from the
source of truth: the same design that generates the tests renders a containerlab topology file (nodes
and links, in YAML) and each router's starting configuration, and the twin starts beside the real
routers in the same lab. Apply the change to the twin, run the whole suite there, and only a green twin
lets the change go on.

The Internet Research Task Force's network management group is writing this idea down in an
Internet-Draft, "Network Digital Twin: Concepts and Reference Architecture", still work in progress. It
describes a twin as a sandbox for "validating data-driven insights without affecting end-users", and it
is frank about the hard parts: keeping a twin in sync with the real network "is challenging", and
cloning a large network has a high resource cost.

That frankness is the lesson. A twin proves that **the design, with this change, works on this
software**. It cannot prove:

- **That the real network matches the design.** The twin is built from the source of truth. If
  someone typed a fix by hand on a real router, the twin doesn't have it, and the change may behave
  differently there. This is why the pre-check on the real network still runs.
- **Anything about hardware.** Containers have no optics, no line cards and no forwarding chips. A change
  that hits a hardware limit or bug passes on the twin.
- **Load and timing.** The twin carries almost no traffic, so a change that only fails under load, or a
  convergence that is fast with ten routes and slow with a full table, looks fine.
- **The neighbours you don't own.** A provider's routers, a customer's firewall: they aren't in your
  source of truth, so they aren't in the twin, except as a stand-in.
- **A different software version.** The twin is only as close as its software. In these labs the twin
  runs the same FRR image as the routers it copies, which is the best case.

```show
title: Green on the twin, red on the network
text: The change passes every test on the twin. On the real network, r3 carries a hand-typed fix the source of truth never got.
simplifies: One change and one drifted setting; the test suite is one step on each side.
stage:
  nodes:
    sot: {at: [440, 20], icon: "📘", label: source of truth}
    t3: {at: [140, 160], kind: router, label: twin r3}
    r3: {at: [740, 160], kind: router, label: real r3}
    eng: {at: [740, 300], icon: "👤", label: last month's fix}
  links: [sot-t3, sot-r3, eng-r3]
tables:
  "results":
    columns: [where, pre-check, change, post-check]
    rows: []
simulate:
  - caption: The twin is started from the source of truth, so twin r3 is exactly the design.
    send: [{from: sot, to: t3, label: "design", color: "#1c7ed6"}]
  - caption: The change goes to the twin and the whole suite passes there.
    send: [{from: sot, to: t3, label: "change", color: "#2b8a3e"}]
    tables: {"results": {set: [[twin, passed, applied, passed]]}}
  - caption: Real r3 has a setting someone typed by hand last month and never put in the source of truth. The twin can't know it.
    send: [{from: eng, to: r3, label: "typed by hand", color: "#e8590c"}]
    ports: {r3:eng: {text: drift, tone: warn}}
  - caption: The pre-check on the real network compares it with the design and finds the drift, before the change is applied.
    send: [{from: sot, to: r3, label: "pre-check", color: "#1c7ed6"}]
    tables: {"results": {set: [[network, FAILED, "not applied", "-"]]}}
    ports: {r3:sot: {text: pre-check failed, tone: bad}}
  - caption: "The twin proved the design works with the change. Only the real network's own pre-check could show the real network isn't the design."
```

```quiz
question: "A change passes every test on the twin, then breaks a link on the real network. The real routers use different hardware from the twin's containers. What is the most useful thing to add?"
choices:
  - text: "Keep the twin, and make sure the post-check on the real network tests that link, so the next such fault is caught and rolled back at once"
    correct: true
    why: "A twin can't prove anything about hardware, so the real network's own checks stay the last line. The twin still catches every design and software mistake earlier and cheaper."
  - text: "Stop using the twin, since it missed the fault"
    why: "It missed what it can never prove. Dropping it loses every fault it does catch before the change reaches the network."
  - text: "Run the twin's tests twice"
    why: "The twin has no hardware to test, however many times it runs. Running again changes nothing."
```

## Where tests sit in a pipeline

Each kind of test has a place in the pipeline that carries a change from a commit to the network, and
the order is cheapest first: a test that runs in a second on the controller goes before one that needs a
twin, which goes before anything touches the network.

```mermaid
flowchart LR
  C["commit,<br/>pull request"] --> U["lint and<br/>unit tests"]
  U --> TW["twin: apply,<br/>full suite"]
  TW --> A["review and<br/>approval"]
  A --> PRE["pre-check<br/>on the network"]
  PRE --> D["apply"]
  D --> POST["post-check:<br/>intent + diff"]
  POST -- fail --> RB["roll back"]
  POST -- pass --> OK["done"]
```

Every arrow is a gate, and every gate reads an exit status: pytest's 0 lets the change on, anything else
stops it. Continuous Integration (CI) servers also read a machine report of each test, and pytest writes
one with `--junit-xml=<file>`, which its documentation describes as result files that "Jenkins or other
Continuous integration servers" can read. A failure at the post-check is the one that has already touched
the network, which is why it leads straight to a rollback, and why everything before it tries to make it
rare. `cicd-rollback` builds that step; this module fills in the tests.

```show
title: One change through the gates
text: The filter change from the start of the lesson, with the module's tests in its way.
simplifies: The review step and the rollback are one step each; times are left out.
stage:
  nodes:
    c: {at: [40, 160], icon: "📝", label: commit}
    u: {at: [240, 160], icon: "🧪", label: unit tests}
    tw: {at: [440, 160], icon: "🪞", label: twin}
    pre: {at: [640, 160], icon: "🔍", label: pre-check}
    net: {at: [840, 160], kind: router, label: network}
  links: [c-u, u-tw, tw-pre, pre-net]
simulate:
  - caption: The commit renders r2's new filter. The unit test only checks that the new prefix is in it, so it passes.
    send: [{from: c, to: u, label: "render", color: "#1c7ed6"}]
    ports: {u:c: {text: exit 0, tone: ok}}
  - caption: The twin applies the change and runs the generated suite. r1's test for r3's loopback fails.
    send: [{from: u, to: tw, label: "apply on twin", color: "#1c7ed6"}]
    ports: {tw:u: {text: exit 1, tone: bad}}
  - caption: The gate reads exit status 1 and stops the change. Nothing reaches the pre-check, and nothing touches the network.
    send: [{from: tw, to: pre, label: "change", color: "#c92a2a", drop: "gate closed"}]
  - caption: The engineer fixes the filter to allow the loopbacks too, and the commit goes round again. This time every gate passes and the post-check finds only the expected new route.
    send: [{path: [c, u, tw, pre, net], label: "fixed change", color: "#2b8a3e"}]
    ports: {tw:u: {text: exit 0, tone: ok}, pre:tw: {text: exit 0, tone: ok}}
```

## Testing the tests

A test that can't fail is worse than no test, because it looks like protection. A typo in a field name,
a check against the wrong router, an empty parameter list: each makes a test that passes on a broken
network. The cure is the rule PYITE's own lab checks follow: **every test must fail on a network that
has the fault it is for, and pass after the fix**. When you write a test, break the thing on purpose (on
the twin), see the test go red, then fix it and see it go green. Only then does green mean something.

The same rule closes the loop after an incident. When a change passes every test and still breaks
something, the first job after restoring service is to write the test that would have caught it, prove
it fails on the broken state, and add it to the suite. `ntest-troubleshooting` is that job.

pytest has a tool for a known gap you can't fix today: `@pytest.mark.xfail` marks a test as expected to
fail. With `strict=True`, pytest fails the run when such a test unexpectedly passes, so the
day the gap is fixed, someone has to notice and remove the mark.

## Check your understanding

1. A change is applied with no errors. Name two things that fact does not tell you.

   <details class="deeper"><summary>Answer</summary>

   That the network still does its job (every loopback reachable, every session up), and that the change
   did nothing besides what it was for. A router accepting a configuration checks only that it is valid.

   </details>

2. Write one config test and one intent test for "r2 and r3 are BGP neighbours". Which one survives a
   redesign?

   <details class="deeper"><summary>Answer</summary>

   Config: "r2's configuration has a neighbor line for r3's address". Intent: "r2's session with r3 is
   Established" (or, at the level of outcomes, "r2 reaches r3's loopback"). The intent test survives a
   redesign that keeps the outcome.

   </details>

3. Name the three piles a post-check sorts differences into, and which one fails it.

   <details class="deeper"><summary>Answer</summary>

   Expected (the change listed it), noise (fields that change on their own, left out by name), and
   unexpected. Any unexpected difference fails the post-check.

   </details>

4. A generated suite reports "0 failed". What would you check before trusting it?

   <details class="deeper"><summary>Answer</summary>

   How many tests ran and how many were skipped: an empty design makes zero tests. The suite's own input
   test ("the design has the routers we expect") should be there and should have passed.

   </details>

5. Name three things a twin built from the source of truth cannot prove about the real network.

   <details class="deeper"><summary>Answer</summary>

   That the real network matches the design (drift), anything about hardware, behaviour under real load
   and timing, and the behaviour of neighbours outside your source of truth. Any three.

   </details>

## Where you'll see this

- `ntest-reading-batfish`: configuration analysis, which answers many of these questions from the
  configuration files alone, without a running network; shown, not run.
- `ntest-check-prepost`: pytest and Nornir snapshots before and after a change, and a diff that ignores
  only what should change.
- `ntest-check-intent`: intent tests generated from the source of truth, green on the good network and
  naming the broken intent on a bad one.
- `ntest-check-twin`: a twin started from the source of truth, the change and the suite run there first.
- `ntest-troubleshooting`: a change that passed and broke something untested; find the gap, write the
  missing test.
- `py-net-scale` (Nornir), `sot-nb-reconcile` (drift), `ans-play-testing` (`assert` after a change) and
  `cicd-rollback` (the step after a failed post-check).

## Reference

- [pytest: How to write and report assertions](https://docs.pytest.org/en/8.3.x/how-to/assert.html): plain `assert`; the values of subexpressions in a failure; the message after the comma; dictionaries compared by their differing entries (pytest).
- [pytest: Fixtures](https://docs.pytest.org/en/8.3.x/how-to/fixtures.html): tests request fixtures by argument name; scopes `function` (default) to `session`; `yield` fixtures for teardown (pytest).
- [pytest: Fixtures reference](https://docs.pytest.org/en/8.3.x/reference/fixtures.html): "Fixtures defined in a `conftest.py` can be used by any test in that package without needing to import them" (tests generated from the source of truth).
- [pytest: How to parametrize](https://docs.pytest.org/en/8.3.x/how-to/parametrize.html): `@pytest.mark.parametrize`, test ids in brackets, `pytest_generate_tests` and `metafunc.parametrize`, an empty parameter list skipped (pytest; tests generated from the source of truth).
- [pytest: Good integration practices](https://docs.pytest.org/en/8.3.x/explanation/goodpractices.html): test discovery by `test_*.py` files and `test`-prefixed functions (pytest).
- [pytest: Exit codes](https://docs.pytest.org/en/8.3.x/reference/exit-codes.html): 0 all passed, 1 some failed, 5 no tests collected (pytest, pipeline).
- [pytest: Managing output](https://docs.pytest.org/en/8.3.x/how-to/output.html): `-v`, the short summary, `--junit-xml` result files for CI servers (pytest, pipeline).
- [pytest: Skip and xfail](https://docs.pytest.org/en/8.3.x/how-to/skipping.html): `xfail`, an unexpected pass, `strict=True` (testing the tests).
- [Nornir tutorial: Failed tasks](https://nornir.readthedocs.io/en/latest/tutorial/failed_tasks.html): `result.failed`, `result.failed_hosts`, failed hosts skipped by later tasks (snapshots).
- [Nornir tutorial: Processing results](https://nornir.readthedocs.io/en/latest/tutorial/task_results.html): aggregated results per host, `changed` and `failed` (snapshots).
- [RFC 9315: Intent-Based Networking, Concepts and Definitions](https://www.rfc-editor.org/rfc/rfc9315.html) (IRTF, Informational): §2 the definition of intent; §3.1 "Configure a given interface with an IP address" as configuration, not intent (config tests and intent tests).
- [Internet-Draft: Network Digital Twin, Concepts and Reference Architecture](https://datatracker.ietf.org/doc/html/draft-irtf-nmrg-network-digital-twin-arch) (draft-irtf-nmrg-network-digital-twin-arch-13, work in progress): §1 a sandbox "without affecting end-users"; §6 keeping a twin in sync "is challenging", resource cost of cloning a large network (a twin).
- [containerlab: Topology definition](https://containerlab.dev/manual/topo-def-file/): a topology as a `*.clab.yml` YAML file of nodes and links (a twin).
- [NetBox documentation: REST API Overview](https://netboxlabs.com/docs/netbox/integrations/rest-api/) and [pynetbox](https://github.com/netbox-community/pynetbox): reading the design through the API (tests generated from the source of truth).
- [FRR documentation: Filtering](https://docs.frrouting.org/en/latest/filter.html): a defined prefix list with no matching entry, "default deny is applied" (why a change needs a test).
- FRR's JSON output of `show bgp summary json` and `show ip route json`, as read in `py-net-ssh` (snapshots).
