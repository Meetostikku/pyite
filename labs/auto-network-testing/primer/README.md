# Testing a network change: what to check, when, and against what

## Introduction

**What it is, and the problem it solves.** A change can be applied without a single error and still break the network. The router accepted every
line; nobody typed anything wrong; and ten minutes later a branch office can't reach the data center,
because the change did one thing it was meant to do and one thing nobody thought about. The usual
answer is a person who logs in afterwards and "has a look". That works until the network has forty
routers, or the person is tired, or the broken thing is something nobody thought to look at.

This module replaces "have a look" with **tests**: small programs that ask the network a question and fail
loudly when the answer is wrong. You will check state before and after a change (a pre-check and a
post-check), write tests that say what the network is for rather than what is typed into it, generate those
tests from the source of truth so they grow with the network, and run the change on a copy of the network
first.

**Where it came from.** Testing a program with other small programs is much older than network
automation, and software engineers worked out most of its habits first. JUnit, a test framework for the
Java language, is older than pytest and has nothing to do with Python. Kent Beck and Erich Gamma wrote its
first version together on a flight from Zurich to a 1997 conference in Atlanta ([Fowler,
"Xunit"](https://martinfowler.com/bliki/Xunit.html)).

pytest, the Python framework this module uses, grew out of the testing tools of PyPy, a project to write a
Python interpreter, where Holger Krekel reworked the test framework in June 2003. Python already had a test
framework, unittest, but in 2004 Krekel's notes for a new library called parts of the standard library
"written in a pretty much java-like style, especially the unittest-framework". The tool was called py.test
from 2004, and pytest 2.0.0, in November 2010, was its first release as a package of its own ([pytest,
"History"](https://docs.pytest.org/en/stable/history.html)).

Network operators asked for the same kind of checking in their own terms. At the Internet Architecture
Board (IAB) network management workshop of 2002, one of their requirements was that it must be easy to do
consistency checks of configurations over time and between the ends of a link, and another that text tools
such as diff can be used on configurations ([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)).
The words "intent" and "twin" came to networking later, and each section that teaches one tells where its
word came from.

**Where it's used today.** The operators of very large networks build these checks into their own tools.
Amazon's account of its 2017 storage outage, told in "Why a change needs a test", ends with a check added to
the tool that caused it. Microsoft Research and Azure built CrystalNet, an emulator that helps network
engineers catch problems from routine maintenance, upgrades, software bugs and human errors on a copy of
the network first ([Microsoft Research, "Eliminating network
downtime"](https://www.microsoft.com/en-us/research/blog/eliminating-network-downtime/)). Batfish, which
reads configurations instead of running them, grew from a research prototype into a tool used at large
companies ([Brown et al., 2023](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

**Where this lesson fits.** This reading is the first lesson of the network testing module, and it has
nothing to run. `ntest-reading-batfish` follows it with configuration analysis, shown but not run. The
`ntest-check` series then does the rest on FRRouting (FRR) routers: `ntest-check-prepost` checks state
before and after a change, `ntest-check-intent` generates tests from the source of truth, and
`ntest-check-twin` runs the change on a copy first. `ntest-troubleshooting` ends the module with a change
that passed its tests and still broke something.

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

The examples also assume the routing basics: a loopback address, a Border Gateway Protocol (BGP) session and
its Established state, and a filter on the routes a router announces. You should be able to read a short
Python function; pytest itself is taught here.

## The big picture

The animation below plays the Introduction's problem on three routers: a change the router accepted, a
person who had a look, and the post-check that noticed.

```show
title: "A change the router accepted, and the test that noticed"
text: "r2 gets a new outbound filter that should add the customer prefix. It also drops r3's loopback, which nobody meant."
simplifies: "Three stages of a change; the test output is from the run shown later in this lesson."
scene:
  type: lanes
  from: "ntest-check-prepost throwaway: pytest 8 on the ntest image (Dec 21)"
  lanes: [{chg: filter change}]
  slots: [{apply: router applies it}, {look: someone has a look}, {test: post-check}]
simulate:
  - caption: "r2 accepts every line. No error, no warning: the configuration is valid."
    pins: {now: apply}
    mark: {chg.apply: {text: accepted, tone: ok}}
  - caption: "Someone logs in and checks the new customer prefix: it's there. Nobody thinks to look for r3's loopback."
    pins: {now: look}
    mark: {chg.look: {text: "looks fine", tone: warn}}
  - caption: "A post-check asks r1 for a route to every loopback. Two pass; 10.255.0.3/32 fails, and the test names it."
    pins: {now: test}
    mark: {chg.test: {text: "1 failed, 2 passed", tone: bad}}
```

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
- **Snapshot.** A saved copy of the network's state at one moment: each router's routes, neighbors and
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

But the new filter was written as "allow 10.20.0.0/24", and a route filter that lists what to allow drops
everything else: FRR's documentation says that when a prefix list is defined and no entry matches, "default
deny is applied".

r2 stops passing on r3's loopback to r1. The change "worked": the new prefix is there. Something else, which
nobody asked about, is gone. A router accepting a configuration tells you the configuration is *valid*. It
tells you nothing about whether the network still does its job.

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

The r2 story is made up; the pattern is not. On 28 February 2017 Amazon's storage service S3, in its
Northern Virginia region, went down for about four hours. Amazon's own summary: an authorized team member,
following an established playbook, ran a command meant to remove a few servers from one of S3's
subsystems. One of the command's inputs was entered incorrectly, and a much larger set of servers was
removed, including servers two other subsystems depended on. Both had to be fully restarted, and S3
couldn't serve requests until they were back.

The command was valid, and the tool did exactly what it was told. Nothing asked whether the result
would leave the service able to work. **Amazon's fix was a check inside the tool: it now removes
capacity more slowly, and refuses any removal that would take a subsystem below its minimum
capacity**, and other tools were audited for the same kind of check. That is a test of intent, run
before the change lands. This lesson builds the same habit for a network.

```show
title: A valid command, the wrong result, and the check that followed
text: "Amazon S3, 28 February 2017, from Amazon's own summary of the event (aws.amazon.com/message/41926)."
simplifies: "The two subsystems that needed a restart (index and placement) are drawn, the rest of S3 is not; the restart and recovery, which took most of the four hours, are one step."
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: engineer}
    tool: {at: [240, 130], kind: server, label: removal tool}
    idx: {at: [450, 40], kind: server, label: index subsystem}
    plc: {at: [450, 220], kind: server, label: placement subsystem}
  links:
    - eng-tool
    - tool-idx
    - tool-plc
simulate:
  - caption: "9:37 AM PST: an engineer, following an established playbook, runs a command to remove a few servers from one S3 subsystem (Amazon's summary)."
    send: [{from: eng, to: tool, label: "remove servers (one input wrong)"}]
  - caption: "One input was entered incorrectly. The tool accepts it, as it should accept any valid command."
    ports: {tool:eng: {text: accepted, tone: info}}
  - caption: "It removes a much larger set of servers, including ones two other subsystems need."
    send:
      - {from: tool, to: idx, label: remove servers}
      - {from: tool, to: plc, label: remove servers}
    ports: {idx:tool: {text: full restart, tone: bad}, plc:tool: {text: full restart, tone: bad}}
  - caption: "S3 can't serve requests until both subsystems restart; full service takes about four hours."
    links: {tool:idx: down, tool:plc: down}
    ports: {idx:tool: {text: down ≈ 4 hours, tone: bad}, plc:tool: {text: down ≈ 4 hours, tone: bad}}
  - caption: "The fix: the tool removes capacity more slowly and refuses to take a subsystem below its minimum capacity; other tools were audited too. A check of the result, before the change."
    links: {tool:idx: up, tool:plc: up}
    send:
      - {from: eng, to: tool, label: remove servers}
      - {from: tool, to: idx, label: remove, drop: below minimum, at: 0.6}
    ports: {idx:tool: null, plc:tool: null, tool:eng: {text: checks first, tone: ok}}
```

```quiz
question: "r2 accepted the new outbound filter without a single complaint. What does that tell you?"
choices:
  - text: "That the configuration is valid, and nothing about whether the network still does its job"
    correct: true
    why: "The filter was valid and the new prefix appeared, yet r1 lost r3's loopback. Only a question asked after the change would have caught it."
  - text: "That the change worked, because the new customer prefix is now announced"
    why: "The new prefix did appear, and something nobody asked about was gone. Checking only what the change was for misses that."
  - text: "That no other routes were dropped, because FRR would refuse a filter that drops routes"
    why: "FRR's documentation says that when no entry of a prefix list matches, default deny is applied. A filter that drops routes is perfectly valid."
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

The idea of having many cheap tests and few expensive ones has a name, the **test pyramid**. The problem it
answered was suites that tested everything through the finished product's screens. Such tests, Martin Fowler
writes, are "brittle, expensive to write, and time consuming to run" ([Fowler, "Test
Pyramid"](https://martinfowler.com/bliki/TestPyramid.html)).

The wide bottom of the pyramid is unit tests, and the narrow top is tests of the whole system. In a
network, the top is a test that needs every router running.

The shape is advice about cost, not a law. Fowler adds that if the high-level tests are "fast, reliable,
and cheap to modify", the lower ones aren't needed. For this module's three small routers, a
whole-network test is quick to run, so its labs lean on integration tests more than a pyramid would
suggest. With hundreds of routers the balance changes, and every fault a unit test catches saves a slow
run.

<details class="deeper"><summary>Going deeper: where the test pyramid came from</summary>

Mike Cohn described the pyramid in his 2009 book "Succeeding with Agile", after first drawing it in a
conversation with Lisa Crispin in 2003 or 2004 ([Fowler, "Test
Pyramid"](https://martinfowler.com/bliki/TestPyramid.html)).

</details>

```show
title: "Which kind would have caught the lost loopback?"
text: "The story's change, set against the four kinds of test in the table."
simplifies: "One mistake; other mistakes are caught by other kinds."
scene: {type: table}
tables:
  kinds:
    columns: [kind, runs, "catches it?"]
    rows:
      - [unit, "on every push, no network", "?"]
      - [pre-check, before the change, "?"]
      - [integration, on running routers, "?"]
      - [post-check, after the change, "?"]
simulate:
  - caption: "The unit test checks the rendered filter. It catches the mistake only if someone wrote 'and every loopback still passes'."
    tables: {kinds: {set: [[unit, "on every push, no network", only if someone wrote it]]}}
    mark: {kinds: {unit: {"catches it?": warn}}}
  - caption: "The pre-check runs before the change, so it can't see the change's effect. It proves the network was healthy, so a later failure is the change's."
    tables: {kinds: {set: [[pre-check, before the change, "no: it proves the baseline"]]}}
    mark: {kinds: {pre-check: {"catches it?": muted}}}
  - caption: "An integration test on a twin, asking for a route to every loopback, fails before production is touched."
    tables: {kinds: {set: [[integration, on running routers, "yes, on a twin first"]]}}
    mark: {kinds: {integration: {"catches it?": ok}}}
  - caption: "The post-check compares everything with the pre-check, so it catches the loss without anyone thinking of it, but only after the change is live."
    tables: {kinds: {set: [[post-check, after the change, "yes, once it is live"]]}}
    mark: {kinds: {post-check: {"catches it?": ok}}}
```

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

That smallness was the point. A testing package, Holger Krekel wrote in his 2004 notes, should need as
little boilerplate as possible, and a test should "use the real thing", a plain assert, instead of a set of
special assert methods ([pytest, "History"](https://docs.pytest.org/en/stable/history.html)).

For a network engineer that means a check reads like the sentence it stands for: this prefix is in those
routes.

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

<details class="deeper"><summary>Going deeper: how a plain assert can show its values, and why fixtures replaced setup functions</summary>

Python's own assert says only that something was false. The same 2004 notes named that as the price of
the real thing: "you get unhelpful 'assertion failed' errors with no information". py.test's first
answer was to run a failed assert a second time and note the values on the way. That goes wrong when the
assert itself changes something. Reading a file to its end, for example, gives an empty answer the
second time.

Version 2.1, in July 2011, replaced this with **assertion rewriting**, written by Benjamin Peterson:
pytest changes the test's code before running it, so the values are saved during the one and only run
([Peterson, 2011](http://pybites.blogspot.com/2011/07/behind-scenes-of-pytests-new-assertion.html)). A
network test has the same need: a second question to a router can get a different answer from the first.

Fixtures replaced an older pattern too: setup and teardown functions that run around every test,
whatever the test needs. pytest's documentation lists what fixtures improve: each has a name, a test
declares the ones it uses, fixtures can use other fixtures, and one can be shared across a function, a
module or the whole session ([pytest, "About
fixtures"](https://docs.pytest.org/en/stable/explanation/fixtures.html)). 

</details>

```show
title: What pytest does with a test file
text: "test_routes.py, run for real on ntest-check-prepost's routers, with r3's loopback address taken off so r1 has no route to it."
simplifies: "collect_routes reads r1 with the lab's state.py. pytest's long lines (the routes dictionary) are cut at the first entries, and its header lines are left out."
scene: {type: terminal, host: "root@ctl: /root/ntest", prompt: "#", from: "ntest-check-prepost throwaway: pytest 8 on the ntest image (Dec 21)"}
simulate:
  - caption: "pytest finds test_routes.py, sees one test function parametrized over three loopbacks, and collects three tests."
    run:
      cmd: pytest -v test_routes.py
      out: collecting ... collected 3 items
      hl: {"collected 3 items": info}
  - caption: "The first test asks for the fixture r1_routes, so pytest runs it: r1's routing table is read once, and kept for the whole run (scope session). Two tests pass; the third fails at its assert."
    run:
      out: |
        test_routes.py::test_r1_has_route[10.255.0.1/32] PASSED                  [ 33%]
        test_routes.py::test_r1_has_route[10.255.0.2/32] PASSED                  [ 66%]
        test_routes.py::test_r1_has_route[10.255.0.3/32] FAILED                  [100%]
      hl: {"PASSED": ok, "FAILED": bad}
  - caption: "pytest rewrote the assert, so the failure prints the message and the values it compared: the prefix, and r1's routes, which have no 10.255.0.3/32."
    run:
      out: |
        >       assert prefix in r1_routes, f"r1 has no route to {prefix}"
        E       AssertionError: r1 has no route to 10.255.0.3/32
        E       assert '10.255.0.3/32' in {'10.0.0.0/31': 'connected eth2', ...}
      hl: {"r1 has no route to 10.255.0.3/32": bad}
  - caption: "The summary names the broken thing by its parameter. pytest exits 1: the number a pipeline's gate reads."
    run:
      out: |
        FAILED test_routes.py::test_r1_has_route[10.255.0.3/32] - AssertionError: r1 ...
        ========================= 1 failed, 2 passed in 0.95s ==========================
      hl: {"1 failed, 2 passed": bad}
  - run:
      cmd: echo $?
      out: "1"
      hl: {"1": bad}
    caption: "echo $? prints the exit status: 1, some test failed. 0 would let the change on."
```

```quiz
question: "test_r1_has_route is parametrized over three loopbacks and asks for the fixture r1_routes, which has scope='session'. How many tests run, and how many times is r1 asked for its routes?"
choices:
  - text: "Three tests, and r1 is asked once"
    correct: true
    why: "parametrize makes the one function three tests, and a session-scoped fixture shares one value with every test in the run."
  - text: "One test, and r1 is asked once"
    why: "pytest.mark.parametrize runs the test once for each item of the list, so the run reports three tests, each named with its prefix in brackets."
  - text: "Three tests, and r1 is asked three times"
    why: "That is what the default scope, function, would do. scope='session' prepares the fixture once and passes the same value to all three."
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
neighbor Established, every loopback in every routing table, every loopback reachable by ping. A route
in the table is a good sign; a ping that arrives is the proof, because a route can point at a path that
drops the packet.

Even a network that runs itself, RFC 9315 argues, can't work out what its owner wants from it; someone has
to say so. That is as true of a test suite. No tool can read from the configuration that r1 must reach r3's
loopback, because the configuration only says what was typed.

The RFC's full vision is a system that takes intent in and configures the network by itself. This module
uses only half of it, the half the RFC calls **intent assurance**: comparing what the network does with
what it was meant to do ([RFC 9315 §5.2](https://www.rfc-editor.org/rfc/rfc9315.html#section-5.2)).

<details class="deeper"><summary>Going deeper: where the word "intent" came from</summary>

The word "intent" arrived in networking with a different aim. It was first used for autonomic networks,
networks meant to run themselves, where intent was "an abstract, high-level policy used to operate the
network". RFC 9315, published in October 2022 by A. Clemm and three co-authors, was written because the
terms had come to be "used loosely and inconsistently" and confused with others such as policy ([RFC 9315,
abstract and §3.1](https://www.rfc-editor.org/rfc/rfc9315.html#section-3.1)).

</details>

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
  - caption: r1 is configured with r3 as a neighbor. r3 is configured with the wrong address for r1, so it never accepts r1's session.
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

Operators asked for this kind of comparison in writing. At a workshop on
network management in 2002, their list of requirements said it must be easy to check configurations
"over time and between the ends of a link", and "highly desirable" that ordinary text tools such as diff
could be used on them. For that, devices "should not arbitrarily reorder data" ([RFC 3535
§3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)). The same rule applies to a snapshot of
state. If the router, or the script, lists the same routes in a new order each time, the diff reports
changes that never happened.

**Collecting a snapshot.** Nornir runs one task on every router at once and keeps each router's result.
A task that sends `show ip route json`, `show bgp summary json` and the interface list, and saves the parsed answers per router to a file, makes a snapshot.

Two parts of Nornir's results matter here. `result.failed` is true if any host failed, and
`result.failed_hosts` lists them. A snapshot with a router missing is not a snapshot of the network, so the
collection step must fail if any host failed, before any comparing starts.

**Comparing.** Load the two files and compare them router by router, route by route. Then sort every
difference into one of three piles:

1. **Expected:** the change was meant to do this. "r1 has a new route to 10.20.0.0/24." The change
   itself lists these, written down before it is applied. In the labs that list is called expect.
2. **Noise:** values that change on their own and mean nothing: uptimes, message counters, timestamps.
   The comparison leaves those fields out on purpose, by name.
3. **Unexpected:** everything else. Any difference here fails the post-check.

The art is in piles 1 and 2. Ignore too little, and every post-check fails on an uptime, so people learn
to ignore failures. Ignore too much, and the real break falls into "noise". So the ignore list is short,
names fields exactly, and is reviewed like code, and the expected list belongs to the change, not to the
test suite.

```show
title: "A post-check diff, sorted"
text: "CHG-0471 from ntest-check-prepost, run again: every difference diff.py found between the two snapshots, sorted against the change's expect: list."
simplifies: "Route values are shortened (\"ospf … eth2\" keeps the next hops); the lab's snapshot leaves uptimes and counters out, so this diff has no noise pile."
scene: {type: table, from: "ntest-check-prepost, python3 diff.py on CHG-0471's snapshots (Dec 21 run)"}
tables:
  "differences after CHG-0471":
    columns: [router and route, before → after, pile]
    rows: []
simulate:
  - caption: "diff.py compares the two snapshots router by router and prints six differences."
    tables:
      "differences after CHG-0471":
        set:
          - ["r1 172.16.4.0/24", "- → bgp 10.255.0.3", "?"]
          - ["r2 172.16.4.0/24", "- → bgp 10.255.0.3", "?"]
          - ["r3 172.16.4.0/24", "- → connected lan0", "?"]
          - ["r1 10.0.0.4/31", "eth2 + eth3 → eth2", "?"]
          - ["r3 10.0.0.0/31", "eth2 + eth3 → eth2", "?"]
          - ["r3 10.255.0.2/32", "eth3 → eth2 (via r1)", "?"]
  - caption: "The record's expect: lists the camera LAN on all three routers. Those three are expected."
    tables:
      "differences after CHG-0471":
        set:
          - ["r1 172.16.4.0/24", "- → bgp 10.255.0.3", expected]
          - ["r2 172.16.4.0/24", "- → bgp 10.255.0.3", expected]
          - ["r3 172.16.4.0/24", "- → connected lan0", expected]
  - caption: "The other three are in no list: r3 now reaches r2 through r1, and two links lost one of their two equal paths. Unexpected, so test_nothing_unexpected fails on r1 and r3: 2 failed, 4 passed."
    tables:
      "differences after CHG-0471":
        set:
          - ["r1 10.0.0.4/31", "eth2 + eth3 → eth2", UNEXPECTED]
          - ["r3 10.0.0.0/31", "eth2 + eth3 → eth2", UNEXPECTED]
          - ["r3 10.255.0.2/32", "eth3 → eth2 (via r1)", UNEXPECTED]
```

Two more rules make pre and post checks trustworthy:

- Run the **pre-check first**, and stop if it fails. If a session was already down before the change, the
  post-check can't tell whether the change is to blame.
- Take the post snapshot after the network has **settled**.

Settling takes a while: BGP and the Interior Gateway Protocol (IGP) need time to send their updates, so a
snapshot taken at once compares a network still moving. A post-check that waits until the routing answers
stop changing, with a time limit, is better than one fixed pause.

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
file edited.

pytest also lets a `conftest.py` file next to the tests hold fixtures every test file there can use, and a
hook, `pytest_generate_tests`, that sets parameters while pytest collects the tests: a natural place to read
the design once.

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

**The trap: an empty list.** If `load_design()` returns no loopbacks (a wrong NetBox filter, an empty
design file), pytest makes zero loopback tests, and zero tests can't fail. pytest's documentation says a
test given an empty parameter list is skipped. A run where every test was skipped, or none was collected,
can look green to a person skimming it. A bad token is the loud case: measured, NetBox answers 403,
pynetbox raises an error, and pytest stops before running anything, with exit status 4.

So the generated suite always starts with one plain test of its own input: "the design has the routers we
expect, and none of them is missing a loopback". If the source of truth goes quiet, that test fails.

```show
title: "From the source of truth to tests"
text: "The primer's conftest.py, run for real against ntest-check-intent's NetBox: the loopbacks come from the design, plus one test of the design itself."
simplifies: "Loopback tests only, and a throwaway folder primer/; the traceback of the last step is cut to its first and last lines."
scene: {type: terminal, host: "root@ctl: /root/ntest", prompt: "#", from: "ntest-check-intent throwaway: pytest and pynetbox on the ntest image (Dec 21)"}
simulate:
  - caption: "While pytest collects, the hook reads NetBox and gets three loopbacks: one test per loopback, plus the input test."
    run:
      cmd: pytest --collect-only -q primer
      out: |
        primer/test_design.py::test_design_has_routers
        primer/test_design.py::test_r1_has_loopback[10.255.0.1/32]
        primer/test_design.py::test_r1_has_loopback[10.255.0.2/32]
        primer/test_design.py::test_r1_has_loopback[10.255.0.3/32]

        4 tests collected in 0.11s
      hl: {"4 tests collected": ok}
  - caption: "Run, they pass: the design has routers, and r1 has a route to each loopback."
    run:
      cmd: pytest -q primer
      out: 4 passed in 0.98s
      hl: {"4 passed": ok}
  - caption: "A wrong filter (status offline instead of active) gives an empty design. Zero loopback tests are made, and pytest skips the function. The input test is what fails."
    run:
      cmd: DESIGN_STATUS=offline pytest -q -rs primer
      out: |
        E       AssertionError: the design has no routers: is the source of truth answering?
        SKIPPED [1] primer/test_design.py: got empty parameter set ['loopback'], function …
        1 failed, 1 skipped in 0.13s
      hl: {"1 failed, 1 skipped": bad, "got empty parameter set": warn}
  - caption: "A revoked token is louder: NetBox answers 403, pynetbox raises, and pytest can't even load conftest.py. It exits 4, a usage error, with no tests run."
    run:
      cmd: 'NETBOX_TOKEN=… pytest -q primer; echo "exit status: $?"'
      out: |
        ImportError while loading conftest '/root/ntest/primer/conftest.py'.
        E   pynetbox.core.query.RequestError: The request failed with code 403 Forbidden: …
        exit status: 4
      hl: {"403 Forbidden": bad, "exit status: 4": bad}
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

Pre and post checks catch a bad change after it has hit the network. Better to catch it before. A **twin**
is a copy of the network where the change can break things first.

The labs build it from the source of truth: the same design that generates the tests renders a containerlab
topology file (nodes and links, in YAML) and each router's starting configuration, and the twin starts
beside the real routers in the same lab. Apply the change to the twin, run the whole suite there, and only a
green twin lets the change go on.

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
- **The neighbors you don't own.** A provider's routers, a customer's firewall: they aren't in your
  source of truth, so they aren't in the twin, except as a stand-in.
- **A different software version.** The twin is only as close as its software. In these labs the twin
  runs the same FRR image as the routers it copies, which is the best case.

**What the word promises.** The draft also explains what "digital twin" means in its strict sense: data flows between the real thing and the copy in
both directions, and changes in one show up in the other by themselves. A copy that is synchronized by
hand has humbler names, "digital model" or "digital shadow" ([draft,
§3.1](https://datatracker.ietf.org/doc/html/draft-irtf-nmrg-network-digital-twin-arch-13#section-3.1)).
By that yardstick, the labs' twin is closer to a digital model: it matches production because the same
tool loaded it from the same records, and only for as long as someone keeps doing so.

<details class="deeper"><summary>Going deeper: where the idea of a twin came from</summary>

The Internet-Draft on network twins traces the idea to the Apollo space program, where a replica of the
spacecraft was kept on Earth to mirror the condition of the one in flight ([draft,
§3.1](https://datatracker.ietf.org/doc/html/draft-irtf-nmrg-network-digital-twin-arch-13#section-3.1)).

</details>

**Why run real router software in the copy?** Microsoft faced that question for its cloud network.
Its answer, presented in 2017, was CrystalNet, an emulator that runs the network devices' own software
in containers and virtual machines, wired like production and loaded with its
configurations. Its paper (Liu et al., 2017) names buggy device software and human errors among the causes
of outages. The aim was to find such problems by validating "on an identical copy of the network" first.

Because a full copy of a huge network costs a lot, CrystalNet also works out a boundary, so that only part
of the network has to be emulated ([Microsoft Research, "Eliminating network
downtime"](https://www.microsoft.com/en-us/research/blog/eliminating-network-downtime/); [CrystalNet paper
page](https://www.microsoft.com/en-us/research/?p=435777)).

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

The order is a trade. Each step to the right is closer to the real network, and slower and more costly to
run. Running the cheap steps first means the expensive ones are spent only on changes that already pass
everything a file can tell you.

Every arrow is a gate, and every gate reads an exit status: pytest's 0 lets the change on, anything else
stops it. Continuous Integration (CI) servers also read a machine report of each test, and pytest writes one
with `--junit-xml=<file>`, which its documentation describes as result files that "Jenkins or other
Continuous integration servers" can read.

A failure at the post-check is the one that has already touched the network, which is why it leads straight
to a rollback, and why everything before it tries to make it rare. `cicd-rollback` builds that step; this
module fills in the tests.

The "junit" in that option comes from JUnit, a testing framework for Java. What matters here is that a
pipeline can show a network test's result in the same way as a software test's, because both arrive in the
same kind of report.

```show
title: "One change through the gates"
text: "The module's own example, CHG-0475 from ntest-check-twin: two tries of one change against the gates, cheapest first."
simplifies: "The lab runs these steps by hand, not in a pipeline; review and approval are left out, and the pre-check is the snapshot taken before the deploy."
scene:
  type: lanes
  lanes: [{try1: "try 1: one end"}, {try2: "try 2: both ends"}]
  slots: [{twin: "twin: suite"}, {pre: "prod: pre-check"}, {apply: "prod: apply"}, {post: "prod: post-check"}]
  from: "ntest-check-twin, Tasks 2 and 3, README run"
simulate:
  - caption: "Try 1 authenticates OSPF on r3's end of the radio link only. It goes to the twin first, and the suite fails: 2 failed, 19 passed. pytest exits 1."
    pins: {now: twin}
    mark: {try1.twin: {text: "2 failed: exit 1", tone: bad}}
  - caption: "The gate reads the 1 and stops the change. No snapshot, no deploy: production never runs the one-ended version."
    mark: {try1.pre: {text: not run, tone: muted}, try1.apply: {text: not run, tone: muted}, try1.post: {text: not run, tone: muted}}
  - caption: "Try 2 adds r1's end to the record. On the twin all 21 intents pass, so production may have it."
    pins: {now: twin}
    mark: {try2.twin: {text: "21 passed", tone: ok}}
  - caption: "On production: a snapshot first, then the deploy loads r1 and r3 only (r2: unchanged)."
    pins: {now: apply}
    mark: {try2.pre: {text: snapshot taken, tone: info}, try2.apply: {text: "r1, r3: loaded", tone: ok}}
  - caption: "The post-check: the pre/post suite finds no change at all (6 passed, as expect: [] promised) and the intent suite is green (21 passed). The change is done."
    pins: {now: post}
    mark: {try2.post: {text: "6 + 21 passed", tone: ok}}
```

```quiz
question: "Why does a failure at the post-check lead straight to a rollback, when a failure earlier only stops the change?"
choices:
  - text: "The post-check is the only gate after the change has already touched the network"
    correct: true
    why: "Every earlier gate runs before the apply. That is why the pipeline puts the cheaper tests first: to make a post-check failure rare."
  - text: "The post-check is the cheapest test, so it runs most often"
    why: "The order is cheapest first: lint and unit tests on the controller, then the twin. The post-check comes last, on the real network."
  - text: "The gate reads the post-check's text report, and only that report can trigger a rollback"
    why: "Every gate reads an exit status: pytest's 0 lets the change on, anything else stops it. The file --junit-xml writes is a machine report for Continuous Integration (CI) servers."
```

## Testing the tests

In 1969 the Dutch computer scientist Edsger Dijkstra put the limit of all testing in one line: "Program
testing can be used to show the presence of bugs, but never to show their absence!" ([Dijkstra,
1969](https://www.cs.utexas.edu/~EWD/transcriptions/EWD02xx/EWD249/EWD249.html)). A green suite means only
that it found none of the faults it looks for. So the useful question about a suite is which faults it would
notice.

A test that can't fail is worse than no test, because it looks like protection. A typo in a field name,
a check against the wrong router, an empty parameter list: each makes a test that passes on a broken
network. The cure is the rule PYITE's own lab checks follow: **every test must fail on a network that
has the fault it is for, and pass after the fix**. When you write a test, break the thing on purpose (on
the twin), see the test go red, then fix it and see it go green. Only then does green mean something.

The same rule closes the loop after an incident. When a change passes every test and still breaks
something, the first job after restoring service is to write the test that would have caught it, prove
it fails on the broken state, and add it to the suite. `ntest-troubleshooting` is that job.

Fowler gives the same advice for software, and adds a step: when a test of the whole system finds a bug,
first repeat the bug in a unit test, so that the small, fast test "ensures the bug stays dead" ([Fowler,
"Test Pyramid"](https://martinfowler.com/bliki/TestPyramid.html)). For a network, ask the same after
every failed post-check. Could a check on the rendered configuration, or on the twin, have caught this
earlier?

Software engineers have a method for finding tests that can't fail, **mutation testing**: make a small
deliberate change to the program, run the tests, and see whether any fails. A change that no test notices
marks a hole in the suite. Wikipedia notes that its expense reduced its practical use ([Wikipedia, "Mutation
testing"](https://en.wikipedia.org/wiki/Mutation_testing)).

A twin lets you do the same to a network by hand: shut one interface, or remove one line of a filter, and
see which test goes red.

<details class="deeper"><summary>Going deeper: where mutation testing came from</summary>

Richard DeMillo, Richard Lipton and Fred Sayward published the method in 1978 ("Hints on test data
selection: Help for the practicing programmer", IEEE Computer) ([Wikipedia, "Mutation
testing"](https://en.wikipedia.org/wiki/Mutation_testing)).

</details>

The check itself can also be what is broken. On 4 October 2021, a command issued during routine
maintenance took down all the connections in Facebook's backbone network. The company had a tool that
audits such commands to prevent exactly this kind of mistake, "but a bug in that audit tool prevented it
from properly stopping the command" ([Meta,
2021](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/)). The gate existed, and
it was open.

pytest has a tool for a known gap you can't fix today: `@pytest.mark.xfail` marks a test as expected to
fail. With `strict=True`, pytest fails the run when such a test unexpectedly passes, so the
day the gap is fixed, someone has to notice and remove the mark.

```show
title: "Green means something only if it can go red"
text: "The intent suite from ntest-check-intent and ntest-troubleshooting, run on three states of the network."
simplifies: "Three real runs from two labs, reduced to their summary lines."
scene: {type: table, from: "ntest-check-intent and ntest-troubleshooting runs (pytest summaries in each lab)"}
tables:
  runs:
    columns: [network, tests, result]
    rows:
      - [healthy, "21", 21 passed]
      - [r2–r3 cable down, "21", "?"]
      - [after CHG-0480, "?", "?"]
simulate:
  - caption: "On the healthy network the suite generated from the source of truth runs 21 tests, and all pass."
    mark: {runs: {healthy: ok}}
  - caption: "Break the r2–r3 cable on purpose: 3 tests fail, and they name the cable. Every ping still passes, because the triangle routes around it. The test can go red, so its green is worth something."
    tables: {runs: {set: [[r2–r3 cable down, "21", "3 failed, 18 passed"]]}}
    mark: {runs: {r2–r3 cable down: {result: bad}}}
  - caption: "In the troubleshooting lab a change leaves part of the network out of the generated intents. The suite runs 7 tests and all pass: green, and blind to what it no longer tests."
    tables: {runs: {set: [[after CHG-0480, "7", 7 passed]]}}
    mark: {runs: {after CHG-0480: {tests: warn, result: warn}}}
```

```quiz
question: "Your new test passes on the first run. What should you do before trusting it?"
choices:
  - text: "Break the thing it checks on the twin, see it fail, then fix it and see it pass"
    correct: true
    why: "A test that can't fail looks like protection and gives none; seeing it go red on the fault it is for proves it can."
  - text: "Run it twice more to make sure it keeps passing"
    why: "A test that can't fail passes every time; repeating it proves nothing."
  - text: "Mark it xfail until the next change"
    why: "xfail is for a known gap you can't fix today, not for a new test you haven't checked."
```

## Summary

- A router that accepts a configuration tells you the configuration is valid. It says nothing about whether
  the network still does its job.
- Unit tests check the code and data with no network, and integration tests ask running routers. Pre-checks
  and post-checks are integration tests run just before and just after a change.
- pytest runs Python functions whose names start with "test" and reports each plain assert that is false. Its
  exit status, not its text, is what a pipeline's gate reads.
- A config test checks what was typed, and an intent test checks the outcome the network exists for. Only the
  intent test catches a session that is configured and down, and it survives a redesign.
- A snapshot diff finds what nobody thought to ask about. Every difference is expected, noise or unexpected,
  and anything unexpected fails the post-check.
- Tests generated from the source of truth grow with the design. An empty design makes zero tests, so the
  suite starts with a test of its own input.
- A twin proves that the design, with this change, works on this software. It can't prove that the real
  network matches the design, or anything about hardware, load or timing.
- Trust a test only after you have seen it fail on a network with the fault it is for, and pass after the fix.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Assertion | the line in a test that states what must be true | Concepts for this lesson |
| Unit test | a test of one piece on its own, with no network at all | Kinds of test, from fast to real |
| Integration test | a test of the pieces together, against routers that run | Kinds of test, from fast to real |
| Pre-check and post-check | tests run just before a change and just after it, on the network being changed | Kinds of test, from fast to real |
| Fixture | something a test needs, prepared for it and passed in by name | pytest: tests as Python functions |
| Parametrize | running one test function once for each item of a list, each as its own test | pytest: tests as Python functions |
| Exit status | the number pytest ends with: 0 when every test passed, 1 when some failed | pytest: tests as Python functions |
| Intent test | a test of the outcome the network exists for, not of the lines typed to get it | Config tests and intent tests |
| Snapshot | a saved copy of the network's state at one moment | Snapshots and diffs: pre-checks and post-checks |
| Ignore list | the short, exact list of fields a comparison leaves out because they change on their own | Snapshots and diffs: pre-checks and post-checks |
| Twin | a copy of the network, started from the source of truth, where a change can break things first | A twin, and what it can't prove |
| Gate | a point in a pipeline that a change passes only if the tests there pass | Where tests sit in a pipeline |

## Check your understanding

1. A change is applied with no errors. Name two things that fact does not tell you.

   <details class="deeper"><summary>Answer</summary>

   That the network still does its job (every loopback reachable, every session up), and that the change
   did nothing besides what it was for. A router accepting a configuration checks only that it is valid.

   </details>

2. Write one config test and one intent test for "r2 and r3 are BGP neighbors". Which one survives a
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

   That the real network matches the design (drift), anything about hardware, behavior under real load
   and timing, and the behavior of neighbors outside your source of truth. Any three.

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

- Amazon Web Services, ["Summary of the Amazon S3 Service Disruption in the Northern Virginia (US-EAST-1) Region"](https://aws.amazon.com/message/41926/), 2017: 28 February 2017 from 9:37 AM PST; an established playbook, one input entered incorrectly, a larger set of servers removed; index and placement subsystems fully restarted; the tool changed to remove capacity more slowly with safeguards against going below minimum capacity, other tools audited (why a change needs a test).
- [pytest: How to write and report assertions](https://docs.pytest.org/en/8.3.x/how-to/assert.html): plain `assert`; the values of subexpressions in a failure; the message after the comma; dictionaries compared by their differing entries (pytest).
- [pytest: Fixtures](https://docs.pytest.org/en/8.3.x/how-to/fixtures.html): tests request fixtures by argument name; scopes `function` (default) to `session`; `yield` fixtures for teardown (pytest).
- [pytest: Fixtures reference](https://docs.pytest.org/en/8.3.x/reference/fixtures.html): "Fixtures defined in a `conftest.py` can be used by any test in that package without needing to import them" (tests generated from the source of truth).
- [pytest: How to parametrize](https://docs.pytest.org/en/8.3.x/how-to/parametrize.html): `@pytest.mark.parametrize`, test ids in brackets, `pytest_generate_tests` and `metafunc.parametrize`, an empty parameter list skipped (pytest; tests generated from the source of truth).
- [pytest: Good integration practices](https://docs.pytest.org/en/8.3.x/explanation/goodpractices.html): test discovery by `test_*.py` files and `test`-prefixed functions (pytest).
- [pytest: Exit codes](https://docs.pytest.org/en/8.3.x/reference/exit-codes.html): 0 all passed, 1 some failed, 5 no tests collected (pytest, pipeline).
- [pytest: Managing output](https://docs.pytest.org/en/8.3.x/how-to/output.html): `-v`, the short summary, `--junit-xml` result files for CI servers (pytest, pipeline).
- [pytest: Skip and xfail](https://docs.pytest.org/en/8.3.x/how-to/skipping.html): `xfail`, an unexpected pass, `strict=True` (testing the tests).
- [pytest: History](https://docs.pytest.org/en/stable/history.html): origins in PyPy, Holger Krekel's June 2003 refactoring, the 2004 "std" notes quoted, py.test, pytest 2.0.0 in November 2010 (Introduction).
- [pytest: About fixtures](https://docs.pytest.org/en/stable/explanation/fixtures.html): "Improvements over xUnit-style setup/teardown functions" (pytest, Going deeper).
- Benjamin Peterson, ["Behind the scenes of py.test's new assertion rewriting"](http://pybites.blogspot.com/2011/07/behind-scenes-of-pytests-new-assertion.html), Python bytes, 9 July 2011: the old method ran a failed assert twice, the new one rewrites the test module (pytest, Going deeper).
- Martin Fowler, ["Test Pyramid"](https://martinfowler.com/bliki/TestPyramid.html), 1 May 2012: the pyramid's shape and reasons, its history (Mike Cohn, Lisa Crispin), its exception, repeating a bug in a unit test (kinds of test and its Going deeper, testing the tests).
- Martin Fowler, ["Xunit"](https://martinfowler.com/bliki/Xunit.html), 17 January 2006: JUnit's origin, Kent Beck and Erich Gamma (Introduction).
- Edsger W. Dijkstra, ["Notes on Structured Programming"](https://www.cs.utexas.edu/~EWD/transcriptions/EWD02xx/EWD249/EWD249.html), Technological University Eindhoven, August 1969, second edition April 1970: testing shows the presence of bugs, never their absence (testing the tests).
- [Wikipedia: Mutation testing](https://en.wikipedia.org/wiki/Mutation_testing): small deliberate changes to test a suite, the 1978 paper by DeMillo, Lipton and Sayward (IEEE Computer 11(4), [DOI](https://doi.org/10.1109/C-M.1978.218136)), the expense (testing the tests and its Going deeper).
- Meta, ["More details about the October 4 outage"](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/), 5 October 2021: the maintenance command, the backbone, the bug in the audit tool (testing the tests).
- [RFC 3535: Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html#section-3), §3, operator requirements 8 and 10: consistency checks over time and between the ends of a link; text tools such as diff (Introduction, snapshots).
- Hongqiang Harry Liu and eight co-authors, [CrystalNet: Faithfully Emulating Large Production Networks](https://www.microsoft.com/en-us/research/?p=435777), ACM Symposium on Operating Systems Principles 2017, abstract on the Microsoft Research page: real device software in containers and virtual machines, production configurations, emulation boundaries, causes of outages (a twin).
- Microsoft Research, ["Eliminating network downtime"](https://www.microsoft.com/en-us/research/blog/eliminating-network-downtime/), 31 October 2017: CrystalNet, an emulator running real device software; validating on an identical copy; automatic boundaries (Introduction, a twin).
- [Nornir tutorial: Failed tasks](https://nornir.readthedocs.io/en/latest/tutorial/failed_tasks.html): `result.failed`, `result.failed_hosts`, failed hosts skipped by later tasks (snapshots).
- [Nornir tutorial: Processing results](https://nornir.readthedocs.io/en/latest/tutorial/task_results.html): aggregated results per host, `changed` and `failed` (snapshots).
- [RFC 9315: Intent-Based Networking, Concepts and Definitions](https://www.rfc-editor.org/rfc/rfc9315.html) (IRTF, Informational, October 2022): §2 the definition of intent; why it was written and the term's origin in autonomic networks (abstract, §3.1); §5.2 intent assurance; §3.1 "Configure a given interface with an IP address" as configuration, not intent (config tests and intent tests and its Going deeper).
- [Internet-Draft: Network Digital Twin, Concepts and Reference Architecture](https://datatracker.ietf.org/doc/html/draft-irtf-nmrg-network-digital-twin-arch) (draft-irtf-nmrg-network-digital-twin-arch-13, work in progress): §1 a sandbox "without affecting end-users"; §3.1 the Apollo replica, digital twin against digital model and digital shadow; §6 keeping a twin in sync "is challenging", resource cost of cloning a large network (a twin and its Going deeper).
- Matt Brown, Ari Fogel, Daniel Halperin, Victor Heorhiadi, Ratul Mahajan and Todd Millstein, [Lessons from the evolution of the Batfish configuration analysis tool](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf), ACM SIGCOMM 2023 ([DOI](https://doi.org/10.1145/3603269.3604866)): a research prototype turned into a tool used at large companies (Introduction).
- [containerlab: Topology definition](https://containerlab.dev/manual/topo-def-file/): a topology as a `*.clab.yml` YAML file of nodes and links (a twin).
- [NetBox documentation: REST API Overview](https://netboxlabs.com/docs/netbox/integrations/rest-api/) and [pynetbox](https://github.com/netbox-community/pynetbox): reading the design through the API (tests generated from the source of truth).
- [FRR documentation: Filtering](https://docs.frrouting.org/en/latest/filter.html): a defined prefix list with no matching entry, "default deny is applied" (why a change needs a test).
- FRR's JSON output of `show bgp summary json` and `show ip route json`, as read in `py-net-ssh` (snapshots).
