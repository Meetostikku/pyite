# requests: srl1's JSON-RPC API over HTTP

## Introduction

**What this lab is about.** Netmiko logs in to a router's terminal, types a command and waits for the
prompt, just as a person would. That works, but a terminal is built for people. Many routers also offer
an application programming interface (API) built for programs: a request goes in as data, an answer comes
back as data, with no prompt to wait for. srl1, the SR Linux router, offers one that takes JavaScript
Object Notation (JSON) over the Hypertext Transfer Protocol (HTTP), the JSON Remote Procedure Call
(JSON-RPC) interface. In this lab you call it with requests, a Python HTTP library, and make the script
fail well when a call goes wrong.

**The story so far.** `py-primer` tells how operators asked for interfaces a program can use instead
of the command line. This lab's own story is the two conventions srl1's API stands on.

**Where HTTP came from.** HTTP is older than most of the tools that use it. Request for Comments (RFC) 9110 traces it back to 1990, when it began on the World Wide Web as a trivial mechanism with a single method, GET, to fetch a hypertext document by its path. As the Web grew, HTTP was extended to wrap requests and responses in messages, to carry any data format, and requests passed through intermediaries. HTTP/1.1 was introduced in 1995, published on the Standards Track in 1997 and revised in 1999 and 2014 ([RFC 9110 §1.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-1.2)). RFC 9110 itself, from June 2022, is edited by R. Fielding, M. Nottingham and J. Reschke.

**Where JSON-RPC came from.** The JSON-RPC 2.0 specification dates itself 2010-03-26, based on a 2009-05-24 version and updated 2013-01-04, by the JSON-RPC Working Group ([JSON-RPC 2.0 specification](https://www.jsonrpc.org/specification)).

**Where this lab fits.** This is the third lab of the "Python for network automation" series in the
`auto-python` module, after `py-net-ssh`. `py-net-scale` comes next and runs one task on every router
at once, and `py-net-netconf` changes srl1's configuration through another interface built for
programs. The paths this lab asks for follow SR Linux's data model, which `auto-yang` teaches.

## Before you start

- `py-net-ssh`: Netmiko over Secure Shell (SSH), `json.loads()`, comparing state with routers.json, exit statuses.
- `auto-yang` explains SR Linux's YANG (Yet Another Next Generation) data model, which the paths in this lab follow. This lab explains the little it needs.

As in the last lab, a Border Gateway Protocol (BGP) session is the connection between two neighboring routers, and established means it is up.

## Scenario

Netmiko worked because FRR prints JavaScript Object Notation (JSON) when asked. But it still typed commands into a terminal and waited for a prompt. srl1, the SR Linux router, offers something built for programs: an application programming interface (API) that takes a request as JSON over the Hypertext Transfer Protocol (HTTP) and answers in JSON. No prompt, no terminal. In this lab you call it with `requests`, a Python HTTP library, and make the script fail well when the call goes wrong.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux with Python 3.13 and requests 2.32 | the controller | `eth1` `192.168.0.10/24` |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001 | router | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router; JSON Remote Procedure Call (JSON-RPC) API over HTTP | `e1-1` `192.168.0.3/24` |

srl1 runs the Border Gateway Protocol (BGP) with r2 (`10.0.2.0/31`, srl1 is `.1`) and r1 (`10.0.3.0/31`, srl1 is `.1`). Its login, `admin`, is containerlab's default SR Linux account; the test password is in `/root/py/secrets.json`. `192.168.0.4` is r4's planned address: nothing answers there yet.

## Concepts for this lab

### HTTP: a request and a response

HTTP is how a browser fetches a web page, and how most APIs work: the client sends a **request**, the server sends back one **response** (Request for Comments (RFC) 9110). A request has a **method** (`GET` to read, `POST` to send data), a **URL**, Uniform Resource Locator (which server, which path), **headers** (extra facts, such as who is asking) and an optional **body**. A response has a **status code**, headers and a body.

| Status | Class | In this lab |
|---|---|---|
| `200 OK` | 2xx: success | the request worked |
| `401 Unauthorized` | 4xx: the client's fault | the login was refused |
| `404 Not Found` | 4xx | no such path on the server |
| `500 Internal Server Error` | 5xx: the server's fault | the server failed while answering |

Why group the codes by their first digit? Because "HTTP status codes are extensible": new ones get registered, and a client can't know them all. So RFC 9110 asks a client to understand only the class, and to treat a code it doesn't know like the x00 code of that class. Its example: an unknown 471 starts with 4, so the client treats it as 400 Bad Request ([RFC 9110 §15](https://www.rfc-editor.org/rfc/rfc9110.html#section-15)). A script that tests for the 4xx range keeps working when a server sends a newer, more specific code.

The status says whether the HTTP exchange worked. It does not always say whether your question made sense: that is up to the API in the body, as Part 3 shows.

APIs such as srl1's reuse what HTTP already gives them: an address for each service, headers for login, status codes for the exchange.

<details class="deeper"><summary>Going deeper: safe methods, and why every JSON-RPC call is a POST</summary>

HTTP sorts its methods by what they promise. A method is **safe** if its meaning is essentially read-only, as GET is, and **idempotent** if sending the same request several times has the same intended effect on the server as sending it once; PUT, DELETE and the safe methods are idempotent ([RFC 9110 §9.2.1 and §9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.1)). POST is neither: it asks the target to process the enclosed body according to the target's own rules ([RFC 9110 §9.3.3](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.3.3)).

Why sort them at all? For the moment a connection breaks before the reply arrives. The client can't tell whether the request was carried out. RFC 9110 explains that an idempotent request can then simply be sent again, because repeating it has the same intended effect, and that a client should not automatically retry a non-idempotent one unless it knows the request is idempotent all the same ([RFC 9110 §9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2)).

JSON-RPC puts the method name in the body, so HTTP sees only a POST to /jsonrpc, whether the body asks for a get or a set. Only you know which of your calls are safe to repeat. requests doesn't retry failed connections by default, and its documentation shows that retrying a POST has to be allowed explicitly ([requests, Advanced Usage, "Example: Automatic Retries"](https://requests.readthedocs.io/en/latest/user/advanced/#example-automatic-retries)). Before you add retries to an API script, ask what happens if a set arrives twice.

</details>

### JSON-RPC: a function call in a JSON body

JSON-RPC 2.0 is a tiny convention for calling a function on another machine (JSON-RPC 2.0 specification). The request body names the method and its parameters; the reply carries either a `result` or an `error`, never both:

| Member | Request | Reply |
|---|---|---|
| `jsonrpc` | always `"2.0"` | always `"2.0"` |
| `id` | a number you choose | the same number, so you can pair replies with requests |
| `method` | the function: SR Linux has `get`, `set`, `validate` and `cli` | — |
| `params` | its arguments | — |
| `result` / `error` | — | the answer, or `{"code": …, "message": …}` |

The specification is small and says so: "It is designed to be simple!" It calls JSON-RPC a stateless, light-weight remote procedure call (RPC) protocol that is transport agnostic: the same messages work inside one process, over sockets or over HTTP ([JSON-RPC 2.0 specification, §1](https://www.jsonrpc.org/specification)).

So its errors live in the reply body, defined by the spec itself, whatever carries the message. It reserves a few codes for problems with the call itself: -32700 parse error, -32600 invalid request, -32601 method not found, -32602 invalid params and -32603 internal error (§5.1).

The id has one job: the server repeats it, and the spec says it is used "to correlate the context between the two objects", the request and its reply (§4). Nokia's page adds why that matters: when a client has several requests running at once, the id tells it which reply is which (Nokia, "JSON interface"). A request without an id is a **notification**, and the server must not reply to it at all (§4.1). The "jsonrpc" member lets a receiver tell the versions apart, because 2.0 messages always carry it with the value "2.0" and 1.0 messages don't (§3).

SR Linux's `get` takes a list of `commands`, each a **path** into its configuration and state tree and a **datastore**: `state` for what the router is doing now, `running` for its active configuration, `candidate` for changes not yet committed (Nokia, "JSON interface"). A path names nodes from the top, with keys in brackets: `/interface[name=ethernet-1/2]/oper-state`. A `*` as the key matches every entry of a list.

srl1 answers JSON-RPC at `http://192.168.0.3/jsonrpc`, set up by `system json-rpc-server` in its configuration.

### requests

`requests.post(url, json=…, auth=(user, password), timeout=5)` sends a `POST` (requests documentation, "Quickstart"):

| Argument | What it does |
|---|---|
| `json=request` | turns the dictionary into JSON and sends it as the body, with the header `Content-Type: application/json` |
| `auth=(user, password)` | HTTP basic authentication: the header `Authorization: Basic …` carries the user and password, encoded in Base64, which anyone can decode (RFC 7617) |
| `timeout=5` | gives up after 5 seconds without an answer. Without it, requests waits forever |

The call returns a **response object**: `reply.status_code` is the number, `reply.reason` its words, and `reply.json()` decodes the JSON body into Python values.

requests describes itself as "an elegant and simple HTTP library for Python, built for human beings" ([requests documentation](https://requests.readthedocs.io/en/latest/user/advanced/)). One of its defaults matters to every script that talks to routers: without a timeout, requests waits as long as it takes.

<details class="deeper"><summary>Going deeper: what timeout=5 really limits</summary>

The requests documentation is blunt: "By default, requests do not time out unless a timeout value is set explicitly", and without one "your code may hang for minutes or more". One number sets two separate limits ([requests, Advanced Usage, "Timeouts"](https://requests.readthedocs.io/en/latest/user/advanced/#timeouts)):

- The **connect** timeout is how long to wait for the Transmission Control Protocol (TCP) connection to the server. The documentation advises a value slightly larger than a multiple of 3, the default TCP packet retransmission window.
- The **read** timeout starts once the request is sent. It is the time to wait *between* bytes from the server, which in almost every case means the wait for the first byte.

A tuple, such as (3.05, 27), sets the two separately. Neither is a limit on the whole call: a server that trickles one byte every four seconds never trips a 5-second read timeout. And the connect timeout applies to each address the name resolves to, so an unresponsive host with both an Internet Protocol version 4 (IPv4) and a version 6 (IPv6) address takes twice as long to fail.

</details>

## Part 1 — One request, one answer

### The idea

Start with a question whose answer you can check by eye: which software does srl1 run? It needs one path, one datastore and the login.

```show
title: HTTP between ctl and srl1
text: "Run python3 srl_version.py while this card is live: each dot is a TCP segment of the request or the response."
live:
  link: ctl:eth1
  filter: HTTP
```

```show
title: "A JSON-RPC get, step by step"
text: "What requests sends to srl1 for srl_version.py, and what comes back: one HTTP request, one reply, then the connection closes."
simplifies: "The TCP handshake and the Date and User-Agent headers are left out; the Basic login is shown as … because it is the password in Base64. Headers and bodies are from http.client's debug output of one run."
scene:
  type: ladder
  parties: [{ctl: "ctl · requests"}, {srl1: "srl1 · JSON-RPC :80"}]
  from: "py-net-api, srl_version.py (requests 2.32.3) with http.client debug output, SR Linux 25.10"
simulate:
  - caption: "requests opens a TCP connection to port 80 on 192.168.0.3."
    send: [{from: ctl, to: srl1, label: "TCP connect :80"}]
  - caption: "It sends one POST to /jsonrpc. The headers say the body is JSON and carry the login; the body is the call: method get, one path, from the state datastore."
    send:
      - from: ctl
        to: srl1
        label: "POST /jsonrpc"
        pdu: {proto: HTTP POST, Path: /jsonrpc, Content-Type: application/json, Content-Length: "133", Authorization: "Basic …", method: get, path: /system/information/version, datastore: state}
        tag: [method, datastore]
  - caption: "srl1 checks the login, reads the value from its state and answers 200 OK. The body is JSON, gzip-compressed on the wire, with a result list and the request's id."
    send:
      - from: srl1
        to: ctl
        label: "200 OK, result"
        pdu: {proto: HTTP response, Status: 200 OK, Server: gunicorn, Content-Type: application/json, Content-Encoding: gzip, result: "[\"v25.10.1-399-g90c1dbe35ef\"]", id: "1"}
        tag: [Status, result]
  - caption: "srl1's reply says Connection: close, so the connection ends. reply.json() turns the body into a dictionary, and the script prints the first item of result."
    send: [{from: srl1, to: ctl, label: "close"}]
    mark: {ctl: "HTTP status 200"}
```

**Predict.** `"commands"` is a list. If you sent two paths in it, how many items would `result` hold, and in what order?

**Task 1.** Write `/root/py/api/srl_version.py` and run it:

```bash on:ctl
cd /root/py/api
cat > srl_version.py <<'EOF'
# srl_version.py: ask srl1's JSON-RPC API which software version it runs
import json
import requests

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

request = {
    "jsonrpc": "2.0",
    "id": 1,
    "method": "get",
    "params": {"commands": [{"path": "/system/information/version", "datastore": "state"}]},
}
reply = requests.post("http://192.168.0.3/jsonrpc", json=request,
                      auth=(login["username"], login["password"]), timeout=5)
print("HTTP status", reply.status_code)
answer = reply.json()
print("srl1 runs", answer["result"][0])
EOF
python3 srl_version.py
```

| Line | What it does |
|---|---|
| `request = {…}` | the JSON-RPC request as a Python dictionary, nested over several lines: inside brackets a line may continue |
| `requests.post(…)` | sends it, waits at most 5 seconds and returns the response |
| `reply.status_code` | the HTTP status as a number |
| `answer["result"][0]` | `result` is a list with one answer per command; this request had one |

### What happened

```text
HTTP status 200
srl1 runs v25.10.1-399-g90c1dbe35ef
```

The version string came straight from srl1's state, as data: nothing was typed into a command-line interface (CLI) and nothing was cut out of a table. The Predict: `result` holds one item per command, in the order you sent them, so a script can ask several questions in one round trip.

Compare it with `show version` over SSH in the last lab. Both read the same fact. The API needs no prompt detection, no paging and no `vtysh -c` quoting, and its answer has the same shape on every SR Linux release that keeps the same model path.

```quiz
question: "srl_version.py printed HTTP status 200. What does that prove?"
choices:
  - text: "That srl1 received the request, accepted the login and sent a response; whether the JSON-RPC call itself succeeded is in the body"
    correct: true
    why: "The status covers the HTTP exchange. JSON-RPC reports its own errors inside a 200 response, as Part 3 shows."
  - text: "That the version is correct"
    why: "It shows the exchange worked; the value is whatever srl1 reports."
  - text: "Nothing, because HTTP always answers 200"
    why: "A wrong password gives 401 and a wrong URL 404: the status does carry meaning."
```

## Part 2 — Reading state with a path

### The idea

The version is one value. BGP sessions are a list: one entry per neighbor. A `*` key in the path asks for every entry at once, and the reply mirrors the router's data tree, so the script walks it the way you walked routers.json.

The path, piece by piece:

| Piece | Means |
|---|---|
| `/network-instance[name=default]` | the default routing table (SR Linux's name for a virtual routing instance) |
| `/protocols/bgp` | its BGP configuration and state |
| `/neighbor[peer-address=*]` | every neighbor, whatever its address |

The reply for this path is a dictionary with a key `neighbor` that holds a list; each item is one neighbor with fields such as `peer-address`, `peer-as` and `session-state`, named as in SR Linux's YANG model.

```show
title: "One path, every neighbor"
text: Step through srl_bgp.py's get with a * key.
simplifies: "The TCP and HTTP details are left out; the reply is trimmed to the three fields the script prints."
tables:
  "result[0][\"neighbor\"]":
    columns: [peer-address, peer-as, session-state]
    rows: []
simulate:
  - caption: "ctl sends one get with the path …/neighbor[peer-address=*] on the state datastore."
    send:
      - path: [ctl, sw1, srl1]
        label: "POST get neighbor[*]"
        color: "#e8590c"
        pdu: {proto: JSON-RPC get, path: "…/bgp/neighbor[peer-address=*]", datastore: state}
        tag: [datastore]
  - caption: "srl1 matches the * against every neighbor in its BGP state and puts them all in one list."
    send: [{path: [srl1, sw1, ctl], label: "200 OK, 2 neighbors", color: "#c2255c"}]
    tables: {"result[0][\"neighbor\"]": {set: [["10.0.2.0", "65002", established], ["10.0.3.0", "65001", established]]}}
  - caption: "The for loop walks the list: one printed line per neighbor, however many there are."
```

**Predict.** srl1's state uses `established` in lower case, FRR's JSON `Established`. If a script for both compared states with `==`, what would go wrong?

**Task 2.** Write `/root/py/api/srl_bgp.py`, which prints one line per BGP session of srl1:

```bash on:ctl
cd /root/py/api
cat > srl_bgp.py <<'EOF'
# srl_bgp.py: read srl1's BGP sessions over JSON-RPC
import json
import requests

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]
PATH = "/network-instance[name=default]/protocols/bgp/neighbor[peer-address=*]"

request = {"jsonrpc": "2.0", "id": 1, "method": "get",
           "params": {"commands": [{"path": PATH, "datastore": "state"}]}}
reply = requests.post("http://192.168.0.3/jsonrpc", json=request,
                      auth=(login["username"], login["password"]), timeout=5)
state = reply.json()["result"][0]
for n in state["neighbor"]:
    print("srl1", n["peer-address"], "AS" + str(n["peer-as"]), n["session-state"])
EOF
python3 srl_bgp.py
```

| Line | What it does |
|---|---|
| `PATH = "…"` | a name in capitals is a **constant** by convention: set once, never changed |
| `"AS" + str(n["peer-as"])` | `peer-as` is a number; `str()` turns it into text so `+` can join it to `"AS"` |

### What happened

```text
srl1 10.0.2.0 AS65002 established
srl1 10.0.3.0 AS65001 established
```

Both of srl1's sessions are up: to r2 (`10.0.2.0`, AS65002) and to r1 (`10.0.3.0`, AS65001). Check it against the router's own view in **Tests** → *BGP on srl1*: the same two peers, `established`.

The Predict: `"established" == "Established"` is `False`, so a check would call every session down. Compare in one case: `.lower()` both sides, as `py-net-scale` does when it reads FRR and SR Linux in one task.

```quiz
question: "The path ends in neighbor[peer-address=*]. What would neighbor[peer-address=10.0.2.0] return instead?"
choices:
  - text: "Only the session to r2, still inside a neighbor list"
    correct: true
    why: "A key value picks one entry; the reply keeps the same shape, a list, with one item in it."
  - text: "An error, because a path must use *"
    why: "A key value is the normal form; * is the wildcard for every key."
  - text: "Every neighbor whose address starts with 10.0.2"
    why: "A key matches one exact value; there is no prefix matching in a path key."
```

## Part 3 — When the call goes wrong

### The idea

So far everything worked. In real life the password changes, the router is rebooting, or someone mistypes a path. A script that dies with a 20-line traceback in a nightly job tells the reader nothing useful. One clear line and a non-zero exit status tells them everything.

Three things go wrong in three different places, so each needs its own test:

| What goes wrong | Where you see it | Python |
|---|---|---|
| nothing answers (wrong address, router down) | no response at all | `requests.post` raises an exception, a `ConnectionError` or a `ConnectTimeout` |
| the login is refused | the HTTP status | `reply.status_code` is `401` |
| the request is wrong (bad path) | the JSON-RPC body | status `200`, but the body has `error` instead of `result` |

An **exception** is how Python reports an error: it stops the normal flow and, if nothing catches it, prints a traceback and exits 1. `try:` … `except SomeError as err:` catches it, so your own code decides what happens (Python tutorial, "Errors and Exceptions"). `requests.exceptions.RequestException` is the parent of every error requests raises, so catching it catches them all.

`sys.exit("message")` prints the message on standard error and exits with status 1 (Python docs, `sys.exit`).

```mermaid
flowchart TD
  A[requests.post] -->|exception| X[cannot reach host · exit 1]
  A -->|response| B{status 200?}
  B -- no --> Y[HTTP 401 Unauthorized · exit 1]
  B -- yes --> C{error in body?}
  C -- yes --> Z[refused: message · exit 1]
  C -- no --> D[use result]
```

```show
title: "Three ways an API call fails"
text: "The same srl_bgp.py, run four times: once as it should, then with each failure it must tell apart. Each failure shows up in a different place."
simplifies: "The output is as printed, except that SR Linux's list of valid elements after Options are is cut to […]."
scene: {type: terminal, host: "root@ctl: /root/py/api", prompt: "#", from: "py-net-api, requests against SR Linux 25.10 JSON-RPC on srl1"}
simulate:
  - caption: "The normal run: srl1 answers 200 with a result, one line per BGP session, and the script exits 0."
    run:
      cmd: python3 srl_bgp.py; echo "exit $?"
      out: |
        srl1 10.0.2.0 AS65002 established
        srl1 10.0.3.0 AS65001 established
        exit 0
      hl: {"exit 0": ok}
  - caption: "A wrong password. srl1 answers at once, but with the HTTP status 401: the login was refused. The status test catches it before the body is read."
    run:
      cmd: SRL_PASSWORD=wrong python3 srl_bgp.py; echo "exit $?"
      out: |
        error: 192.168.0.3 answered HTTP 401 UNAUTHORIZED
        exit 1
      hl: {"HTTP 401 UNAUTHORIZED": bad}
  - caption: "A wrong address, r4's empty 192.168.0.4. Nothing answers, so there is no status at all: requests raises an exception, and the except block turns it into one line."
    run:
      cmd: SRL_HOST=192.168.0.4 python3 srl_bgp.py; echo "exit $?"
      out: |
        error: cannot reach 192.168.0.4: ConnectionError
        exit 1
      hl: {ConnectionError: bad}
  - caption: "A path that doesn't exist. The HTTP exchange works, status 200, but the body holds error instead of result. Only the body test catches this one."
    run:
      cmd: SRL_PATH=/nosuch python3 srl_bgp.py; echo "exit $?"
      out: |
        error: 192.168.0.3 refused the request: Path not valid - unknown element 'nosuch'. Options are […]
        exit 1
      hl: {"refused the request": bad}
```

**Predict.** Suppose Task 2's script ran with a wrong password. Which of its lines would fail, and why that one?

Task 2's script always uses the password in secrets.json, so the rewrite below reads an environment variable first: `SRL_PASSWORD=wrong` in front of a command sets `SRL_PASSWORD` for that one command, and you can test a bad password without editing secrets.json.

**Task 3.** Rewrite `/root/py/api/srl_bgp.py` with its errors handled, then run it three ways: normally, with a wrong password, and against r4's empty address:

```bash on:ctl
cd /root/py/api
cat > srl_bgp.py <<'EOF'
# srl_bgp.py: read srl1's BGP sessions over JSON-RPC, and fail cleanly when the API call goes wrong
import json
import os
import sys
import requests

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]
host = os.environ.get("SRL_HOST", "192.168.0.3")
password = os.environ.get("SRL_PASSWORD", login["password"])
PATH = "/network-instance[name=default]/protocols/bgp/neighbor[peer-address=*]"


def get_state(path):
    """Return the state at path on srl1, or stop the script with a one-line error."""
    request = {"jsonrpc": "2.0", "id": 1, "method": "get",
               "params": {"commands": [{"path": path, "datastore": "state"}]}}
    try:
        reply = requests.post(f"http://{host}/jsonrpc", json=request,
                              auth=(login["username"], password), timeout=5)
    except requests.exceptions.RequestException as err:
        sys.exit(f"error: cannot reach {host}: {type(err).__name__}")
    if reply.status_code != 200:
        sys.exit(f"error: {host} answered HTTP {reply.status_code} {reply.reason}")
    answer = reply.json()
    if "error" in answer:
        sys.exit(f"error: {host} refused the request: {answer['error']['message']}")
    return answer["result"][0]


state = get_state(os.environ.get("SRL_PATH", PATH))
for n in state["neighbor"]:
    print("srl1", n["peer-address"], "AS" + str(n["peer-as"]), n["session-state"])
EOF
python3 srl_bgp.py; echo "exit $?"
SRL_PASSWORD=wrong python3 srl_bgp.py; echo "exit $?"
SRL_HOST=192.168.0.4 python3 srl_bgp.py; echo "exit $?"
```

| Line | What it does |
|---|---|
| `os.environ.get("SRL_HOST", "192.168.0.3")` | reads an environment variable, or the default when it isn't set; `SRL_PASSWORD` and `SRL_PATH` work the same way |
| `try:` … `except … as err:` | runs `requests.post`; if it raises any requests error, the `except` block runs instead of a traceback |
| `type(err).__name__` | the exception's class name, such as `ConnectionError` |
| `if "error" in answer:` | `in` on a dictionary tests for a key |

### What happened

```text
srl1 10.0.2.0 AS65002 established
srl1 10.0.3.0 AS65001 established
exit 0
error: 192.168.0.3 answered HTTP 401 UNAUTHORIZED
exit 1
error: cannot reach 192.168.0.4: ConnectionError
exit 1
```

The normal run is unchanged. With the wrong password srl1 answered `401 Unauthorized`, and with Task 2's script the failure would have come one line later, at `reply.json()`: srl1's 401 body is the plain text `AuthenticationFailed (status: 1)`, not JSON, so `reply.json()` raises a `JSONDecodeError` traceback that says nothing about the password. That is the Predict. Testing the status first puts the error where it really happened.

Nothing answers at `192.168.0.4`. ctl's kernel asked the local area network (LAN) who has that address, got no answer, and after about 3 seconds reported "No route to host", which requests raises as `ConnectionError`.

A host that exists but drops your packets gives no such answer at all: then only `timeout=5` ends the wait, with `ConnectTimeout`. Without a timeout that run would hang for as long as the operating system kept trying: a script that "hangs on one host" is very often a missing timeout.

**What if.** The third failure is the one people miss. Ask for a path that doesn't exist; the script reads `SRL_PATH` for that:

```bash on:ctl
cd /root/py/api
SRL_PATH=/nosuch python3 srl_bgp.py; echo "exit $?"
```

```text
error: 192.168.0.3 refused the request: Path not valid - unknown element 'nosuch'. Options are [routing-policy, …, acl]
exit 1
```

The HTTP status for that reply was `200`: the HTTP exchange worked, the JSON-RPC call didn't. A script that only checks the status would carry on with an answer that isn't there.

```quiz
question: "A script calls requests.post without timeout= and the router at that address is off. What happens?"
choices:
  - text: "The script waits for as long as the operating system keeps trying to connect, so it seems to hang"
    correct: true
    why: "requests sets no timeout by default; a lost router or a dropped packet then blocks the script."
  - text: "requests gives up after 5 seconds by default"
    why: "There is no default timeout in requests; 5 seconds is what this lab chose."
  - text: "It returns a response with status 404"
    why: "No response exists when nothing answers; there is no status at all, only an exception or a wait."
```

## Summary

- HTTP is one request and one response. The first digit of the status code gives its class: 2 for success, 4 for the client's fault, 5 for the server's.
- JSON-RPC puts a function call in the request body. The reply holds a result or an error, never both, whatever the HTTP status says.
- A path names a place in SR Linux's data tree, and a datastore says which copy you mean: the state now, the running configuration or the candidate. A star as the key matches every entry.
- You asked srl1 for its software version and its BGP sessions with one call each, and read the answers as data, with no prompt and no text to cut up.
- A call can fail in three places: nothing answers, the login is refused, or the request itself is wrong. Each needs its own test.
- You rewrote the script so that each of those failures gives one clear line and exit status 1 instead of a traceback.
- The requests library waits without limit unless you set a timeout, so a script without one can hang on a single silent host.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Method | what an HTTP request asks for: GET to read, POST to send data | HTTP: a request and a response |
| Status code | the number in a response that says whether the HTTP exchange worked | HTTP: a request and a response |
| Header | extra facts sent with a request or a response, such as who is asking | HTTP: a request and a response |
| JSON-RPC | a small convention for calling a function on another machine with JSON messages | JSON-RPC: a function call in a JSON body |
| Path | the names from the top of the data tree down to what you want, with keys in brackets | JSON-RPC: a function call in a JSON body |
| Datastore | which copy of the router's data you ask for: state, running or candidate | JSON-RPC: a function call in a JSON body |
| Basic authentication | a header that carries the user and password in Base64, which anyone can decode | requests |
| Timeout | how long the call waits for an answer before it gives up | requests |
| Constant | a name set once and never changed, written in capitals by convention | Part 2 — Reading state with a path |
| Exception | how Python reports an error; it stops the normal flow unless something catches it | Part 3 — When the call goes wrong |
| Environment variable | a value set outside the script, for one command here, that the script can read | Part 3 — When the call goes wrong |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check py-net-api
```

## Security lens

- The lab's API is plain HTTP, and basic authentication is only Base64: anyone who captures ctl's traffic (the **HTTP** preset on `ctl–sw1` shows it) can read the password. Real deployments use HTTPS (HTTP over Transport Layer Security, TLS): SR Linux's `json-rpc-server` can serve `https` with a TLS profile.
- `admin` can do everything, including `set`. Give the automation its own account with a role that allows only `get`, so a bug in a read script can't change the router.
- Error messages are for operators: print the status and the router's message, never the request with its `Authorization` header.
- On srl1, `show system aaa authentication session` lists the open sessions with their user and remote host; a login from anywhere but `192.168.0.10` is worth a look.

## Further consideration

1. A JSON-RPC `get` is a question you ask when you want an answer. What is lost compared with the router telling you when a session changes (streaming telemetry, `auto-telemetry`)?
2. Where should an API error be handled: in every script, or once in a small module all scripts import? What would that module need?

## Reference

- [RFC 9110 §15](https://www.rfc-editor.org/rfc/rfc9110.html#section-15): HTTP status codes and their classes; §11.3 the 401 challenge (Concepts, Part 3)
- R. Fielding, M. Nottingham and J. Reschke, Eds., [RFC 9110: HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html), June 2022, further: §1.2 history and evolution, §9.2.1 safe and §9.2.2 idempotent methods with the retry rule, §9.3.3 POST, §15 "HTTP status codes are extensible" and the 471 example (Concepts, Going deeper, Introduction)
- [RFC 7617](https://www.rfc-editor.org/rfc/rfc7617.html): the Basic authentication scheme (Concepts, Security lens)
- [JSON-RPC 2.0 specification](https://www.jsonrpc.org/specification): request and response members, the error object (Concepts); further: the header (2010-03-26, based on 2009-05-24, updated 2013-01-04, JSON-RPC Working Group), §1 stateless, light-weight and transport agnostic, "designed to be simple", §3 compatibility with 1.0, §4 the id, §4.1 notifications, §5.1 reserved error codes (Concepts, Introduction)
- [Nokia SR Linux 25.10, JSON interface](https://documentation.nokia.com/srlinux/25-10/books/system-mgmt/json-interface.html): methods, datastores for `get`, paths and the `*` wildcard (Concepts, Part 2); the id matching replies to requests when several run at once (Concepts)
- [requests, Advanced Usage](https://requests.readthedocs.io/en/latest/user/advanced/): "Timeouts" (no timeout by default, connect and read timeouts, the multiple-of-3 advice, per-address connect timeout, not wall-clock), "Example: Automatic Retries" (no retries by default, POST allowed explicitly), the library's self-description (Concepts, Going deeper)
- [requests, Quickstart](https://requests.readthedocs.io/en/latest/user/quickstart/): `post` with `json=`, the response object, timeouts (Concepts, Parts 1–3)
- [Python tutorial, Errors and Exceptions](https://docs.python.org/3/tutorial/errors.html): `try` and `except` (Part 3)
- [Python `os.environ`](https://docs.python.org/3/library/os.html#os.environ) and [`sys.exit()`](https://docs.python.org/3/library/sys.html#sys.exit): environment variables and exit statuses (Part 3)
