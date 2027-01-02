# JSON, YAML and Jinja2: the formats automation reads and writes

## Introduction

**The problem: data a program can read back.** A script needs data to work on: a list of routers, their addresses, the Border Gateway Protocol (BGP)
peers each should have. That data lives in files, and a router answers in a format too. Three formats
cover nearly everything in this subject:

- **JavaScript Object Notation (JSON)**, what routers and web services answer in, and what a program
  writes when another program will read it.
- **YAML**, its name a recursive joke, "YAML Ain't Markup Language": the same data written for people
  to edit by hand. Ansible playbooks, inventories and most tools' settings are YAML.
- **Jinja2**, a template language: text with holes in it, filled from the data. It turns a router's
  facts into that router's configuration.

**Where JSON came from.** Douglas Crockford, then at a company called State Software, says he didn't invent JSON: in the
spring of 2001 he noticed it, gave it a name, and showed how useful it was for passing data between programs
([Crockford, "The Discovery of JSON"](https://nofluffjuststuff.com/blog/douglas_crockford/2008/01/the_discovery_of_json)).
He wrote it up as Request for Comments (RFC) 4627 in July 2006, the RFC that lists the design goals. In December 2017 the current
version, RFC 8259, became a full Internet Standard.

**Where YAML came from.** The first YAML framework was written in Perl in 2001, and Clark Evans, Oren Ben-Kiki and Ingy döt Net
published the YAML 1.0 specification in early 2004 ([YAML 1.2.2 §1.2](https://yaml.org/spec/1.2.2/)).

**Where this lesson fits.** `py-primer` showed why a script beats typing the same command on every
router, and why a script should read data with names instead of text laid out for people. This second
reading of the `auto-python` module is about that data, and the labs come after it, starting with
`py-net-basics`.

## Before you start

- `py-primer`: what a script is, and the four shapes of data (strings, numbers, lists and dictionaries)
  this lesson writes down three ways.

The sample data describes a router. A Border Gateway Protocol (BGP) neighbor, or peer, is another router it exchanges routes with, and
an autonomous system (AS) number names the set of routers under one administration that a router belongs to. That is all the networking the lesson needs.

## The big picture

This lesson follows one router's facts through all three formats of the Introduction, then shows how Python reads each, and where
each one bites. Nothing here runs; `py-net-basics` and `py-net-ssh` read JSON, and `py-troubleshooting` has a
YAML file that loads wrong.

```mermaid
flowchart LR
  J["r1.json<br/>(for programs)"] -->|json.load| D["Python dictionary<br/>hostname, asn, interfaces, neighbors"]
  Y["r1.yaml<br/>(for people)"] -->|yaml.safe_load| D
  D -->|template.render| C["r1's configuration<br/>(text for FRR)"]
  T["frr.conf.j2<br/>(Jinja2 template)"] --> C
```

```show
title: "One router's facts, three formats"
text: "Follow r1's facts from a file for programs and a file for people into one Python dictionary, then into r1's configuration."
simplifies: "The lesson's made-up r1; each step is one of the later sections."
scene:
  type: lanes
  lanes: [{json: r1.json}, {yaml: r1.yaml}, {j2: frr.conf.j2}]
  slots: [{who: written by}, {py: Python reads it with}, {out: and gets}]
simulate:
  - caption: "JSON is what programs and routers write; YAML is the same data written for people; the template is text with holes in it."
    pins: {now: who}
    mark: {json.who: {text: programs, tone: info}, yaml.who: {text: people, tone: info}, j2.who: {text: "people, once", tone: info}}
  - caption: "json.load and yaml.safe_load both turn their file into a Python dictionary; Jinja2 loads the template."
    pins: {now: py}
    mark: {json.py: json.load, yaml.py: yaml.safe_load, j2.py: "Environment, render"}
  - caption: "The two data files give the same dictionary. The template, filled from it, gives r1's FRR configuration."
    pins: {now: out}
    mark: {json.out: {text: a dictionary, tone: ok}, yaml.out: {text: the same dictionary, tone: ok}, j2.out: {text: "r1's configuration", tone: ok}}
```

## Concepts for this lesson

- **Format.** A set of rules for writing data as text, so a program on the other side reads back
  exactly what was meant.
- **Parse, parser.** To read text in a format and build the data it describes; the code that does it
  is a parser. Parsing fails when the text breaks the rules.
- **Serialize.** The opposite: write data out as text in a format. Python calls this *dumping*.
- **Object, mapping.** What JSON and YAML call a dictionary: names, each with a value.
- **Array, sequence.** What JSON and YAML call a list.
- **Scalar.** A single value: a string, a number, a Boolean or null (nothing).
- **Template.** Text with placeholders and simple logic that a template engine fills in from data.

## One router's facts

Here are the facts this lesson writes three ways (made up for the lesson; the labs use their own): router
`r1`, in autonomous system 65001, loopback `10.255.0.1`, one interface toward `r2`, and one BGP neighbor.

| Fact | Value | Shape |
|---|---|---|
| hostname | r1 | string |
| asn | 65001 | number |
| loopback | 10.255.0.1 | string (an address is text, not a number) |
| interfaces | eth2, 10.0.1.0/31, "to r2" | a list of one dictionary |
| neighbors | 10.0.1.1 in AS 65002 | a list of one dictionary |

```show
title: "The facts as Python sees them"
text: "r1's facts after json.load: a dictionary, with a list of dictionaries inside for the interfaces and the neighbors."
simplifies: "The lesson's r1.json; each value's Python type is the chip."
scene:
  type: tree
  layout: outline
  nodes:
    - {id: r1, label: "the dictionary"}
    - {id: hn, label: "hostname: r1", parent: r1}
    - {id: asn, label: "asn: 65001", parent: r1}
    - {id: lo, label: "loopback: 10.255.0.1", parent: r1}
    - {id: ifs, label: "interfaces: a list", parent: r1}
    - {id: if0, label: "[0] name: eth2", parent: ifs}
    - {id: nbs, label: "neighbors: a list", parent: r1}
    - {id: nb0, label: "[0] remote_as: 65002", parent: nbs}
simulate:
  - caption: "The top is one dictionary: each name (a key) gives one value."
    mark: {r1: {text: dict, tone: info}}
  - caption: "hostname is a string; asn is a number. The loopback is a string too: an address is text, not a number."
    mark: {hn: {text: str, tone: ok}, asn: {text: int, tone: ok}, lo: {text: str, tone: warn}}
  - caption: "interfaces and neighbors are lists, each of one dictionary. facts['interfaces'][0]['name'] is the path to eth2."
    mark: {ifs: {text: list, tone: info}, if0: {text: dict, tone: info}, nbs: {text: list, tone: info}, nb0: {text: "dict, int inside", tone: info}}
```

```quiz
question: "In r1's facts, asn is the number 65001 but the loopback 10.255.0.1 is a string. Why not a number too?"
choices:
  - text: "An address has three dots; a JSON number allows one decimal point at most, so the address goes in as text"
    correct: true
    why: "RFC 8259's number grammar is digits, an optional fraction and an optional exponent. 10.255.0.1 fits none of that, so it is written as a string and a program splits it when it needs the parts."
  - text: "JSON numbers can't go above 65535"
    why: "RFC 8259 sets no such limit, and asn 65001 is a number in the same file. The dots are the problem."
  - text: "Strings load faster than numbers"
    why: "Speed has nothing to do with it; the value simply isn't a number."
```

## JSON: strict, so programs agree

JSON is defined in RFC 8259 (a Request for Comments, the Internet's standards documents). Its whole
grammar fits on a page, and that is its strength: every program that reads JSON reads the same thing.

That small size was chosen. JSON's syntax is the way JavaScript, the language of web pages, writes
values in its own source code. The first RFC for it listed its design goals: **minimal, portable,
textual, and a subset of JavaScript** ([RFC 4627 §1](https://www.rfc-editor.org/rfc/rfc4627.html#section-1)).
Nothing went in that a reader in some other language would have to guess at.

RFC 8259 calls JSON language-independent: a program in any language can read it, as long as every reader
agrees exactly what the text means. The strict rules below, double quotes only and no trailing commas, are
what those goals cost, and what they buy. The card shows the steps from JavaScript to a standard, and the
Introduction tells who took them.

```show
title: From a JavaScript habit to an Internet Standard
text: "Three steps in JSON's history, with the goal each one kept (Crockford, The Discovery of JSON; RFC 4627 §1; RFC 8259)."
simplifies: Three of the documents; JSON also has an Ecma standard, ECMA-404, and the RFC between 4627 and 8259, RFC 7159.
stage:
  nodes:
    js: {at: [40, 140], icon: "📄", label: JavaScript source}
    crock: {at: [260, 30], icon: "👤", label: Crockford}
    json: {at: [260, 140], icon: "📄", label: JSON}
    rfc: {at: [260, 300], icon: "📜", label: IETF RFC}
    reader: {at: [480, 140], kind: host, label: any-language program}
  links:
    - {js-json: values}
    - crock-json
    - json-rfc
    - json-reader
tables:
  "JSON's history":
    columns: [when, what happened]
    rows: []
simulate:
  - caption: "Spring 2001: Crockford notices that JavaScript's way of writing values works as a data format, and names it JSON (The Discovery of JSON)."
    send:
      - {from: js, to: json, label: value syntax}
      - {from: crock, to: json, label: names it, at: 0.8}
    tables: {"JSON's history": {set: [[spring 2001, identified and named]]}}
  - caption: "July 2006, RFC 4627: the design goals are written down. Minimal, portable, textual, a subset of JavaScript."
    send: [{from: json, to: rfc, label: RFC 4627}]
    ports: {rfc:json: {text: RFC 4627, tone: ok}}
    tables: {"JSON's history": {set: [[July 2006, "RFC 4627: minimal, portable"]]}}
  - caption: "December 2017, RFC 8259: an Internet Standard. The grammar still fits on a page, so every reader agrees on what a file means."
    send: [{from: json, to: reader, label: same meaning, color: "#2b8a3e"}]
    ports: {rfc:json: {text: RFC 8259 · STD, tone: ok}, reader:json: {text: agrees, tone: ok}}
    tables: {"JSON's history": {set: [[December 2017, "RFC 8259: Internet Standard"]]}}
```

Here is `r1.json`:

```json
{
  "hostname": "r1",
  "asn": 65001,
  "loopback": "10.255.0.1",
  "interfaces": [
    {"name": "eth2", "address": "10.0.1.0/31", "description": "to r2"}
  ],
  "neighbors": [
    {"address": "10.0.1.1", "remote_as": 65002}
  ]
}
```

A JSON value is one of six things: an **object** in braces `{ }`, with `"name": value` pairs separated by
commas; an **array** in square brackets `[ ]`; a **string** in double quotes; a **number**; or one of the
three literal names `true`, `false` and `null`. Objects and arrays nest as deep as you like.

The rules that a hand-edited JSON file breaks most often, all from RFC 8259:

| Rule | Wrong | Right |
|---|---|---|
| Strings, names included, use double quotes | `{'asn': 65001}`, `{asn: 65001}` | `{"asn": 65001}` |
| No comma after the last item | `[1, 2,]` | `[1, 2]` |
| The literal names are lowercase | `True`, `None` | `true`, `null` |
| Numbers have no leading zeros | `"vlan": 010` | `"vlan": 10` |
| There are no comments | `// uplink` | put the note in a value: `"description": "uplink"` |

Two more rules matter later. JSON exchanged between systems "MUST be encoded using UTF-8", the usual
encoding of text. And names in an object "SHOULD be unique": the RFC doesn't forbid a repeated name, and
says software that receives one behaves unpredictably.

<details class="deeper"><summary>Going deeper: numbers, and why a big counter can come back changed</summary>

JSON's grammar says what a number looks like: an optional minus sign, digits, an optional fraction, an
optional exponent. It says nothing about how big a number may be or how exactly a reader must store it.
That is left to each program, and RFC 8259 §6 says so plainly: an implementation may set limits on "the
range and precision of numbers".

In practice most programs store a number the way the hardware does arithmetic with fractions: as a
*double*, the 64-bit binary floating-point format defined by the Institute of Electrical and Electronics
Engineers (IEEE) in its standard IEEE 754, which the RFC calls "binary64". A double holds about 16
significant decimal digits. Past that, it rounds. So RFC 8259 gives a safe range: integers in
`[-(2**53)+1, (2**53)-1]` "are interoperable", meaning every common reader gets them back exactly. 2 to the
power 53 is 9,007,199,254,740,992, about nine thousand million million.

Is that a problem for networks? It can be. Interface counters on routers are often 64-bit numbers,
which count up to 2 to the power 64, minus 1: 18,446,744,073,709,551,615. A counter that has run long on
a fast link can pass 2 to the power 53. A program that stores every JSON number as a double (JavaScript in
a web dashboard is the usual example) then gets a value rounded to the nearest number it can hold. Two
readings a second apart can even look equal. The JSON text was right; the reader couldn't hold it.

Python is better placed than most, for whole numbers. Its documentation says "Integers have unlimited
precision", and `json.loads` turns a JSON number with no fraction or exponent into a Python `int`, by
calling `int()` on the digits. So a 20-digit counter comes back exactly. A number with a fraction becomes a
`float`, which "is usually implemented using double in C", with the same 16-digit limit as everyone else.

When exact decimals matter, the `json` module lets you choose the type. `parse_float` is a function called
with the text of every number that has a fraction; its documentation's example is
`json.loads('1.1', parse_float=decimal.Decimal)`, which gives `Decimal('1.1')`, an exact decimal value,
instead of the nearest double. There is a matching `parse_int` for whole numbers.

Two last edges. Since Python 3.11, the default `parse_int` refuses digit strings longer than the
interpreter's integer string conversion limit, "to help avoid denial of service attacks": a crafted file
with an enormous number would otherwise make Python spend a long time converting it. And remember that
Python reads and writes `NaN` and `Infinity` although RFC 8259 doesn't allow them. Pass `allow_nan=False` to
`json.dumps` and it raises a `ValueError` instead of writing them, "in strict compliance with the JSON
specification"; `parse_constant` lets the reading side refuse them too.

</details>

<details class="deeper"><summary>Going deeper: strings, escapes and characters beyond the keyboard</summary>

A JSON string is text between double quotes. Some characters can't appear there as they are. RFC 8259 §7
lists the ones that must be *escaped*, written with a backslash (the RFC calls it a reverse solidus) in
front: the quotation mark itself, the backslash, and the control characters U+0000 to U+001F, which
include the line break and the tab. So a description with a quote in it is written `"say \"hi\""`, and a
line break inside a string is `\n`, never a real line break.

Any character may also be written as `\u` followed by four hexadecimal digits, its number in Unicode, the
standard list of the world's characters. Four hex digits only reach `U+FFFF`, the first 65,536 characters,
called the Basic Multilingual Plane (BMP). A character beyond it is written as two such escapes, a
*surrogate pair* borrowed from the UTF-16 encoding. The RFC's own example is the musical G clef, U+1D11E,
written `"𝄞"`. Most network data never needs this, but a site name or a contact's name in a
description field might.

Python's `json.dumps` escapes more than it must. By default, `ensure_ascii` is `True`: every character
outside the American Standard Code for Information Interchange (ASCII), the basic Latin letters, digits and
signs, comes out as a `\u` escape. The documentation's example: `json.dumps('ሴ')` prints `"ሴ"`, six
plain characters. That output is safe to pass through anything, and every JSON reader turns it back into
the real character. When people will read the file, `ensure_ascii=False` writes the characters as they are,
escaping only what the RFC requires.

One more character causes trouble at the very start of a file: the byte order mark, `U+FEFF`, an
invisible character some programs write at the start of a text file to mark its encoding. RFC 8259 §8.1
says implementations "MUST NOT add a byte order mark" to JSON sent over a network, and lets readers ignore
one. Python's reader doesn't take that option: its documentation says the module's reader raises a
`ValueError` when the text starts with one. So a `routers.json` that loads in one tool and fails in Python
right at its first character may have an invisible byte order mark in front.

</details>

### How Python reads JSON

The `json` module comes with Python. `json.load(f)` reads JSON from an open file `f`; `json.loads(s)` reads
it from a string `s`, such as the text a router just sent. Both return ordinary Python values, by this
table from the module's documentation:

| JSON | Python |
|---|---|
| object | `dict` (dictionary) |
| array | `list` |
| string | `str` |
| number, whole | `int` |
| number, with a fraction | `float` |
| `true`, `false` | `True`, `False` |
| `null` | `None` |

So, after `r1 = json.load(open("r1.json"))`, `r1["neighbors"][0]["remote_as"]` is the integer `65002`.
Going the other way, `json.dumps(r1, indent=2)` writes the dictionary back out as JSON text, indented two
spaces per level; without `indent` it is all on one line, which is fine for programs.

Python's module is a little more forgiving than the RFC in two places, both documented. Given a repeated
name, it "ignores all but the last name-value pair": `json.loads('{"x": 1, "x": 2}')` gives `{"x": 2}`, with no
warning. And it reads and writes `NaN` and `Infinity`, which RFC 8259 doesn't allow, so another program may
refuse JSON that Python wrote.

When the text breaks a rule, `json.loads` raises an error that names the line and column. On the labs'
Python 3.13, `json.loads('{"a": 1,}')` stops with `Illegal trailing comma before end of object: line 1
column 8` (measured). That message is the parser telling you exactly where to look.

<details class="deeper"><summary>Going deeper: key order, sorted output, and files you can diff</summary>

RFC 8259 §1 defines an object as "an unordered collection" of name/value pairs. Order isn't part of what an
object means: `{"a": 1, "b": 2}` and `{"b": 2, "a": 1}` say the same thing. An array is different: its order
is its meaning, which is why the router list in `py-net-basics` always comes out r1 first. The RFC also notes,
in §4, that JSON libraries "have been observed to differ" on whether they let a program see the order in
which the names were written.

Python does keep it. The `json` documentation says its "encoders and decoders preserve input and output
order by default": `json.load` builds the dictionary in the order the names appear, and `json.dumps`
writes them back in the dictionary's order. So a file loaded and written again comes out in the same order.

That isn't always what you want. Suppose a script asks each router for its state every night and saves the
answer as JSON, so that tomorrow you can compare the files with `diff` and see what changed. If the router,
or a new software version, lists the same fields in a different order, every line differs and the real
change is lost in the noise. `json.dumps(data, indent=2, sort_keys=True)` sorts every dictionary's keys
before writing. The documentation gives exactly this reason: sorted output "is useful for regression tests
to ensure that JSON serializations can be compared on a day-to-day basis". Indented, one value per line,
and sorted: two snapshots then differ only where the data does.

The opposite setting is the most compact form, for programs. By default `dumps` puts a space after each
comma and colon. `separators=(',', ':')` drops them; the documentation's example turns
`[1, 2, 3, {'4': 5, '6': 7}]` into `[1,2,3,{"4":5,"6":7}]`.

That example also shows a trap in the other direction. JSON names are always strings, so a Python dictionary
whose keys are numbers, say virtual LAN (VLAN) numbers, gets its keys turned into text on the way out. Loaded back, the
keys are the strings `"10"` and `"20"`, not the numbers. The documentation puts it as
`loads(dumps(x)) != x` when `x` has keys that aren't strings. A script that looks up `vlans[10]` after a round
trip gets a `KeyError`; it must ask for `vlans["10"]`.

You don't need a script to check or tidy a JSON file. Python's `json.tool` module, run from the shell as
`python3 -m json.tool routers.json`, reads the file, stops with the parser's error if it breaks a rule, and
otherwise prints it indented. Its `--sort-keys` option sorts the keys, as above. (Python 3.14 also accepts
the shorter `python3 -m json`; the labs' Python 3.13 needs `-m json.tool`.)

</details>

```show
title: Parsing a router's JSON answer
text: "At the >>> prompt on ctl: ask r1 for its BGP summary as JSON, turn the text into dictionaries, and follow the path to one peer's state."
simplifies: "The login line is left out of the terminal. The tree shows only the keys on the path; r1's real answer has about 20 per peer."
scene:
  - {type: terminal, host: "root@ctl", prompt: "#", from: "py-net-ssh, Netmiko 4.5.0 to r1 (FRR 10.4.1), Python 3.13.5"}
  - type: tree
    nodes:
      - {id: data, label: "data (dict)"}
      - {id: v4, parent: data, label: "\"ipv4Unicast\""}
      - {id: rid, parent: v4, label: "\"routerId\": 10.255.0.1"}
      - {id: peers, parent: v4, label: "\"peers\": by address"}
      - {id: p1, parent: peers, label: "\"10.0.1.1\""}
      - {id: p1s, parent: p1, label: "\"state\": \"Established\""}
      - {id: p3, parent: peers, label: "\"10.0.3.1\""}
simulate:
  - caption: "send_command returns what r1 printed: one string of 1391 characters. It starts with a brace and a quoted name, but to Python it is only text."
    run:
      cmd: python3
      out: |
        >>> text = conn.send_command('vtysh -c "show bgp summary json"')
        >>> type(text), len(text)
        (<class 'str'>, 1391)
        >>> text[:30]
        '{\n"ipv4Unicast":{\n  "routerId"'
      hl: {"<class 'str'>": warn}
  - caption: "json.loads(text) parses it. The result is a dictionary of dictionaries, and the text is no longer needed."
    run:
      out: |
        >>> data = json.loads(text)
        >>> type(data)
        <class 'dict'>
      hl: {"<class 'dict'>": ok}
    mark: {data: {text: dict, tone: ok}}
  - caption: "data[\"ipv4Unicast\"][\"peers\"] is a dictionary keyed by each peer's address: r1 has two."
    run:
      out: |
        >>> list(data["ipv4Unicast"]["peers"])
        ['10.0.1.1', '10.0.3.1']
      hl: {"['10.0.1.1', '10.0.3.1']": info}
    mark: {peers: {text: 2 keys, tone: info}}
  - caption: "One more step to a peer, and one to its state: the string Established. JSON's quotes made it a str, so the script compares it with another string."
    run:
      out: |
        >>> data["ipv4Unicast"]["peers"]["10.0.1.1"]["state"]
        'Established'
      hl: {"'Established'": ok}
    mark: {peers: null, p1: {text: "[\"10.0.1.1\"]", tone: info}, p1s: {text: "[\"state\"]", tone: ok}}
```

```quiz
question: "A colleague hand-edits routers.json and adds a line `// r4 is new` above r4's entry. What happens when your script runs json.load on it?"
choices:
  - text: "json.load raises an error at that line, because JSON has no comments"
    correct: true
    why: "RFC 8259's grammar has no comments, so the parser meets a character that can't start a value and stops, naming the line and column."
  - text: "Python skips the comment and reads r4"
    why: "Some other tools accept comments as an extension, but Python's json module follows the grammar, which has none."
  - text: "r4 is loaded with an extra key named comment"
    why: "A parser never turns text that breaks the rules into data; it stops instead."
```

```quiz
question: "A script saves each router's state with json.dumps(data, indent=2) every night, and diff shows every line changed although only one counter moved. Which change makes the files comparable?"
choices:
  - text: "Add sort_keys=True, so every dictionary is written in the same key order each night"
    correct: true
    why: "JSON objects are unordered, and Python writes keys in the order it got them. Sorted, indented output differs only where the data does, which is the use the json documentation names for sort_keys."
  - text: "Add ensure_ascii=False"
    why: "That changes how characters outside ASCII are written, not the order of the keys."
  - text: "Remove indent, so each file is one line"
    why: "Then diff can only say that the one line differs, which hides the change even more."
```

## YAML: the same data, for people

JSON is easy for programs and tiring for people: every quote, comma and brace must be right. YAML
writes the same data with indentation instead. Here is `r1.yaml`, the same facts as `r1.json`:

```yaml
# r1: lab router, AS 65001
hostname: r1
asn: 65001
loopback: 10.255.0.1
interfaces:
  - name: eth2
    address: 10.0.1.0/31
    description: to r2
neighbors:
  - address: 10.0.1.1
    remote_as: 65002
```

How to read it:

- `name: value` on a line is one entry of a mapping (a dictionary). The space after the colon is required.
- Indenting by spaces puts entries inside the mapping above them. Here `name`, `address` and
  `description` belong to the interface.
- `- ` starts one item of a sequence (a list). `interfaces:` holds a list of one item, a mapping.
- `#` starts a comment, up to the end of the line. YAML has comments; JSON doesn't.
- Strings need no quotes. That is the convenience, and also the source of every trap below.

YAML can also write mappings and lists in JSON's style, `{name: eth2}` and `[1, 2]`. The current version,
YAML 1.2, was written with the primary focus of "making YAML a strict superset of JSON", so a JSON file is
also YAML. YAML has one rule about indentation that catches everyone once: "tab characters must not be used
in indentation". Indent with spaces only.

Why does YAML feel so different from JSON? Its specification ranks its design goals in order, and the
first is "YAML should be easily readable by humans". Portability between programming languages comes
second, matching the native data structures of dynamic languages third, and ease of implementation and
use last of seven ([YAML 1.2.2 §1.1](https://yaml.org/spec/1.2.2/)). JSON's goals, as you saw above,
were to be minimal, portable, textual and a subset of JavaScript
([RFC 4627 §1](https://www.rfc-editor.org/rfc/rfc4627.html#section-1)).

<details class="deeper"><summary>Going deeper: block scalars, for putting configuration text inside YAML</summary>

Sooner or later a YAML file needs to hold text of several lines: a login banner, a block of router
configuration to push as it is, a certificate. Writing that as one quoted string full of `\n` is
unreadable. YAML has a better way, the **block scalar**: a key, then a marker, then the text indented on
the lines below.

There are two markers (YAML 1.2.2 §8.1):

- `|` is the **literal** style, "where all line breaks are significant". Every line of the text arrives as
  it was written, line breaks included. The specification calls it "the simplest, most restricted and most
  readable scalar style". For configuration this is nearly always the one you want, because a router reads
  its configuration line by line.
- `>` is the **folded** style, "where each line break is folded to a space". Lines that run together become
  one long line. It suits a long description you want to wrap in the file but read as one sentence.

The indentation of the first text line sets the indentation of the block. YAML removes that much from
every line, so the text you get starts at column 1, and anything indented further keeps its extra spaces.
For the configuration of an FRRouting (FRR) router that matters: the space in front of ` ip address` in the template below would
survive inside a literal block exactly as typed.

The last question is what happens to the line break at the end. YAML calls this **chomping**, and a
second character after the marker chooses it (§8.1.1.2):

| Marker | Name | The final line break | Blank lines after it |
|---|---|---|---|
| `\|` | clip, "the default behavior" | kept | removed |
| `\|-` | strip | removed | removed |
| `\|+` | keep | kept | kept |

The same three work after `>`. Clip is right for most text: one line break at the end, as a text file has.
Strip is for a value that must not end in a line break, such as one a template pastes into the middle of
a longer line. Keep is rare.

Inside a block scalar the YAML traps of the next section don't apply. The text is never guessed at: a block
scalar is always a string, so `NO` or `010` inside one stay text. That makes a literal block a safe place
for anything that must arrive exactly as typed.

</details>

### How Python reads YAML

YAML isn't part of Python's standard library. The package most tools use, and the one in the labs, is
PyYAML, imported as `yaml`. Its `yaml.safe_load(f)` reads a file and returns the same dictionaries,
lists, strings and numbers as `json.load`: load `r1.yaml` and `r1.json` and you get equal dictionaries.

Use `safe_load`, never plain `yaml.load`, on a file someone else could have written. PyYAML's documentation
warns that `yaml.load` "is as powerful as `pickle.load` and so may call any Python function": YAML has tags
that ask the loader to build Python objects, so a crafted file could run code. `safe_load` "recognizes only
standard YAML tags and cannot construct an arbitrary Python object". `yaml.safe_dump(data)` writes data
back out as YAML.

<details class="deeper"><summary>Going deeper: why safe_load exists, a short history of yaml.load</summary>

YAML can do more than write down dictionaries and lists. A value can carry a **tag**, written with `!!`,
that says what kind of thing it is. Some tags are standard: `!!str "3"` forces the string `"3"`, and
PyYAML's documentation shows `!!int "3"` and `!!float "3.14"` forcing numbers. PyYAML added its own tags in
the `!!python/` family, which name a Python function or class and ask the loader to call it while
reading. That is a powerful feature for saving and restoring a program's own objects. It is also exactly
what you don't want when the file came from somewhere else: a file that names a function which runs a
shell command would run it, just by being loaded.

For years the plain `yaml.load` call honored those tags. PyYAML's own page on the change says `load` had
been unsafe "since 2006", and a vulnerability report was filed for it in 2017, CVE-2017-18342. (CVE stands
for Common Vulnerabilities and Exposures, the public catalog of security flaws, each with a number.)
Simply switching `load` to the safe behavior would have broken every program that relied on the old one,
so the maintainers changed it in steps, recorded in PyYAML's change log:

- **5.1** deprecated calling `yaml.load` without saying which loader to use, and added named loaders. The
  bare call still worked, but printed a warning.
- **5.4** fixed CVE-2020-14343 by moving the arbitrary Python tags out of the `FullLoader` and into
  `UnsafeLoader`.
- **6.0**, released 2021-10-13, made the argument compulsory: `yaml.load()` now always needs a `Loader`.

The loaders, as PyYAML's page describes them, run from least to most power:

| Loader | What it builds |
|---|---|
| `BaseLoader` | "All scalars are loaded as strings": no type guessing at all |
| `SafeLoader` | standard YAML only, "recommended for loading untrusted input"; `yaml.safe_load` uses it |
| `FullLoader` | "the full YAML language", meant to avoid running code, though the page warns of exploits found in 5.3.1 |
| `UnsafeLoader` | the original behavior, "easily exploitable by untrusted data input" |

`BaseLoader` is worth knowing for a different reason: it sidesteps every type trap in the next section,
because `NO`, `010` and `3.10` all arrive as the strings you typed. The price is that `65001` arrives as the
string `"65001"` too, and the script must convert what it needs.

The rule for this subject is short. An inventory, a list of sites, a set of variables: all of these are
plain data, so `yaml.safe_load` is always enough. If some code you are reading calls `yaml.load` with
`Loader=yaml.UnsafeLoader` on a file it didn't write itself, that is a defect to fix.

</details>

```show
title: Two files, one dictionary
text: "r1.json and r1.yaml, the two files above, loaded at the >>> prompt on ctl, compared, and the YAML's data written back out as JSON."
simplifies: "The json.dumps output is cut after the interfaces list; the rest is as printed."
scene: {type: terminal, host: "root@ctl: /tmp/apy", prompt: "#", from: "throwaway run on py-net ctl, Python 3.13.5, PyYAML 6.0.2"}
simulate:
  - caption: "json.load reads r1.json. Every string was in double quotes and every number bare, so each value's type is written in the file."
    run:
      cmd: python3
      out: |
        >>> import json, yaml
        >>> a = json.load(open("r1.json"))
        >>> a["hostname"], a["asn"], a["neighbors"][0]["remote_as"]
        ('r1', 65001, 65002)
      hl: {"('r1', 65001, 65002)": info}
  - caption: "yaml.safe_load reads r1.yaml. There are no quotes, so PyYAML decides each type from how the value looks; here every choice is right."
    run:
      out: |
        >>> b = yaml.safe_load(open("r1.yaml"))
        >>> b["hostname"], b["asn"], b["neighbors"][0]["remote_as"]
        ('r1', 65001, 65002)
      hl: {"('r1', 65001, 65002)": info}
  - caption: "a == b is True: two files, one dictionary. The YAML file's comment line is gone; comments are for people and never reach the data."
    run:
      out: |
        >>> a == b
        True
      hl: {"True": ok}
  - caption: "json.dumps(b, indent=2) writes the YAML's data as JSON text, two spaces per level, with every string in double quotes."
    run:
      out: |
        >>> print(json.dumps(b, indent=2))
        {
          "hostname": "r1",
          "asn": 65001,
          "loopback": "10.255.0.1",
          "interfaces": [
            {
              "name": "eth2",
              "address": "10.0.1.0/31",
              "description": "to r2"
            }
          ],
      hl: {"\"asn\": 65001": info}
```

### The YAML traps: values that load as something else

Because plain strings need no quotes, the parser must guess each value's type from how it looks. `65001`
looks like a number, so it becomes one; `r1` doesn't, so it stays text. The guessing rules are where YAML
surprises people, and PyYAML guesses by the older rules.

PyYAML describes itself as "a complete YAML 1.1 parser". YAML 1.1's type rules, published on yaml.org,
read these as Booleans: `yes`, `no`, `on`, `off`, `true`, `false`, and the single letters `y` and `n`, each in several spellings. They
read a number that starts with `0` as octal (base 8), and numbers with colons, like `1:30`, as base 60.

YAML 1.2 dropped most of that: its core schema's Booleans are only `true` and `false` (any case), octal
needs `0o`, and base 60 is gone. But a tool using PyYAML still gets the 1.1 behavior. Here is what PyYAML
6.0.2, the version on the labs' Debian 13 image, returns for each line on the left (measured):

| You wrote | PyYAML gives | You meant | Why |
|---|---|---|---|
| `country: NO` | `False` | the string `"NO"`, Norway | `no` in any common case is a YAML 1.1 Boolean |
| `shutdown: off` | `False` | perhaps the string `"off"` | `on` and `off` are YAML 1.1 Booleans too |
| `vlan: 010` | `8` | 10, or the text `"010"` | a leading `0` means octal in 1.1 |
| `port: 08` | `"08"`, a string | 8 | `8` isn't an octal digit, so it isn't a number at all |
| `mode: 0644` | `420` | the file mode `0644` | octal again: 6×64 + 4×8 + 4 |
| `version: 3.10` | `3.1` | the text `"3.10"` | it is a decimal number, and 3.10 equals 3.1 |
| `window: 1:30` | `90` | the text `"1:30"` | base 60: 1×60 + 30 |
| `y: 1` | key `"y"`, a string | (correct) | PyYAML leaves out the single letters `y` and `n` |

The fix is the same every time: **quote the value** if it must stay text. `country: "NO"`,
`vlan: "010"`, `version: "3.10"` all load as strings. Adding a `%YAML 1.2` line at the top of the file does
not help with PyYAML: measured, `no` still loads as `False` with it. Going the other way, `yaml.safe_dump`
quotes these values itself when it writes them (it wrote `country: 'NO'` and `vlan: '010'`), so files
written by a program are safe; files typed by hand are where it goes wrong.

None of these is an error. The file loads, the script runs, and the value is wrong. That is why one of the
tickets in `py-troubleshooting` is a YAML file that "loads wrong".

<details class="deeper"><summary>Going deeper: inside PyYAML's guessing, the resolver</summary>

The part of PyYAML that guesses a plain value's type is called the **resolver**. It is not mysterious: it is
a short list of regular expressions (text patterns) in PyYAML's source file `resolver.py`, one list per type,
tried against every value written without quotes. The first pattern that matches decides the type. If none
matches, the value is a string. Reading the list explains the traps table above, line by line.

- **Booleans.** The pattern is the words `yes`, `no`, `true`, `false`, `on` and `off`, each written three ways:
  all lowercase, capitalized, and all uppercase. That is why `NO`, `No` and `no` all load as `False`, and why
  `nO` stays a string. The single letters `y` and `n` from the YAML 1.1 type page are missing from PyYAML's
  pattern, which is why `y: 1` gave the key `"y"`.
- **Integers.** One alternative is a `0` followed by octal digits, the source of `010` becoming 8. Others
  are `0b` and binary digits, `0x` and hexadecimal digits, and digits with colons for base 60. Every
  alternative also allows underscores between digits, so a value typed as `1_000` loads as the number 1000.
- **Floats.** A number with a dot, so `3.10` is the float 3.1. `.inf` and `.nan` are floats too.
- **Null.** `~`, `null` in the three spellings, or nothing at all: a key with no value, such as
  `description:` with nothing after it, loads as `None`, not as an empty string.
- **Timestamps.** A value like `2002-12-14`, four digits, two, two, matches the timestamp pattern, and
  PyYAML's constructor turns a date with no time into a Python `datetime.date`. The YAML 1.1 timestamp type
  defines this, with `2002-12-14` as its own example of a date.

The last one bites in automation more than people expect. A change record with `date: 2002-12-14` loads as a
date object, not text. Python's `json` module has no rule for dates in its conversion table, so writing
that data on as JSON stops with a `TypeError`. Quote the date, or
convert it yourself.

Now compare the YAML 1.2 core schema, §10.3.2 of the specification. Its Boolean pattern is `true`, `True`,
`TRUE`, `false`, `False`, `FALSE`, and nothing else. Its integers are plain digits, `0o` followed by octal
digits, or `0x` followed by hexadecimal. There is no base 60, no underscore, no timestamp. Under those
rules, `NO`, `010`, `1:30` and `2002-12-14` would all have stayed as written, except `010`, which is the
decimal 10. This is what the specification means when it says 1.2 "removed many of the problematic
implicit typing recommendations".

Why does PyYAML still follow 1.1, years after YAML 1.2 appeared in 2009? Changing a
resolver changes what existing files mean, and every tool built on PyYAML would see its users' data shift
underneath it. If you need 1.2 behavior in Python, ruamel.yaml describes itself as "a YAML 1.2
loader/dumper package for Python", under the Massachusetts Institute of Technology (MIT) License, and it can
also round-trip a file while keeping its comments and key order. The labs use PyYAML, so the habit this lesson teaches stays the same: quote what must be text.

</details>

```show
title: The site that wasn't in Norway
text: "A sites.yaml file lists three offices by country code, without quotes. What does PyYAML give back for each?"
simplifies: "Three sites and one key; the grouping script is left out. sites-fixed.yaml is the same file with \"NO\" in quotes."
scene:
  - {type: terminal, host: "root@ctl: /tmp/apy", prompt: "#", from: "throwaway run on py-net ctl, PyYAML 6.0.2, Python 3.13.5"}
  - type: table
tables:
  "what the script gets":
    columns: [site, written, loaded as, type]
    rows:
      - [stockholm, "SE", "?", "?"]
      - [oslo, "NO", "?", "?"]
      - [copenhagen, "DK", "?", "?"]
simulate:
  - caption: "The file is plain YAML: each site has a line like country: SE, without quotes, because YAML doesn't need them."
    run:
      cmd: cat sites.yaml
      out: |
        stockholm:
          country: SE
        oslo:
          country: NO
        copenhagen:
          country: DK
      hl: {"country: NO": info}
  - caption: "Loaded, SE and DK stay strings. NO comes back as False: it matches YAML 1.1's rule for Booleans, which PyYAML follows. No error, no warning."
    run:
      cmd: python3
      out: |
        >>> sites = yaml.safe_load(open("sites.yaml"))
        >>> [(name, s["country"], type(s["country"]).__name__) for name, s in sites.items()]
        [('stockholm', 'SE', 'str'), ('oslo', False, 'bool'), ('copenhagen', 'DK', 'str')]
      hl: {"('oslo', False, 'bool')": bad}
    tables: {"what the script gets": {set: [[stockholm, "SE", "'SE'", str], [oslo, "NO", "False", bool], [copenhagen, "DK", "'DK'", str]]}}
    mark: {"what the script gets": {oslo: bad}}
  - caption: "A script that groups by country now puts Oslo in a group called False, and the Norway report is empty."
  - caption: "The fix is in the data: country: \"NO\", in quotes. Loaded again, Oslo's value is the string NO."
    run:
      out: |
        >>> fixed = yaml.safe_load(open("sites-fixed.yaml"))
        >>> fixed["oslo"]["country"], type(fixed["oslo"]["country"]).__name__
        ('NO', 'str')
      hl: {"('NO', 'str')": ok}
    tables: {"what the script gets": {set: [[oslo, "\"NO\"", "'NO'", str]]}}
    mark: {"what the script gets": {oslo: ok}}
```

```show
title: A tab in the indentation
text: "A two-line YAML file whose second line starts with a tab instead of spaces. Watch where PyYAML stops."
simplifies: "The traceback's 20 lines inside PyYAML are cut to its first and last lines; the error message itself is as printed."
scene: {type: terminal, host: "root@ctl: /tmp/apy", prompt: "#", from: "throwaway run on py-net ctl, PyYAML 6.0.2, Python 3.13.5"}
simulate:
  - caption: "cat -A shows what is invisible: ^I is the tab character, and $ marks each line's end. Line 1 is interfaces: with nothing after it; line 2 should be indented under it."
    run:
      cmd: cat -A tab.yaml
      out: |
        interfaces:$
        ^I- name: eth2$
      hl: {"^I": bad}
  - caption: "yaml.safe_load reads line 1 and then meets the tab. The YAML specification says tabs must not be used in indentation, so PyYAML raises a ScannerError and the script never gets the data."
    run:
      cmd: python3
      out: |
        >>> yaml.safe_load(open("tab.yaml"))
        Traceback (most recent call last):
          File "<stdin>", line 1, in <module>
          …
        yaml.scanner.ScannerError: while scanning for the next token
        found character '\t' that cannot start any token
          in "tab.yaml", line 2, column 1
      hl: {"found character '\\t' that cannot start any token": bad, "line 2, column 1": warn}
  - caption: "Unlike the type traps, this one is loud, and the message points at the exact place: line 2, column 1. Replace the tab with spaces and the file loads."
```

<details class="deeper"><summary>Going deeper: anchors, aliases and merge keys, writing shared settings once</summary>

An inventory repeats itself. Every FRR router logs in with the same user and the same platform; every
switch in a site shares a set of servers. Copying those lines into each entry works until one copy is
changed and the others aren't. YAML has a way to write a value once and refer to it.

An **anchor**, `&name`, labels a node: a value, a mapping or a list. An **alias**, `*name`, later in the
file, means "the same node again". The specification (§3.2.2.2) says an alias "refers to the most recent"
node with that anchor, and that anchor names are "a serialization detail" thrown away once the file is
loaded. The script never sees the names, only the data. In PyYAML both places then hold the very same
Python object, as its documentation's example with one sword in both hands shows. Change it through one
key and the other key sees the change too.

An alias copies a whole node. Often you want "everything in the shared settings, plus a few of my own".
That is the **merge key**, `<<`, a YAML 1.1 type described on yaml.org's type list. Its value is a mapping,
usually an alias, whose keys "should be inserted into the current map", "unless the key already exists in
it". With a list of mappings, `<< : [*A, *B]`, they merge in order, and "keys in mapping nodes earlier in the
sequence override keys specified in later mapping nodes". The keys written in the entry itself always win.

Here is the idea with this module's own settings, the user and platform `py-net-scale` keeps in its `frr`
group:

```yaml
frr_login: &frr
  platform: linux
  username: netops
r2:
  <<: *frr
  hostname: 192.168.0.2
```

Loaded with PyYAML, `r2` has all three keys. PyYAML's `SafeConstructor` handles `<<`, so `safe_load` merges
it; the `<<` key itself doesn't appear in the result.

Two cautions. First, the merge key belongs to the YAML 1.1 type list. YAML 1.2's own schemas, in chapter
10 of the specification, don't include it, so a strict 1.2 reader may treat `<<` as an ordinary key named
`<<`. Second, tools often have their own way to share settings, and it is usually clearer. Nornir's groups
and defaults in `py-net-scale` do the same job by design: a host looks in its own entry, then its groups,
then the defaults. Use the tool's mechanism when it has one; use anchors for repetition inside one file.

</details>

<details class="deeper"><summary>Going deeper: duplicate keys and files with several documents</summary>

The YAML specification is strict about keys: a mapping is a set of pairs "with the restriction that each of
the keys is unique", and it lists a non-unique key as a reason for loading to fail (§3.2.1.1, §3.3).
PyYAML doesn't check. Its constructor stores each pair in turn, `mapping[key] = value`, so a key written
twice silently keeps the last value. It is the same behavior as Python's `json` module, and the same trap:
a long inventory where someone added a second `r2:` entry further down loads without a word, with only the
second one.

That makes duplicate keys a good thing for a check script to catch. For JSON, the `object_pairs_hook`
parameter of `json.load` receives each object as a list of pairs before it becomes a dictionary, and the
`json` documentation names it as the way to change the repeated-name behavior: a hook that raises an error
when a name appears twice turns the silent overwrite into a loud one. For YAML, a linting tool run before
the script does the same.

A YAML file can also hold more than one **document**. The specification says three dashes, `---`,
separate directives from a document's content and so start a new document, and three dots, `...`, end one
"without starting a new one". Ansible's YAML guide notes that any YAML file "can optionally begin with
`---` and end with `...`", which is why so many playbooks start with that line. `yaml.safe_load`
reads one document. `yaml.safe_load_all` reads a whole stream and, in PyYAML's words, "returns a sequence of
Python objects corresponding to the documents in the stream", one per document, which a loop can take one
at a time. That suits a log or a capture written as a series of records.

</details>

```quiz
question: "An inventory.yaml has `vlan: 0100` for one switch, and your script configures that VLAN. What does the switch get?"
choices:
  - text: "VLAN 64, because PyYAML reads a leading 0 as octal: 1×64"
    correct: true
    why: "Under YAML 1.1, which PyYAML follows, 0100 is base 8, which is 64; write vlan: 100, or quote it if it must be text."
  - text: "VLAN 100, because YAML ignores leading zeros"
    why: "That's the YAML 1.2 core schema's rule, but PyYAML implements YAML 1.1, where a leading 0 means octal."
  - text: "Nothing: the file fails to load"
    why: "It loads without complaint; the value is just not the one you meant, which is what makes this trap dangerous."
```

```quiz
question: "A YAML file has `base: &b {username: netops, conn_timeout: 5}`, and r2's entry is `<<: *b` followed by `conn_timeout: 10`. What does safe_load give for r2's conn_timeout?"
choices:
  - text: "10, because keys written in the entry itself win over merged ones"
    correct: true
    why: "The YAML 1.1 merge key inserts the shared keys unless the key already exists in the current mapping, and PyYAML's SafeConstructor applies it that way."
  - text: "5, because the merged mapping is read first"
    why: "Merged keys only fill in what the entry doesn't already say; the entry's own conn_timeout stays."
  - text: "An error, because conn_timeout appears twice"
    why: "A merge isn't a duplicate key. And even a real duplicate key loads without error in PyYAML, keeping the last value."
```

## Jinja2: from facts to configuration

The data says what r1 should be. The router needs configuration lines it understands. A **template**
joins the two: the configuration written once, with holes where the facts go. Think of a form letter: the
text is fixed, and "Dear {name}" is filled in per person. Jinja2's documentation puts it simply: "A Jinja
template is simply a text file", and it can generate any text format.

Jinja2 has three kinds of markup:

- `{{ … }}` is an **expression**: print a value into the output. `{{ hostname }}` prints `r1`.
- `{% … %}` is a **statement**: logic, such as a loop, `{% for i in interfaces %}` … `{% endfor %}`, or a
  test, `{% if … %}` … `{% endif %}`.
- `{# … #}` is a **comment**, left out of the output.

A **filter** changes a value on its way out, after a pipe sign: `{{ hostname | upper }}` prints `R1`, and
`{{ i.description | default("unused") }}` prints `unused` when the description is missing. `i.description`
is Jinja's short way of writing `i["description"]`.

Here is a template, `frr.conf.j2`, for the FRRouting (FRR) configuration of any router described like r1:

```text
hostname {{ hostname }}
interface lo
 ip address {{ loopback }}/32
{% for i in interfaces %}
interface {{ i.name }}
 description {{ i.description }}
 ip address {{ i.address }}
{% endfor %}
router bgp {{ asn }}
{% for n in neighbors %}
 neighbor {{ n.address }} remote-as {{ n.remote_as }}
{% endfor %}
```

### How Python renders a template

The `jinja2` package does it in three steps: make an `Environment` (the engine and its settings), load the
template from it, and call `render` with the data. With r1's dictionary from either file, the result is
(rendered with Jinja2 3.1.6 for this lesson, with the two settings explained below turned on):

```text
hostname r1
interface lo
 ip address 10.255.0.1/32
interface eth2
 description to r2
 ip address 10.0.1.0/31
router bgp 65001
 neighbor 10.0.1.1 remote-as 65002
```

Two settings matter for configuration files. By default Jinja2 keeps the line break after every `{% … %}`
tag, so the output has empty lines where the loops were. `trim_blocks` removes "the first newline after a
template tag", and `lstrip_blocks` removes the spaces before a tag on its line. Both are off by default;
FRR doesn't mind blank lines, but a diff of two configurations does.

<details class="deeper"><summary>Going deeper: whitespace by hand, and what the loop knows</summary>

`trim_blocks` and `lstrip_blocks` change the whole environment. Sometimes one tag needs different
treatment, and Jinja2 lets you mark that on the tag itself.

A **minus sign** inside the delimiter strips whitespace on that side: `{%-` removes the spaces and line
breaks before the tag, `-%}` those after it, and the same works on `{{- … -}}` and comments. The template
documentation's example is a loop written `{% for item in seq -%}`, `{{ item }}`, `{%- endfor %}` on three
lines; over the numbers 1 to 9 it yields "all elements without whitespace between them", `123456789`. A
**plus sign** at the start of a block, `{%+`, does the opposite: it turns `lstrip_blocks` off for that one
tag, so its indentation is kept.

One more default surprises people writing configuration files. Jinja2 strips "a single trailing newline"
from the end of the template, so the rendered text ends without a final line break even when the template
file had one. When the output should end the way the template does, the environment setting
`keep_trailing_newline=True` keeps it.

Inside a `for`, Jinja2 provides a variable called `loop` that knows where the loop is. `loop.index` counts
from 1 and `loop.index0` from 0; `loop.first` and `loop.last` are true on the first and last pass;
`loop.length` is the number of items; `loop.previtem` and `loop.nextitem` are the neighbors. These solve
small formatting problems without changing the data. A list that needs commas between its items, but not
after the last one, is `{{ n.address }}{% if not loop.last %}, {% endif %}`. The `join` filter does the same
for a plain list: `{{ servers | join(", ") }}`.

Finally, `default` has a detail worth knowing. Its full form is `default(value, default_value='',
boolean=False)`. As written in the lesson, `default("unused")` only fills in a description that is
*undefined*, a key that doesn't exist. A key that exists with an empty string still prints nothing. To
replace empty values too, give the third argument: `default("unused", true)`. Which one you want depends on
the data: a missing key may be a mistake, while an empty one may be deliberate.

</details>

The second setting is the dangerous one. A variable the data doesn't have is **undefined**, and Jinja2's
default is to "evaluate to an empty string if printed". Misspell `{{ asn }}` as `{{ as_number }}` and the
line renders as `router bgp` with nothing after it: no error, a broken configuration. Making the
environment with `undefined=StrictUndefined`, which "barks on print", turns that into an error that names
the missing variable (measured: `'as_number' is undefined`). Templates for devices should be strict.

Jinja2 knows nothing about YAML or JSON. It fills text. Put a Jinja expression in a YAML file, as Ansible
playbooks do, and YAML reads it first: `description: {{ name }}` is a YAML error, because `{` starts a
mapping, and `description: "{{ name }}"` in quotes is fine. `auto-iac-templates` renders FRR configuration
from YAML with Ansible this way.

<details class="deeper"><summary>Going deeper: escaping, the other kinds of undefined, and who may write a template</summary>

Jinja2 renders web pages as well as configuration, and web pages have a danger configuration files
don't. If a page
prints a visitor's text straight into its HyperText Markup Language (HTML), a visitor can type markup or a
script and the page will show or run it for every other visitor, the attack called cross-site scripting
(XSS). The defense is **escaping**: printing `<` as `&lt;` and so on, so the text shows as text. Jinja2's
introduction lists autoescaping as a feature for HTML templates, "to prevent XSS from untrusted user input".

For router configuration, escaping would be wrong: an `&` or a `<` in a description must reach the router
as it is. Jinja2's default suits us: "The default configuration is no automatic escaping". The `autoescape`
setting of `Environment` turns it on, or it can be a function that decides per template name, so one
environment can escape `.html` files and leave `.j2` configuration alone. The application programming interface (API) documentation warns that
"in future versions of Jinja we might enable autoescaping by default", so a configuration project that
depends on no escaping does well to say `autoescape=False` explicitly.

The lesson met two ways to treat a missing variable: the default `Undefined`, which prints nothing, and
`StrictUndefined`, which "barks on print and iteration as well as boolean tests and all kinds of
comparisons". Jinja2 has two more:

- `DebugUndefined` prints the missing expression itself, braces and all: `{{ as_number }}` renders as
  `{{ as_number }}`. The output is wrong, but visibly, which helps when you are writing a template and want
  to see every hole at once.
- `ChainableUndefined` lets you go deeper into something missing, `foo.bar['baz']`, without an error, and
  prints an empty string. It is the most forgiving of all, and so the least suited to device configuration.

For templates that feed routers, `StrictUndefined` is still the answer; `DebugUndefined` is a tool for the
desk.

Who writes the templates matters too. Jinja2's introduction says templates "are compiled to optimized
Python code just-in-time and cached". A template is a small program, and the `Environment` keeps up to 400
compiled templates by default (`cache_size`), checking each time whether the file changed (`auto_reload`).
The API documentation suggests most applications "create one Environment object" at the start and load
every template from it, which is what the rendering example above does. Because a template is a program,
the templates in your project should be treated like code: reviewed and kept in version control.

When people outside your team must write templates, Jinja2 offers a `SandboxedEnvironment`. Its
documentation says it "can be used to render untrusted templates": attribute access, method calls and
operators can be intercepted and refused. It is also frank that "the sandbox alone is not a solution for
perfect security". A small template can still render "a very large amount of output", so the documentation
recommends limits on processor time and memory, and it reminds you to pass a template only the data it
needs. For the labs, the templates are yours and the sandbox isn't needed; it is worth knowing it exists
before you build a tool that lets others upload templates.

</details>

```show
title: Rendering r1's configuration
text: "frr.conf.j2 and r1's data from r1.yaml, rendered at the >>> prompt; then a misspelt variable, first with Jinja2's default and then with StrictUndefined."
simplifies: "The imports and the yaml.safe_load line are left out; the rendered text is as printed."
scene: {type: terminal, host: "root@ctl: /tmp/apy", prompt: "#", from: "throwaway run on py-net ctl, Jinja2 3.1.6, Python 3.13.5"}
simulate:
  - caption: "The environment is made with trim_blocks and lstrip_blocks, so the {% %} lines leave no empty lines behind."
    run:
      cmd: python3
      out: |
        >>> env = Environment(loader=FileSystemLoader("."), trim_blocks=True, lstrip_blocks=True)
        >>> print(env.get_template("frr.conf.j2").render(r1))
      hl: {"trim_blocks=True, lstrip_blocks=True": info}
  - caption: "Plain text is copied as it is; each {{ }} is filled in from r1's data. The for loop over interfaces runs once, for eth2."
    run:
      out: |
        hostname r1
        interface lo
         ip address 10.255.0.1/32
        interface eth2
         description to r2
         ip address 10.0.1.0/31
      hl: {"interface eth2": ok}
  - caption: "{{ asn }} prints 65001, and the neighbors loop runs once, filling in n.address and n.remote_as."
    run:
      out: |
        router bgp 65001
         neighbor 10.0.1.1 remote-as 65002
      hl: {"router bgp 65001": ok, "neighbor 10.0.1.1 remote-as 65002": ok}
  - caption: "Now a misspelt name, {{ as_number }}. The data has no such key, and the default environment prints it as nothing: router bgp alone, no error."
    run:
      out: |
        >>> env.from_string("router bgp {{ as_number }}").render(r1)
        'router bgp '
      hl: {"'router bgp '": bad}
  - caption: "With undefined=StrictUndefined the same template stops with an error that names the missing variable. Templates for devices should be strict."
    run:
      out: |
        >>> strict = Environment(undefined=StrictUndefined)
        >>> strict.from_string("router bgp {{ as_number }}").render(r1)
        Traceback (most recent call last):
          …
        jinja2.exceptions.UndefinedError: 'as_number' is undefined
      hl: {"'as_number' is undefined": ok}
```

```quiz
question: "A template line reads `ip address {{ loopback }}/32`, and one router's YAML file has no loopback key. With Jinja2's default settings, what is rendered?"
choices:
  - text: "ip address /32, with no error"
    correct: true
    why: "An undefined variable prints as an empty string by default; StrictUndefined would stop with an error naming loopback."
  - text: "An error saying loopback is undefined"
    why: "Only with undefined=StrictUndefined; the default undefined prints nothing."
  - text: "The line is left out of the output"
    why: "Jinja2 copies the rest of the line as written; only the expression's value is empty."
```

## Which format, when

| | JSON | YAML | Jinja2 |
|---|---|---|---|
| What it is | a data format | a data format | a template language |
| Written by | programs | people | people, once per kind of device |
| Read by | programs, and people at a pinch | people and programs | the template engine |
| Comments | no | yes, `#` | yes, `{# #}` |
| Main trap | strict rules break hand edits | plain values that load as another type | an undefined variable prints nothing |
| Python | `json` (standard library) | PyYAML, `yaml.safe_load` | `jinja2`, `Environment`, `render` |
| In this module | `py-net-basics`, `py-net-ssh`, `py-net-api` | `py-net-scale`'s inventory, `py-troubleshooting` | used in the Ansible labs, `auto-iac-templates` |

A good habit follows from the traps: when your script loads a file, check what it got before using it. A
line such as "if the country isn't a string, stop and say so" turns a silent wrong value into a clear error
on the first run.

<details class="deeper"><summary>Going deeper: checking what you loaded, before it reaches a router</summary>

Every trap in this lesson has the same shape: the parser did its job, and the data still wasn't what the
script assumed. JSON's parser can't know that `"asn": "65001"` in quotes was meant as a number. YAML's
resolver can't know that `NO` meant Norway. Jinja2 can't know that a missing key was a mistake. Only the
script knows what it expects, so the script is the place to check.

A check has three layers, from cheap to thorough.

**Is it there?** Before a template runs, confirm that each fact it uses exists: every router has a
`hostname`, an `asn`, a `loopback`. `StrictUndefined` catches this at render time; checking right after
loading catches it earlier, with a message in your words ("r4 has no asn") instead of the template's.

**Is it the right type?** Python's `isinstance(value, int)` asks whether a value is a whole number, and
`isinstance(value, str)` whether it is text. This is the check that catches the YAML traps: a `country` that
is `False`, a `vlan` that is not the number written, a `version` that became a float. One caution about
Booleans: Python's documentation says "Booleans are a subtype of integers", so
`isinstance(True, int)` is true. A check for "a whole number" that must refuse `on` and `off` should also test that the value isn't a `bool`.

**Is the value sensible?** Types aren't enough for network data. An address is a string, but not every
string is an address. Python's standard `ipaddress` module checks the shape for you:
`ipaddress.ip_address("10.255.0.1")` returns an address object, and the documentation says a `ValueError`
"is raised if address does not represent a valid IPv4 or IPv6 address". For an interface address with its
prefix, like r1's `10.0.1.0/31`, `ipaddress.ip_interface` accepts it, and its `.ip` and `.network`
attributes give the two halves. `ipaddress.ip_network` is stricter: by default it raises a `ValueError` if
"the network has host bits set", so it refuses a host address where a network was meant. Ranges matter too:
a VLAN number or an AS number must fall in the range your design uses.

Where should the checks live? In a short function the script calls right after `json.load` or
`yaml.safe_load`, one that either returns clean data or stops with a list of everything wrong. Stopping
before any connection is opened is the point: a bad value found on your desk costs a minute, and the same
value pushed to twenty routers costs an evening. The troubleshooting lab in this module, `py-troubleshooting`,
has a ticket with exactly this kind of fault: a YAML file that loads wrong.

</details>

```show
title: "Each format's trap, and the check that catches it"
text: "The table's main traps, each with what goes wrong in this lesson's examples and the habit that stops it."
simplifies: "One trap per format; the sections above have the full examples and their output."
scene: {type: table}
tables:
  traps:
    columns: [format, trap, check]
    rows:
      - [JSON, a hand edit breaks it, "?"]
      - [YAML, "NO loads as False", "?"]
      - [Jinja2, a misspelt name prints nothing, "?"]
simulate:
  - caption: "JSON's strict rules are its strength for programs: a trailing comma from a hand edit and json.load stops. Generate JSON, don't type it."
    tables: {traps: {set: [[JSON, a hand edit breaks it, let programs write it]]}}
    mark: {traps: {JSON: ok}}
  - caption: "YAML's plain values can load as another type: Norway's code NO became False. Quote such values, and check the type you got."
    tables: {traps: {set: [[YAML, "NO loads as False", "quote it, check the type"]]}}
    mark: {traps: {YAML: warn}}
  - caption: "A misspelt variable in a template renders as nothing by default. StrictUndefined turns it into an error at render time."
    tables: {traps: {set: [[Jinja2, a misspelt name prints nothing, StrictUndefined]]}}
    mark: {traps: {Jinja2: ok}}
```

```quiz
question: "A template renders a BGP line as `neighbor  remote-as 65002`, with the address missing and no error. Which trap is it, and which check catches it?"
choices:
  - text: "Jinja2's: a misspelt or missing variable renders as nothing by default; StrictUndefined makes it an error at render time"
    correct: true
    why: "The template engine printed an empty string where the name should be. With StrictUndefined the render stops and names the variable."
  - text: "YAML's: the address loaded as another type"
    why: "A value of the wrong type still prints something. Here nothing printed at all, the sign of a name the template couldn't find."
  - text: "JSON's: the facts file has a trailing comma"
    why: "Then json.load would have stopped with an error before any template ran."
```

## Summary

- JSON and YAML write down the same data, dictionaries, lists and single values, as text. Jinja2 is not a data format: it is text with holes that are filled from the data.
- JSON is strict so that every program reads it the same way. Names and strings take double quotes, the last item has no comma after it, numbers have no leading zeros, and there are no comments.
- Python's JSON reader turns objects into dictionaries and arrays into lists. When a name is repeated, it keeps the last value and gives no warning.
- YAML lets you leave out the quotes, so the parser guesses each value's type from how it looks. PyYAML guesses by the YAML 1.1 rules, where the bare word no is a Boolean and a leading 0 means octal.
- A YAML value that loads as the wrong type gives no error. The fix is to quote any value that must stay text.
- Load YAML with the safe loader. The plain loader can build any Python object that tags in the file ask for, so a crafted file could run code.
- By default Jinja2 prints nothing for a variable the data doesn't have, which leaves a broken configuration and no error. The strict setting turns that into an error that names the variable.
- Check what you loaded before you use it: is each value there, is it the right type, and is it sensible?

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Parse | to read text in a format and build the data it describes | Concepts for this lesson |
| Serialize | to write data out as text in a format; Python calls it dumping | Concepts for this lesson |
| Object, mapping | what JSON and YAML call a dictionary | Concepts for this lesson |
| Array, sequence | what JSON and YAML call a list | Concepts for this lesson |
| Scalar | a single value: a string, a number, a Boolean or null | Concepts for this lesson |
| Safe loader | the PyYAML loader that builds only plain values, never arbitrary Python objects | How Python reads YAML |
| Octal | base 8, which YAML 1.1 assumes for a number that starts with 0 | The YAML traps: values that load as something else |
| Template | text with placeholders and simple logic, filled in from data | Jinja2: from facts to configuration |
| Expression | the Jinja2 markup that prints a value into the output | Jinja2: from facts to configuration |
| Statement | the Jinja2 markup for logic, such as a loop or a test | Jinja2: from facts to configuration |
| Filter | changes a value on its way into the output | Jinja2: from facts to configuration |
| Undefined | a variable the data doesn't have; by default Jinja2 prints it as an empty string | How Python renders a template |

## Check your understanding

1. A colleague's `peers.json` fails to load with an error at line 12, column 3. Line 11 ends `"asn": 65002,`
   and line 12 is `}`. What is wrong, and why does JSON care when YAML wouldn't?

   <details class="deeper"><summary>Answer</summary>

   A trailing comma after the last entry of an object. RFC 8259's grammar allows a comma only between
   values, so a strict parser stops there. JSON is strict on purpose: every program reads it the same way.

   </details>

2. What does `json.loads('{"state": "up", "state": "down"}')` return in Python, and why might another
   language's parser disagree?

   <details class="deeper"><summary>Answer</summary>

   `{"state": "down"}`: Python's `json` keeps the last value for a repeated name. RFC 8259 only says names
   SHOULD be unique and that software receiving a repeat behaves unpredictably, so another parser may keep
   the first, or refuse the object.

   </details>

3. A YAML file has `enabled: on`, `vlan: 010` and `name: core-01`. What do they load as with PyYAML?

   <details class="deeper"><summary>Answer</summary>

   `True`, `8` and the string `"core-01"`. `on` is a YAML 1.1 Boolean, and a leading 0 makes `010` octal;
   `core-01` doesn't look like a number or a Boolean, so it stays text.

   </details>

4. Why is `yaml.safe_load` the right call for an inventory file a colleague sent you, and `yaml.load` the
   wrong one?

   <details class="deeper"><summary>Answer</summary>

   `yaml.load` can build arbitrary Python objects from tags in the file, so a crafted file could run code.
   `safe_load` only builds plain values (dictionaries, lists, strings, numbers), which is all an inventory
   needs.

   </details>

5. A rendered configuration has a line `neighbor  remote-as 65002`, with two spaces and no address. What
   happened in the template, and what setting would have caught it?

   <details class="deeper"><summary>Answer</summary>

   The expression for the address names a variable the data doesn't have (a typo, or a missing key), and
   Jinja2's default undefined printed it as an empty string. `undefined=StrictUndefined` makes that an
   error that names the variable.

   </details>

## Where you'll see this

- `py-net-basics`: reading a JSON file of routers with `json.load` and writing a report.
- `py-net-ssh`: asking FRR for JSON and reading it with `json.loads` instead of scraping text.
- `py-net-api`: JSON request and response bodies of an API over the Hypertext Transfer Protocol (HTTP).
- `py-net-scale`: a YAML inventory of hosts for Nornir.
- `py-net-netconf`: Extensible Markup Language (XML), the format the Network Configuration Protocol (NETCONF) speaks, a fourth one.
- `py-troubleshooting`: a YAML file that loads wrong.
- `auto-iac-templates`: Jinja2 templates rendering FRR configuration from YAML, with Ansible.

## Reference

- Douglas Crockford, ["The Discovery of JSON"](https://nofluffjuststuff.com/blog/douglas_crockford/2008/01/the_discovery_of_json), 2008: discovered in the spring of 2001, "identified it, gave it a name, and showed how it was useful"; founder and CTO of State Software (Introduction).
- Douglas Crockford, ["RFC 4627: The application/json Media Type for JavaScript Object Notation (JSON)"](https://www.rfc-editor.org/rfc/rfc4627.html), July 2006: derived from JavaScript's object literals; design goals "minimal, portable, textual, and a subset of JavaScript" (§1, JSON). [RFC 8259](https://www.rfc-editor.org/info/rfc8259), December 2017: Internet Standard, STD 90, replaces RFC 7159, JSON also described in ECMA-404 (§1.2, JSON, Introduction).
- [RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format](https://www.rfc-editor.org/rfc/rfc8259.html): §2 the grammar (no comments) and insignificant whitespace, §3 values and the lowercase literal names, §4 objects ("SHOULD be unique", unpredictable behavior on repeats), §5 arrays, §6 numbers (no leading zeros, no `Infinity` or `NaN`), §7 strings in quotation marks, §8.1 UTF-8 (JSON).
- [Python Standard Library: json](https://docs.python.org/3/library/json.html): `load`, `loads`, `dump`, `dumps` and `indent`; the conversion table; repeated names ("ignores all but the last name-value pair"); `NaN` and `Infinity` accepted outside the specification (how Python reads JSON).
- [YAML Ain't Markup Language version 1.2.2](https://yaml.org/spec/1.2.2/): §1.2 the 1.2 goal of a strict superset of JSON; §6.1 "tab characters must not be used in indentation"; §6.6 comments; §10.2 the JSON schema and §10.3 the core schema (Booleans `true`/`false`, octal `0o`, decimal and hexadecimal integers) (YAML, traps).
- [YAML 1.1 types: Boolean](https://yaml.org/type/bool.html) and [Integer](https://yaml.org/type/int.html): the 1.1 rules for `yes`/`no`/`on`/`off`, base 8 with a leading 0, base 60 with colons (traps).
- [PyYAML](https://pyyaml.org/wiki/PyYAML): "a complete YAML 1.1 parser" (traps).
- [PyYAML Documentation](https://pyyaml.org/wiki/PyYAMLDocumentation): `yaml.load` "is as powerful as `pickle.load`", `safe_load` "cannot construct an arbitrary Python object", `safe_dump` (how Python reads YAML). Every value in the traps table, the `%YAML 1.2` result and `safe_dump`'s quoting were measured with PyYAML 6.0.2 on Python 3.13.5 in the labs' Debian 13 image.
- [Jinja Template Designer Documentation](https://jinja.palletsprojects.com/en/stable/templates/): "A Jinja template is simply a text file"; delimiters `{% %}`, `{{ }}`, `{# #}`; variables and the attribute shorthand; filters after `|` and the built-in `upper` and `default`; `for` and `if`; undefined variables "evaluate to an empty string if printed"; whitespace control, `trim_blocks` and `lstrip_blocks` (Jinja2).
- [Jinja API](https://jinja.palletsprojects.com/en/stable/api/): `Environment`, `get_template`, `render`; `StrictUndefined` "barks on print and iteration"; the default `Undefined` (how Python renders a template). The rendered configuration and the `StrictUndefined` message were measured with Jinja2 3.1.6.
- [Ansible: YAML Syntax, Gotchas](https://docs.ansible.com/ansible/latest/reference_appendices/YAMLSyntax.html#gotchas): quoting a value that starts with `{{` (Jinja2 inside YAML).
- [FRR User Guide: BGP, Displaying BGP information](https://docs.frrouting.org/en/latest/bgp.html#displaying-bgp-information): `show bgp summary json`, whose keys (`ipv4Unicast`, `peers`, `state`) were measured on FRR 10.4.1 (parsing a router's JSON answer).
- [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259.html), interoperability details: §1 an object is "an unordered collection"; §4 libraries "differ" on exposing member order; §6 IEEE 754 binary64 and the interoperable integer range [-(2\*\*53)+1, (2\*\*53)-1]; §7 the characters that must be escaped and the G clef surrogate pair; §8.1 "MUST NOT add a byte order mark"; §9 limits on size, depth, range and precision (numbers, strings, key order).
- [Python Standard Library: json](https://docs.python.org/3/library/json.html), options: `sort_keys` "useful for regression tests", `separators`, `ensure_ascii`, `parse_float` with `decimal.Decimal`, `parse_int` and its 3.11 length limit, `allow_nan` and `parse_constant`, `object_pairs_hook`, order preserved by default, non-string keys, the byte order mark `ValueError`, and `python -m json.tool` with `--sort-keys` (`python -m json` from 3.14) (numbers, strings, key order, duplicate keys).
- [Python Standard Library: Built-in Types](https://docs.python.org/3/library/stdtypes.html): "Integers have unlimited precision"; floats "usually implemented using double in C"; "Booleans are a subtype of integers" (numbers, checking what you loaded).
- [Python Standard Library: ipaddress](https://docs.python.org/3/library/ipaddress.html): `ip_address` and its `ValueError`, `ip_interface` with `.ip` and `.network`, `ip_network` refusing host bits by default (checking what you loaded).
- [YAML 1.2.2](https://yaml.org/spec/1.2.2/), further sections: §1.1 the seven design goals in priority order, readability by humans first; §1.2 the first YAML framework in Perl in 2001 and YAML 1.0 published in early 2004 by Clark Evans, Oren Ben-Kiki and Ingy döt Net; §1.2 history (1.1 in 2005, 1.2 in 2009, 1.2.2 in October 2021) and "removed many of the problematic implicit typing recommendations"; §2.2 `---` and `...`; §3.2.1.1 unique keys; §3.2.2.2 anchors and aliases; §8.1 literal `|` and folded `>` block scalars, chomping (strip, clip, keep); §10.3.2 the core schema's patterns (block scalars, resolver, anchors, duplicate keys, Introduction).
- [YAML 1.1 types: Merge Key](https://yaml.org/type/merge.html) and [Timestamp](https://yaml.org/type/timestamp.html): `<<` inserts keys "unless the key already exists", earlier mappings in a list win; `2002-12-14` as a date (anchors, resolver).
- PyYAML source, version 6.0.2: [resolver.py](https://github.com/yaml/pyyaml/blob/6.0.2/lib/yaml/resolver.py), the implicit patterns for Booleans, integers (with `_`, `0b`, leading `0`, base 60), floats, null, merge and timestamps; [constructor.py](https://github.com/yaml/pyyaml/blob/6.0.2/lib/yaml/constructor.py), `mapping[key] = value` with no duplicate check, `flatten_mapping` for `<<` in `SafeConstructor`, dates built as `datetime.date` (resolver, anchors, duplicate keys).
- [PyYAML: yaml.load(input) Deprecation](https://github.com/yaml/pyyaml/wiki/PyYAML-yaml.load(input)-Deprecation): unsafe "since 2006", CVE-2017-18342, the `BaseLoader`, `SafeLoader`, `FullLoader` and `UnsafeLoader` descriptions; [PyYAML CHANGES](https://github.com/yaml/pyyaml/blob/main/CHANGES): 5.1 deprecates bare `yaml.load`, 5.4 fixes CVE-2020-14343, 6.0 (2021-10-13) "always require `Loader` arg" (history of yaml.load).
- [PyYAML Documentation](https://pyyaml.org/wiki/PyYAMLDocumentation), further: explicit tags `!!int`, `!!float`; anchors `&` and aliases `*` building one shared object; `load_all` and `safe_load_all` for several documents (history of yaml.load, anchors, documents).
- [ruamel.yaml on PyPI](https://pypi.org/project/ruamel.yaml/): "a YAML 1.2 loader/dumper package for Python", round-trip of comments and key order, MIT License (resolver).
- [Ansible: YAML Syntax](https://docs.ansible.com/ansible/latest/reference_appendices/YAMLSyntax.html): files "can optionally begin with `---` and end with `...`" (documents).
- Jinja2, further: [Template Designer Documentation](https://jinja.palletsprojects.com/en/stable/templates/), whitespace control with `-` and `+`, the stripped trailing newline, the `loop` variables, `default(value, default_value='', boolean=False)`, `join`, and "The default configuration is no automatic escaping"; [API](https://jinja.palletsprojects.com/en/stable/api/), `autoescape`, `keep_trailing_newline`, `cache_size` 400, `auto_reload`, one shared `Environment`, `DebugUndefined` and `ChainableUndefined`; [Introduction](https://jinja.palletsprojects.com/en/stable/intro/), templates "compiled to optimized Python code" and autoescaping against XSS; [Sandbox](https://jinja.palletsprojects.com/en/stable/sandbox/), "render untrusted templates" and its security considerations (whitespace, escaping and sandbox).
