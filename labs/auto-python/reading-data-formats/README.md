# JSON, YAML and Jinja2: the formats automation reads and writes

## Before you start

- `py-primer`: what a script is, and the four shapes of data (strings, numbers, lists and dictionaries)
  this lesson writes down three ways.

## The big picture

A script needs data to work on: a list of routers, their addresses, the BGP (Border Gateway Protocol)
peers each should have. That data lives in files, and a router answers in a format too. Three formats
cover nearly everything in this subject:

- **JavaScript Object Notation (JSON)**, what routers and web services answer in, and what a program
  writes when another program will read it.
- **YAML**, its name a recursive joke, "YAML Ain't Markup Language": the same data written for people
  to edit by hand. Ansible playbooks, inventories and most tools' settings are YAML.
- **Jinja2**, a template language: text with holes in it, filled from the data. It turns a router's
  facts into that router's configuration.

This lesson follows one router's facts through all three, then shows how Python reads each, and where
each one bites. Nothing here runs; `py-net-basics` and `py-net-ssh` read JSON, and `py-troubleshooting` has a
YAML file that loads wrong.

```mermaid
flowchart LR
  J["r1.json<br/>(for programs)"] -->|json.load| D["Python dictionary<br/>hostname, asn, interfaces, neighbors"]
  Y["r1.yaml<br/>(for people)"] -->|yaml.safe_load| D
  D -->|template.render| C["r1's configuration<br/>(text for FRR)"]
  T["frr.conf.j2<br/>(Jinja2 template)"] --> C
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

## JSON: strict, so programs agree

JSON is defined in RFC 8259 (a Request for Comments, the Internet's standards documents). Its whole
grammar fits on a page, and that is its strength: every program that reads JSON reads the same thing.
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

```show
title: Parsing a router's JSON answer
text: A script asks r1 for its BGP summary as JSON and picks out one peer's state.
simplifies: The router's answer is cut to three keys, and logging in is one step; the summary's real keys are ipv4Unicast, peers and state, as measured on FRR 10.4.1.
stage:
  nodes:
    script: {at: [60, 140], icon: "🐍", label: check.py}
    r1: {at: [460, 140], kind: router}
  links: [script-r1]
tables:
  "the script's variables":
    columns: [name, value]
    rows: []
simulate:
  - caption: The script asks r1 for show bgp summary json. What comes back is text, a long string of braces, quotes and colons.
    send: [{from: script, to: r1, label: "show bgp summary json", color: "#1c7ed6"}, {from: r1, to: script, label: "{\"ipv4Unicast\": …}", color: "#c2255c", at: 0.6}]
    tables: {"the script's variables": {set: [[text, "a str of JSON text"]]}}
  - caption: json.loads(text) parses it. The result is a dictionary of dictionaries; the text is no longer needed.
    tables: {"the script's variables": {set: [[data, "a dict with key ipv4Unicast"]]}}
  - caption: "The script follows the path data[\"ipv4Unicast\"][\"peers\"], a dictionary keyed by each peer's address."
    tables: {"the script's variables": {set: [[peers, "a dict: 10.0.1.1 → its facts"]]}}
  - caption: "peers[\"10.0.1.1\"][\"state\"] is the string Established. JSON's quotes made it a str, so the script compares it with another string."
    tables: {"the script's variables": {set: [[state, "'Established'"]]}}
  - caption: "If r1 had sent text that breaks a rule, json.loads would have raised an error naming the line and column, before the script used a wrong value."
    ports: {script:r1: {text: parsed, tone: ok}}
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

### How Python reads YAML

YAML isn't part of Python's standard library. The package most tools use, and the one in the labs, is
PyYAML, imported as `yaml`. Its `yaml.safe_load(f)` reads a file and returns the same dictionaries,
lists, strings and numbers as `json.load`: load `r1.yaml` and `r1.json` and you get equal dictionaries.

Use `safe_load`, never plain `yaml.load`, on a file someone else could have written. PyYAML's documentation
warns that `yaml.load` "is as powerful as `pickle.load` and so may call any Python function": YAML has tags
that ask the loader to build Python objects, so a crafted file could run code. `safe_load` "recognizes only
standard YAML tags and cannot construct an arbitrary Python object". `yaml.safe_dump(data)` writes data
back out as YAML.

```show
title: Two files, one dictionary
text: r1.json and r1.yaml say the same thing. Watch what Python makes of each, and what it writes back.
simplifies: The files are the ones above; reading the file from disk and the module imports are left out.
stage:
  nodes:
    j: {at: [60, 50], icon: "📄", label: r1.json}
    y: {at: [60, 240], icon: "📄", label: r1.yaml}
    py: {at: [320, 145], icon: "🐍", label: Python}
    out: {at: [580, 145], icon: "📝", label: "json.dumps output"}
  links: [j-py, y-py, py-out]
tables:
  "in Python":
    columns: [name, value]
    rows: []
simulate:
  - caption: "json.load reads r1.json. Every string was in double quotes and every number bare, so each value's type is written in the file."
    send: [{from: j, to: py, label: "json.load", color: "#1c7ed6"}]
    tables: {"in Python": {set: [[a, "dict: hostname 'r1', asn 65001, …"]]}}
  - caption: yaml.safe_load reads r1.yaml. No quotes anywhere, so PyYAML guesses each type from how the value looks; here every guess is right.
    send: [{from: y, to: py, label: "yaml.safe_load", color: "#1c7ed6"}]
    tables: {"in Python": {set: [[b, "dict: hostname 'r1', asn 65001, …"]]}}
  - caption: "a == b is True: two files, one dictionary. The comment line in the YAML file is gone; comments are for people and never reach the data."
    tables: {"in Python": {set: [["a == b", "True"]]}}
  - caption: "json.dumps(b, indent=2) writes the YAML's data as JSON. True would come out as true and None as null, JSON's own spellings."
    send: [{from: py, to: out, label: "JSON text", color: "#2b8a3e"}]
```

### The YAML traps: values that load as something else

Because plain strings need no quotes, the parser must guess each value's type from how it looks. `65001`
looks like a number, so it becomes one; `r1` doesn't, so it stays text. The guessing rules are where YAML
surprises people, and PyYAML guesses by the older rules.

PyYAML describes itself as "a complete YAML 1.1 parser". YAML 1.1's type rules, published on yaml.org,
read these as Booleans: `yes`, `no`, `on`, `off`, `true`, `false`, and the single letters `y` and `n`, each in several spellings. They
read a number that starts with `0` as octal (base 8), and numbers with colons, like `1:30`, as base 60.
YAML 1.2 dropped most of that: its core schema's Booleans are only `true` and `false` (any case), octal
needs `0o`, and base 60 is gone. But a tool using PyYAML still gets the 1.1 behaviour. Here is what PyYAML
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

```show
title: The site that wasn't in Norway
text: "A sites.yaml file lists three offices by country code. A script groups the routers by country."
simplifies: Three sites and one key; the grouping script is one step.
stage:
  nodes:
    file: {at: [60, 140], icon: "📄", label: sites.yaml}
    yaml: {at: [280, 140], icon: "⚙", label: yaml.safe_load}
    script: {at: [500, 140], icon: "🐍", label: group_by_country.py}
  links: [file-yaml, yaml-script]
tables:
  "what the script gets":
    columns: [site, "country as written", "country as loaded"]
    rows: []
simulate:
  - caption: "The file is read. Each site has a line like country: SE, written without quotes because YAML doesn't need them."
    send: [{from: file, to: yaml, label: "country: SE / NO / DK", color: "#1c7ed6"}]
  - caption: SE and DK don't look like anything special, so YAML keeps them as strings.
    tables: {"what the script gets": {set: [[stockholm, SE, "'SE'"], [copenhagen, DK, "'DK'"]]}}
  - caption: "NO matches the YAML 1.1 Boolean rule, so PyYAML turns it into False. No error, no warning."
    tables: {"what the script gets": {set: [[oslo, NO, "False"]]}}
  - caption: The script groups by country. Oslo's routers land in a group called False, and the Norway report is empty.
    send: [{from: yaml, to: script, label: "SE, False, DK", color: "#c92a2a"}]
    ports: {script:yaml: {text: "False ≠ 'NO'", tone: bad}}
  - caption: "The fix is in the data: country: \"NO\", in quotes. Loaded again, Oslo's value is the string NO, and the report is right."
    tables: {"what the script gets": {set: [[oslo, "\"NO\"", "'NO'"]]}}
    ports: {script:yaml: {text: fixed, tone: ok}}
```

```show
title: A tab in the indentation
text: A colleague's editor puts a tab before one line of r1.yaml. Watch where PyYAML stops.
simplifies: Measured with PyYAML 6.0.2 on a two-line file; the message is trimmed to its first lines.
stage:
  nodes:
    file: {at: [60, 140], icon: "📄", label: r1.yaml}
    yaml: {at: [300, 140], icon: "⚙", label: yaml.safe_load}
    script: {at: [540, 140], icon: "🐍", label: the script}
  links: [file-yaml, yaml-script]
tables:
  "the parser":
    columns: [line, holds, result]
    rows: []
simulate:
  - caption: "Line 1 is interfaces: with nothing after it. The parser expects the indented lines below to say what interfaces holds."
    send: [{from: file, to: yaml, label: "interfaces:", color: "#1c7ed6"}]
    tables: {"the parser": {set: [["1", "interfaces:", ok]]}}
  - caption: "Line 2 starts with a tab character, not spaces. The YAML specification says tabs must not be used in indentation."
    send: [{from: file, to: yaml, label: "⇥- name: eth2", color: "#c92a2a"}]
    tables: {"the parser": {set: [["2", "a tab, then - name: eth2", "stops"]]}}
  - caption: "PyYAML raises a ScannerError: found character '\\t' that cannot start any token, at line 2, column 1. The script never gets the data."
    send: [{from: yaml, to: script, label: ScannerError, color: "#c92a2a", drop: "no data"}]
  - caption: "Unlike the type traps this one is loud, and the message points at the exact place. Replace the tab with spaces and the file loads."
    tables: {"the parser": {set: [["2", "spaces, then - name: eth2", ok]]}}
```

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

The second setting is the dangerous one. A variable the data doesn't have is **undefined**, and Jinja2's
default is to "evaluate to an empty string if printed". Misspell `{{ asn }}` as `{{ as_number }}` and the
line renders as `router bgp` with nothing after it: no error, a broken configuration. Making the
environment with `undefined=StrictUndefined`, which "barks on print", turns that into an error that names
the missing variable (measured: `'as_number' is undefined`). Templates for devices should be strict.

Jinja2 knows nothing about YAML or JSON. It fills text. Put a Jinja expression in a YAML file, as Ansible
playbooks do, and YAML reads it first: `description: {{ name }}` is a YAML error, because `{` starts a
mapping, and `description: "{{ name }}"` in quotes is fine. `auto-iac-templates` renders FRR configuration
from YAML with Ansible this way.

```show
title: Rendering r1's configuration
text: The engine walks the template top to bottom and fills each hole from r1's dictionary.
simplifies: Only the BGP part of the template is followed; the interface loop works the same way.
stage:
  nodes:
    data: {at: [60, 50], icon: "🗂", label: "r1's dictionary"}
    tpl: {at: [60, 240], icon: "📄", label: frr.conf.j2}
    jinja: {at: [300, 145], icon: "⚙", label: Jinja2}
    out: {at: [540, 145], icon: "📝", label: r1's configuration}
  links: [data-jinja, tpl-jinja, jinja-out]
tables:
  "the output so far":
    columns: [line, text]
    rows: []
simulate:
  - caption: "render(r1) hands the engine the data. It reads the template from the top; plain text is copied as it is."
    send: [{from: tpl, to: jinja, label: "router bgp {{ asn }}", color: "#1c7ed6"}, {from: data, to: jinja, label: "asn: 65001", color: "#e8590c", at: 0.5}]
  - caption: "{{ asn }} is an expression. The engine looks up asn in the data and prints 65001."
    send: [{from: jinja, to: out, label: "router bgp 65001", color: "#2b8a3e"}]
    tables: {"the output so far": {set: [["1", "router bgp 65001"]]}}
  - caption: "{% for n in neighbors %} is a statement. It prints nothing itself; it repeats the lines up to endfor once per neighbor, with n as the current one."
    send: [{from: data, to: jinja, label: "1 neighbor", color: "#e8590c"}]
  - caption: "On the one pass, n.address and n.remote_as are filled in from the neighbor's dictionary."
    send: [{from: jinja, to: out, label: "neighbor 10.0.1.1 …", color: "#2b8a3e"}]
    tables: {"the output so far": {set: [["2", " neighbor 10.0.1.1 remote-as 65002"]]}}
  - caption: "Had the template said {{ as_number }}, the default engine would have printed nothing there and written router bgp alone. With StrictUndefined it stops with an error instead."
    ports: {jinja:out: {text: strict, tone: ok}}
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
- `py-net-api`: JSON request and response bodies of an HTTP API.
- `py-net-scale`: a YAML inventory of hosts for Nornir.
- `py-net-netconf`: Extensible Markup Language (XML), the format NETCONF speaks, a fourth one.
- `py-troubleshooting`: a YAML file that loads wrong.
- `auto-iac-templates`: Jinja2 templates rendering FRR configuration from YAML, with Ansible.

## Reference

- [RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format](https://www.rfc-editor.org/rfc/rfc8259): §2 the grammar (no comments) and insignificant whitespace, §3 values and the lowercase literal names, §4 objects ("SHOULD be unique", unpredictable behaviour on repeats), §5 arrays, §6 numbers (no leading zeros, no `Infinity` or `NaN`), §7 strings in quotation marks, §8.1 UTF-8 (JSON).
- [Python Standard Library: json](https://docs.python.org/3/library/json.html): `load`, `loads`, `dump`, `dumps` and `indent`; the conversion table; repeated names ("ignores all but the last name-value pair"); `NaN` and `Infinity` accepted outside the specification (how Python reads JSON).
- [YAML Ain't Markup Language version 1.2.2](https://yaml.org/spec/1.2.2/): §1.2 the 1.2 goal of a strict superset of JSON; §6.1 "tab characters must not be used in indentation"; §6.6 comments; §10.2 the JSON schema and §10.3 the core schema (Booleans `true`/`false`, octal `0o`, decimal and hexadecimal integers) (YAML, traps).
- [YAML 1.1 types: Boolean](https://yaml.org/type/bool.html) and [Integer](https://yaml.org/type/int.html): the 1.1 rules for `yes`/`no`/`on`/`off`, base 8 with a leading 0, base 60 with colons (traps).
- [PyYAML](https://pyyaml.org/wiki/PyYAML): "a complete YAML 1.1 parser" (traps).
- [PyYAML Documentation](https://pyyaml.org/wiki/PyYAMLDocumentation): `yaml.load` "is as powerful as `pickle.load`", `safe_load` "cannot construct an arbitrary Python object", `safe_dump` (how Python reads YAML). Every value in the traps table, the `%YAML 1.2` result and `safe_dump`'s quoting were measured with PyYAML 6.0.2 on Python 3.13.5 in the labs' Debian 13 image.
- [Jinja Template Designer Documentation](https://jinja.palletsprojects.com/en/stable/templates/): "A Jinja template is simply a text file"; delimiters `{% %}`, `{{ }}`, `{# #}`; variables and the attribute shorthand; filters after `|` and the built-in `upper` and `default`; `for` and `if`; undefined variables "evaluate to an empty string if printed"; whitespace control, `trim_blocks` and `lstrip_blocks` (Jinja2).
- [Jinja API](https://jinja.palletsprojects.com/en/stable/api/): `Environment`, `get_template`, `render`; `StrictUndefined` "barks on print and iteration"; the default `Undefined` (how Python renders a template). The rendered configuration and the `StrictUndefined` message were measured with Jinja2 3.1.6.
- [Ansible: YAML Syntax, Gotchas](https://docs.ansible.com/ansible/latest/reference_appendices/YAMLSyntax.html#gotchas): quoting a value that starts with `{{` (Jinja2 inside YAML).
- [FRR User Guide: BGP, Displaying BGP information](https://docs.frrouting.org/en/latest/bgp.html#displaying-bgp-information): `show bgp summary json`, whose keys (`ipv4Unicast`, `peers`, `state`) were measured on FRR 10.4.1 (parsing a router's JSON answer).
