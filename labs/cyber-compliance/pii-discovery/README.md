# Finding and masking personal data on a server

## Introduction

**What it is, and the problem it solves.** Personal data collects on servers in places nobody
planned: an export left behind after payroll, a log set to record too much "while debugging", a
backup of a system long retired. A team can't protect data, or delete it, until it knows where the
data is. **Data discovery** is that search: look through files for patterns shaped like personal
data, check each match, then fix the source and clean up what is already there.

**Where it came from.** `compliance-reading-pii` tells the story of personal data and the law: what
the National Institute of Standards and Technology (NIST) counts as Personally Identifiable
Information (PII), the European Union's General Data Protection Regulation (GDPR), and the breach
notification laws that began in California. One tool in this lab has a history of its own. The
Luhn check that picks out card numbers goes back to a patent filed in 1954, told in a fold under
"The Luhn check".

**Where this lab fits.** It is the hands-on half of the module's personal-data pair, after the
`compliance-reading-pii` reading. It reuses masking and truncation from `compliance-reading-pci` and
`compliance-pci-scoping`. Next, `compliance-troubleshooting` turns the module's controls into audit
findings to fix.

## Before you start

- `compliance-reading-pii`: what PII is, the laws, and the handling rules, in depth. The Concepts below recall what this lab uses.
- `compliance-reading-pci`: the card number, masking and truncation (Requirements 3.4.1 and 3.5.1).
- `shell-text-regex` and `shell-text-filters` (25-linux-shell) for `grep`, regular expressions and pipes, if they are new. This lab explains each command it uses, but not how to build a pattern from nothing.

## Scenario

A small tea shop sells online. Its application server, `app1`, takes orders from customers (`cust1` stands in for all of them) and logs every order. Over two years, personal data has collected on `app1` in places nobody planned:

- a Human Resources (HR) export left behind after payroll,
- a log that someone set to record full card numbers "while debugging",
- a backup of a retired customer system.

The shop has been asked to show where personal data lives and how it is protected. It needs the answer for its Payment Card Industry Data Security Standard (PCI DSS) assessment and for its own privacy policy. You will find the data, stop the leak, clean up, and remove what nobody should keep.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `app1` | Linux (Debian 13, systemd) | the shop's server: the order service on Transmission Control Protocol (TCP) port 8080, HR files under `/srv/hr`, backups under `/srv/backup` | `eth1` `192.168.40.10/24` |
| `cust1` | Linux (Debian 13, systemd) | the customers: places an order every 15 s | `eth1` `192.168.40.20/24` |

**All personal data in this lab is fake.** Social Security numbers (SSNs) start with 900, which the Social Security Administration (SSA) has never issued. Their middle digits avoid the ranges used by Individual Taxpayer Identification Numbers (ITINs). Phone numbers are in the 555-0100 to 555-0199 range, reserved as fictitious. Mail addresses use `example.com`, a domain reserved for examples. Card numbers are payment providers' published test numbers.

> **What's real here.** Both nodes are small Linux containers on the lab's virtual machine. The "order service" on `app1` is a toy program written for this lab: it accepts an order, writes one log line, and charges nobody. `cust1` is a script that sends one order every 15 seconds, using four fake mail addresses and four test card numbers. The HR export, the old log lines, the orders file and the backup were written onto `app1` when the lab started, to look like two years of history. The `luhn` command is a small tool the lab installs; real discovery tools have the same check built in. What *is* real: the files, the search commands, the masking and the file permissions all work exactly as they would on any Linux server.

## Concepts for this lab

### What counts as personal data

**PII** is information about a person that can identify them, or that is linked to someone who can be identified. The definition this lab uses comes from NIST, in its Special Publication (SP) 800-122. It has two parts that work anywhere:

- Some data **identifies** a person on its own. An SSN is enough to pick out one person.
- Some data becomes personal once it is **linked** to a person. An order total means nothing alone, but next to a mail address it tells you what that customer spent.

<details class="deeper"><summary>Going deeper: SP 800-122's definition, word for word</summary>

SP 800-122 defines PII as "any information about an individual maintained by an agency, including (1) any information that can be used to distinguish or trace an individual's identity, such as name, social security number, date and place of birth, mother's maiden name, or biometric records; and (2) any other information that is linked or linkable to an individual, such as medical, educational, financial, and employment information." It is written for United States (US) federal agencies, but the two parts apply to any organization. `compliance-reading-pii` covers the definition, the laws and the impact levels in depth.

</details>

This lab hunts four kinds:

| Kind | Why it matters | What it looks like here |
|---|---|---|
| `ssn` | identifies a person on its own; a key to credit and tax fraud | `900-12-3456` |
| `pan` | a card's Primary Account Number (PAN), the long number on the front; PCI DSS applies wherever it is stored | 13 to 19 digits, such as `4111111111111111` |
| `email` | identifies, and is linkable to everything else the shop knows | `dana.ortiz@example.com` |
| `phone` | identifies and contacts | `(206) 555-0142` |

### Discovery is pattern matching, with errors both ways

Nobody can read every file by hand. So discovery tools search for patterns, usually written as **regular expressions**: a short text that describes the shape of what you want, such as "three digits, a dash, two digits, a dash, four digits".

A pattern makes two kinds of mistake:

- A **false positive** matches something that isn't the data. A 16-digit order number looks exactly like a card number.
- A **false negative** misses real data. A card number written `4111 1111 1111 1111`, with spaces, doesn't match "16 digits in a row".

Too many false positives and nobody reads the report. False negatives are worse, because nobody knows they are there. So a discovery report should say which patterns it used, and a reader then knows what it could have missed.

### The Luhn check

Card numbers carry their own test. Their last digit is a **check digit**, calculated from the others with the Luhn formula. ISO/IEC 7812-1, a standard of the International Organization for Standardization (ISO) and the International Electrotechnical Commission (IEC), defines it in its Annex B.

It was invented to catch copying errors. A number copied with two of its digits swapped still passes a plain sum of its digits, so the formula changes every other digit before adding (the fold at the end of this section has the story).

The recipe:

1. Starting from the right, double every second digit.
2. Where doubling gives two digits, add them together (16 becomes 1 + 6 = 7).
3. Add up all the digits, doubled and not.
4. If the total ends in 0, the number passes.

Worked through for `4111111111111111`: counting from the right, the doubled digits are seven 1s and the leading 4. They give 7 × 2 + 8 = 22. The undoubled digits are eight 1s, which give 8. The total is 22 + 8 = 30, which ends in 0, so the number passes. Change any one digit and the total no longer ends in 0. The lab gives you a tool, `luhn`, that reads numbers one per line and prints only those that pass.

The check accepts exactly one of the ten possible last digits. So about one random number in ten passes by chance. Luhn doesn't prove a number is a card; it throws away nine-tenths of the numbers that can't be one. That is enough to cut the order numbers out of this lab's results.

What the check catches follows from its purpose. It detects every single wrong digit and almost every swap of two neighboring digits; one swap it misses is 09 written as 90. It was designed "to protect against accidental errors, not malicious attacks", and it is not a cryptographic hash ([Wikipedia, Luhn algorithm](https://en.wikipedia.org/wiki/Luhn_algorithm), citing the patent).

Anyone can give any number a passing last digit, which is how a test card number passes and how the shop could make order numbers that never do. (The shop's order numbers are made so that they never pass. In a real system a few would, and a person would check what is left.)

<details class="deeper"><summary>Going deeper: where the Luhn formula came from</summary>

Hans Peter Luhn, a scientist at International Business Machines Corporation (IBM), filed for a patent on it on 6 January 1954, and US patent 2,950,048, "Computer for Verifying Numbers", was granted on 23 August 1960. The problem he described was copying: a number copied with two of its digits swapped still passes a plain sum of its digits. His invention, "a simple, inexpensive and portable computer" for check digits, replaced every other digit with a substitute before adding, which catches such swaps.

The patent's substitute is twice the digit, with an end-around carry that adds the tens digit back in: 7 doubles to 14, and 1 + 4 = 5 ([US 2,950,048, Google Patents](https://patents.google.com/patent/US2950048A/en)). That is the doubling in the lab's recipe.

</details>

### Stop the leak, then clean up

While a system is still writing sensitive data, cleaning up first is pointless. The next order writes a new card number into the log you just cleaned. So fix the source, confirm that new records are clean, and only then deal with what was written before.

The order matters for evidence too. An assessor will ask two questions: "is it still happening?" and "what did you do about what was already there?"

### Mask, truncate, delete

There are three ways to deal with a card number you find, and PCI DSS asks for different ones in different places:

- **Masking** hides digits when a number is *shown* on a screen or a receipt. PCI DSS v4.0.1 Requirement 3.4.1 allows at most the first digits, the Bank Identification Number (BIN), and the last four to show.
- **Truncation** keeps only some digits *in storage* and throws the rest away for good. Requirement 3.5.1 asks for a stored card number to be unreadable **anywhere it is stored**, and its notes name audit, exception and troubleshooting logs explicitly. Truncation is one of the methods it lists. This lab truncates to the last four digits, the form a receipt shows.
- **Deleting** is the answer for data with no reason to exist.

<details class="deeper"><summary>Going deeper: the other methods, and where deleting is required</summary>

Requirement 3.5.1 lists truncation alongside strong one-way hashes, index tokens and strong encryption; `compliance-reading-pci` compares the four.

On deleting, SP 800-122 §4.2.1 calls it minimizing: limit collections to "the least amount necessary", and review holdings regularly so that PII "no longer relevant and necessary" is destroyed. PCI DSS Requirement 3.2.1 asks for the same of card data, through a retention policy. In NIST SP 800-53 Rev. 5 the matching controls are SI-12, Information Management and Retention, with its enhancements SI-12(1), Limit Personally Identifiable Information Elements, and SI-12(3), Information Disposal.

</details>

### Least privilege on the files that stay

Some PII must stay: HR needs its export. Then the question is who can read it. The rule is **least privilege**: each person gets only the access their job needs. SP 800-53's control AC-6, Least Privilege, asks organizations to "employ the principle of least privilege, allowing only authorized accesses for users (or processes acting on behalf of users) that are necessary to accomplish assigned organizational tasks."

On Linux, a file's readers are set by its owner, its group and its permission bits. `-rw-r--r--` lets every account on the server read it. `-rw-r-----` with group `hr` lets only the owner and the members of `hr` read it.

## Part 1 — Find it

### The idea

Search everywhere the shop's data could have collected, for all four kinds, including inside archives. Keep only card-number candidates that pass Luhn. Then write down what you found where. The result is an **inventory**: the first piece of evidence an assessor asks for, and your plan for the rest of the lab.

### See it

Start with the naive search for card numbers: any run of 13 to 19 digits. Run **Every long number on the server** in **Tests**, or:

```bash on:app1
grep -rhoE '\b[0-9]{13,19}\b' /srv /var/log/shop | sort | uniq -c | sort -rn | head -n 12
```

| Piece | What it does |
|---|---|
| `grep -r` | searches every file under the folders given |
| `-h` | leaves out the file name, so only the matches are printed |
| `-o` | prints only the matching text, not the whole line |
| `-E` | uses extended regular expressions |
| `'\b[0-9]{13,19}\b'` | 13 to 19 digits, with a word boundary (`\b`) at each end, so it won't match part of a longer run |
| `/srv /var/log/shop` | the two places the shop's data lives |
| `sort \| uniq -c` | groups identical numbers and counts each |
| `sort -rn` | puts the biggest counts first |
| `head -n 12` | shows only the first 12 lines |

```text
     10 4242424242424242
     10 4111111111111111
     10 378282246310005
      7 5555555555554444
      3 4000000000000002
      1 9869094870593917
      1 9828630014934268
      1 9813553344551686
      1 9665096688073879
      1 9606089047439070
      1 9537610396283960
      1 9533868620643363
```

Each line is a count, then a number found that many times. Your counts and the numbers that appear once will differ, because the customers keep ordering. The five numbers that repeat are test card numbers. The many that appear once are order numbers, from the log and from `/srv/shop/orders-2026-11.csv`.

Now run **...of which pass the Luhn check**. It is the same search with `luhn` added after `grep`, so only numbers that pass the check go on to be counted:

```bash on:app1
grep -rhoE '\b[0-9]{13,19}\b' /srv /var/log/shop | luhn | sort | uniq -c | sort -rn
```

```text
     10 4242424242424242
     10 4111111111111111
     10 378282246310005
      7 5555555555554444
      3 4000000000000002
```

Only the five card numbers are left: every order number failed the check.

### How it works

The full scan uses four patterns, one per kind, in `grep -E` syntax. `\b` is a word boundary, so `900-12-3456` matches but a longer run of digits doesn't:

| Kind | Pattern | Read it as |
|---|---|---|
| `ssn` | `\b[0-9]{3}-[0-9]{2}-[0-9]{4}\b` | three digits, dash, two digits, dash, four digits |
| `pan` | `\b[0-9]{13,19}\b`, then `luhn` | 13 to 19 digits in a row that pass the check |
| `email` | `[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}` | some name characters, `@`, a domain, a dot and at least two letters |
| `phone` | `\(?[0-9]{3}\)? ?[0-9]{3}-[0-9]{4}\b` | three digits, maybe in brackets, maybe a space, three digits, dash, four digits |

**Predict.** `grep -r` searches every file under a folder. Will it find the mail addresses inside `/srv/backup/old-crm-2025-03.tar.gz`?

```show
title: "One scan, four patterns, one inventory"
text: "Step through the scan of app1's files, one file at a time, and the line each one gets in pii-inventory.txt."
simplifies: "Only the files the scan names are shown; the price list, which matches nothing, is left out. Files under /srv are named without the /srv/ in front. A yes means the pattern matched at least once in the file."
scene: {type: table, from: "compliance-pii-discovery, Task 1 scan and pii-inventory.txt on app1"}
tables:
  "scan of app1":
    columns: [file, "US SSN (ssn)", "card no. (pan)", "mail (email)", phone]
    rows: []
simulate:
  - caption: "HR's export: the SSN pattern (three, two and four digits), mail addresses and phone numbers."
    tables: {"scan of app1": {set: [["hr/staff-export-2026-11.csv", "yes", "no", "yes", "yes"]]}}
    mark: {"scan of app1": {"hr/staff-export-2026-11.csv": {"US SSN (ssn)": bad, "mail (email)": warn, phone: warn}}}
  - caption: "The order log: card numbers that pass Luhn, and a mail address in every order line."
    tables: {"scan of app1": {set: [["/var/log/shop/app.log", "no", "yes", "yes", "no"]]}}
    mark: {"scan of app1": {"/var/log/shop/app.log": {"card no. (pan)": bad, "mail (email)": warn}}}
  - caption: "The orders file: 16-digit order numbers in every row, but none passes Luhn, so the card column (PAN, the primary account number) stays no. It gets no inventory line."
    tables: {"scan of app1": {set: [["shop/orders-2026-11.csv", "no", "no (fails Luhn)", "no", "no"]]}}
    mark: {"scan of app1": {"shop/orders-2026-11.csv": ok}}
  - caption: "The 2025 backup is compressed, so a plain grep sees nothing. Read through tar -xzOf, it holds customers' mail addresses and phone numbers."
    tables: {"scan of app1": {set: [["backup/old-crm-2025-03.tar.gz", "no", "no", "yes", "yes"]]}}
    mark: {"scan of app1": {"backup/old-crm-2025-03.tar.gz": {"mail (email)": warn, phone: warn}}}
  - caption: "Result: three files hold personal data, and each gets one line in pii-inventory.txt with the kinds it holds. The orders file gets none."
    tables: {"scan of app1": {del: ["shop/orders-2026-11.csv"]}}
```

An archive is the trap. A `.tar.gz` file is compressed, so the text inside isn't stored in the file as text, and `grep` sees only scrambled bytes. `tar -xzOf FILE` unpacks every file in the archive to standard output (`-O`) without writing anything to disk, and the patterns can search that.

**Task 1.** Scan every file under `/srv` and `/var/log/shop`, archives included, and write `/root/evidence/pii-inventory.txt`: one line per file that holds any of the four kinds, with the file's full path, a space, and the kinds found, separated by commas. A file with none gets no line.

```bash on:app1
mkdir -p /root/evidence
inv=/root/evidence/pii-inventory.txt
: > "$inv"
scan() {   # $1 = the name to record; the content arrives on stdin
  tmp=$(mktemp); cat > "$tmp"; types=""
  grep -qE '\b[0-9]{3}-[0-9]{2}-[0-9]{4}\b' "$tmp" && types="$types,ssn"
  grep -oE '\b[0-9]{13,19}\b' "$tmp" | luhn | grep -q . && types="$types,pan"
  grep -qE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$tmp" && types="$types,email"
  grep -qE '\(?[0-9]{3}\)? ?[0-9]{3}-[0-9]{4}\b' "$tmp" && types="$types,phone"
  [ -n "$types" ] && echo "$1 ${types#,}" >> "$inv"
  rm -f "$tmp"
}
find /srv /var/log/shop -type f | sort | while read -r f; do
  case "$f" in
    *.tar.gz|*.tgz) tar -xzOf "$f" | scan "$f" ;;
    *) scan "$f" < "$f" ;;
  esac
done
cat "$inv"
```

The script in plain words:

| Piece | What it does |
|---|---|
| `: > "$inv"` | creates the inventory file, or empties it if it exists, so a second run starts clean |
| `scan() { … }` | a function that checks one file's content, which it reads from standard input |
| `mktemp; cat > "$tmp"` | saves the content to a temporary file, so the four patterns can each read it |
| `grep -q … && types="$types,ssn"` | `-q` prints nothing and only reports found or not found; if found, the kind is added to the list |
| `… \| luhn \| grep -q .` | for cards: true only if at least one number passed Luhn |
| `${types#,}` | removes the comma at the start of the list before writing the line |
| `find … -type f \| sort \| while read -r f` | every file under the two folders, in a fixed order, one at a time |
| `case "$f" in *.tar.gz\|*.tgz)` | archives are unpacked with `tar -xzOf` and the content is scanned; every other file is scanned as it is |

```text
/srv/backup/old-crm-2025-03.tar.gz email,phone
/srv/hr/staff-export-2026-11.csv ssn,email,phone
/var/log/shop/app.log pan,email
```

Each line is a file and the kinds of personal data found in it.

### What happened

Three of the five files hold personal data, and two of them are surprises: nobody meant the log to hold card numbers, and nobody remembered the backup. The orders file looked like the worst offender in the naive search, yet holds nothing personal: Luhn removed every one of its numbers. The price list never matched at all.

Each line of the inventory is now a decision to make. The HR export stays but is protected (Part 4). The log stays but is cleaned (Parts 2 and 3). The backup goes (Part 4).

```quiz
question: "A colleague's scan reported /srv/shop/orders-2026-11.csv as full of card numbers. What is the most likely reason?"
choices:
  - text: "The scan matched 16-digit runs without checking them with Luhn, so the order numbers counted as cards"
    correct: true
    why: "All its numbers fail the Luhn check; the naive pattern can't tell them from card numbers."
  - text: "The orders file really holds card numbers in a column the scan didn't read"
    why: "Its columns are order number, date, items and total; none passes Luhn."
  - text: "Luhn rejects real card numbers, so it can't be trusted"
    why: "Every valid card number passes Luhn by construction; it is order numbers that fail."
```

```quiz
question: "Why did the backup need tar -xzOf instead of a plain grep?"
choices:
  - text: "It is compressed: the text inside isn't stored as text in the file"
    correct: true
    why: "gzip changes the bytes; tar -xzO decompresses and writes the members' contents to standard output for grep."
  - text: "grep can't read files owned by root"
    why: "The scan runs as root; ownership isn't the problem."
  - text: "Archives are out of scope for discovery"
    why: "Backups are among the first places forgotten data hides; PCI DSS 3.5.1 names backups as storage too."
```

## Part 2 — Stop the leak

### The idea

The order service is still writing full card numbers, one every 15 seconds. Change its setting first, and check that a new order is logged safely, before touching anything it already wrote.

### How it works

The service takes its settings from `/etc/shop/shop.conf`:

```ini
[logging]
# how card numbers appear in /var/log/shop/app.log: full, last4 or none
# (set to full while debugging the payment integration, March 2025)
log_card_numbers = full
```

**Predict.** You change the setting and run `tail` right away, without restarting the service. What do the next orders show?

Like many services, this one reads its configuration only when it starts. So editing the file changes nothing until `systemctl restart shop`. Run **The last five orders** before and after.

```show
title: "The same order, before and after the setting"
text: "Step through Task 2 on app1: the setting, the restart, and the last three lines of the log."
simplifies: "Each log line is trimmed: the customer's mail address is shown as …. The service reads its settings only when it starts, so the edit alone changes nothing."
scene: {type: terminal, host: "root@app1", prompt: "#", from: "compliance-pii-discovery, Task 2 on app1 (README sample output)"}
simulate:
  - caption: "sed changes the setting in /etc/shop/shop.conf from full to last4. It prints nothing, and the running service doesn't notice yet."
    run:
      cmd: "sed -i 's/^log_card_numbers *=.*/log_card_numbers = last4/' /etc/shop/shop.conf"
      out: ""
  - caption: "systemctl restart shop stops the service and starts it again, so it reads the new setting."
    run:
      cmd: systemctl restart shop
      out: ""
  - caption: "Twenty seconds later, the last three lines. The first two were written before the restart and still hold full card numbers, in an order line and in a declined warning. The third came after it: only the last four digits. New orders are safe; the older lines are Part 3's job."
    run:
      cmd: sleep 20; tail -n 3 /var/log/shop/app.log
      out: |
        2026-12-16T04:20:27+00:00 INFO order=4970892061752396 email=… card=4111111111111111 amount=43.50
        2026-12-16T04:20:42+00:00 WARN payment declined card 4000000000000002 order=4833735812547875
        2026-12-16T04:20:57+00:00 INFO order=4809102829705072 email=… card=************4444 amount=25.50
      hl: {"card=4111111111111111": bad, "card 4000000000000002": bad, "card=************4444": ok}
```

**Task 2.** Set `log_card_numbers = last4`, restart the service, and confirm that a new order is logged with only the last four digits.

```bash on:app1
sed -i 's/^log_card_numbers *=.*/log_card_numbers = last4/' /etc/shop/shop.conf
systemctl restart shop
sleep 20; tail -n 3 /var/log/shop/app.log
```

| Piece | What it does |
|---|---|
| `sed -i 's/this/that/' FILE` | edits the file in place, replacing text that matches the first pattern with the second |
| `^log_card_numbers *=.*` | the line that starts with the setting's name, then any spaces, `=` and whatever follows |
| `systemctl restart shop` | stops the service and starts it again, so it reads the new setting |
| `sleep 20` | waits 20 seconds, long enough for `cust1` to place at least one new order |
| `tail -n 3` | shows the last three lines of the log |

```text
2026-12-16T04:20:27+00:00 INFO order=4970892061752396 email=dana.ortiz@example.com card=4111111111111111 amount=43.50
2026-12-16T04:20:42+00:00 WARN payment declined card 4000000000000002 order=4833735812547875
2026-12-16T04:20:57+00:00 INFO order=4809102829705072 email=sam.okafor@example.com card=************4444 amount=25.50
```

Each line has a time stamp, a level (`INFO` for an order, `WARN` for a declined payment) and the order's details: its number, the customer's mail address, the card as logged, and the amount. A declined payment is written in a different format: `card` followed by a space, then the order number at the end.

### What happened

The first two lines were written before the restart, and the last one after it. From then on the log holds no full card numbers, including the "declined" warnings.

The setting's comment tells the usual story: a change made for debugging in March 2025 and never undone. A change like it would normally go through change control, and the configuration would be checked against the shop's baseline (`compliance-reading-stigs` and module 36 cover baselines).

```quiz
question: "Why fix the setting before cleaning the log?"
choices:
  - text: "Until the source is fixed, every new order writes a new full card number into the cleaned log"
    correct: true
    why: "Cleaning first means cleaning twice, and the evidence would show the leak still running."
  - text: "sed can't edit a log that a service is writing to"
    why: "This service opens the log for each line; the order matters for the data, not the tool."
  - text: "PCI DSS forbids editing logs"
    why: "Requirement 3.5.1 requires stored PANs, logs included, to be unreadable; masking them meets it."
```

## Part 3 — Mask what is already there

### The idea

The shop needs its order history, so the log stays; only the card numbers in it must go. Truncate each to its last four digits. Then scan again, with the same Luhn test, to prove none is left.

### How it works

`sed -i -E` edits the file in place, with an extended regular expression. The manual of `sed` from the GNU's Not Unix (GNU) project describes `-i` as writing to a temporary file that then replaces the original. The expression keeps the word before the number (`card=` or `card `) and the number's last four digits, and replaces the rest with stars:

```text
s/(card[= ])[0-9]{9,15}([0-9]{4})\b/\1************\2/g
```

| Piece | Meaning |
|---|---|
| `(card[= ])` | group 1: `card` followed by `=` or a space |
| `[0-9]{9,15}` | the digits to hide: 9 to 15 of them |
| `([0-9]{4})\b` | group 2: the last four digits, at the end of the number |
| `\1************\2` | put back group 1, twelve stars, then group 2 |
| `g` | every match on the line, not only the first |

`[0-9]{9,15}` plus four digits covers card numbers 13 to 19 digits long. The star count is fixed at twelve, so a 15-digit number gets one star too many: truncation keeps the last four digits, not the length.

**Predict.** If you masked only `card=` numbers, what would the second scan find?

```show
title: "Mask, then prove it with the same test"
text: "Step through Task 3 on app1: the masking, then the same Luhn scan as Part 1, then a count of the orders kept."
simplifies: "Three commands from Task 3, with their real output. The count of order lines (49) is from one run; it grows as orders keep arriving."
scene: {type: terminal, host: "root@app1", prompt: "#", from: "compliance-pii-discovery, Task 3 on app1 (README sample output)"}
simulate:
  - caption: "sed -E rewrites the log in place. card[= ] matches both kinds of line, card= in an order and card followed by a space in a declined warning, and keeps the last four digits after twelve stars."
    run:
      cmd: "sed -i -E 's/(card[= ])[0-9]{9,15}([0-9]{4})\\b/\\1************\\2/g' /var/log/shop/app.log"
      out: ""
      hl: {"card[= ]": info}
  - caption: "Part 1's card search on the log alone, counted: no 13-to-19-digit number in it passes Luhn any more. That zero is the evidence."
    run:
      cmd: "grep -oE '\\b[0-9]{13,19}\\b' /var/log/shop/app.log | luhn | wc -l"
      out: "0"
      hl: {"0": ok}
  - caption: "The orders are still there: 49 lines hold an order. Only the card numbers in them changed."
    run:
      cmd: grep -c 'order=' /var/log/shop/app.log
      out: "49"
      hl: {"49": info}
```

**Task 3.** Mask every full card number in `/var/log/shop/app.log` to its last four digits, keep the order lines, and prove with a second scan that none is left.

```bash on:app1
sed -i -E 's/(card[= ])[0-9]{9,15}([0-9]{4})\b/\1************\2/g' /var/log/shop/app.log
grep -oE '\b[0-9]{13,19}\b' /var/log/shop/app.log | luhn | wc -l
grep -c 'order=' /var/log/shop/app.log
```

The second line is Part 1's card search on the log alone, with `wc -l` counting the numbers that pass Luhn. The third counts the lines that hold an order (`grep -c` prints a count of matching lines).

```text
0
49
```

### What happened

The first number is the count of full card numbers left: zero, measured with the same test that found them. The second is the count of order lines: 49 in this run, so the log still has all its orders. Your second number will differ, because orders keep arriving.

An assessor checking Requirement 3.5.1 examines data stores and logs, including payment application logs (testing procedure 3.5.1.b). So this second scan, saved with the date, is exactly what they want to see. The mail addresses are still in the log. They aren't card data, but are they necessary? That is a minimizing question for the shop (Further consideration).

```quiz
question: "Why scan with Luhn again after masking, instead of grepping for the four test numbers you know?"
choices:
  - text: "The second scan must be able to find card numbers you didn't know about, so it uses the same general test as the first"
    correct: true
    why: "Grepping for known numbers proves only that those are gone; the general pattern proves no card number of any kind is left."
  - text: "Luhn is faster than grep"
    why: "Speed isn't the point; the scan's coverage is."
  - text: "Masked numbers still pass Luhn"
    why: "A masked number has stars, not 13–19 digits, so it doesn't reach the Luhn test at all."
```

## Part 4 — Keep less, and lock what stays

### The idea

Two lines of the inventory remain. HR's export must stay, but readable by HR only. The backup of the retired customer system has no business purpose left, so it is disposed of.

### How it works

Run **Who can read what**. It lists the files with `ls -l` and shows the two staff accounts with `id`:

```text
/srv/backup:
-rw-r--r-- 1 root root 269 Mar 31  2025 old-crm-2025-03.tar.gz
/srv/hr:
-rw-r--r-- 1 root root 431 Dec 16 04:18 staff-export-2026-11.csv
...
uid=1000(alice) gid=1001(alice) groups=1001(alice)
uid=1001(hrclerk) gid=1002(hrclerk) groups=1002(hrclerk),1000(hr)
```

Read an `ls -l` line left to right: the permissions, the link count, the owner (`root`), the group (`root`), the size in bytes, the date it was last changed, and the name. The permissions come in three sets of three: what the owner, the group and everyone else may do (`r` read, `w` write, `-` nothing). The `id` lines show each account's groups: `hrclerk` is in `hr`, `alice` is not.

The last `r` of `-rw-r--r--` lets every account read the export. That includes `alice`, who runs the web site and has no need to. `chgrp hr` gives the file to HR's group. `chmod 640` sets `rw-r-----`: read and write for the owner, read for the group, nothing for anyone else. (Each digit adds read 4, write 2 and execute 1: 6 is read and write, 4 is read, 0 is nothing.)

**Predict.** After `chmod 640` with the group still `root`, could `hrclerk` read the file?

```show
title: "Who can read the staff export"
text: "Step through Part 4 on app1: the permissions and groups the Who can read what test shows, then Task 4's change and alice's attempt to read the file."
simplifies: "The ls -l and id output is trimmed to the two files and two accounts (the README's sample). The run tests only alice after the change; hrclerk's row after it is read from the permission bits. root, who can read anything, is left out."
scene:
  - {type: terminal, host: "root@app1", prompt: "#", from: "compliance-pii-discovery, Who can read what and Task 4 on app1 (README sample)"}
  - type: table
    from: "compliance-pii-discovery, Who can read what and Task 4 on app1 (README sample)"
tables:
  "reading staff-export-2026-11.csv":
    columns: [account, its groups, before (rw-r--r-- root), after (rw-r----- hr)]
    rows:
      - [alice, alice, "", ""]
      - [hrclerk, "hrclerk, hr", "", ""]
simulate:
  - caption: "The test lists the files: owner root, group root, and permissions rw-r--r--. The last r is for everyone else, every account on app1."
    run:
      cmd: "ls -l /srv/hr /srv/shop /srv/backup /var/log/shop; id alice; id hrclerk"
      out: |
        /srv/backup:
        -rw-r--r-- 1 root root 269 Mar 31  2025 old-crm-2025-03.tar.gz
        /srv/hr:
        -rw-r--r-- 1 root root 431 Dec 16 04:18 staff-export-2026-11.csv
      hl: {"-rw-r--r-- 1 root root 431": warn}
  - caption: "The id lines: hrclerk is in group hr, alice is not. Before the change both may read the export, alice through the everyone-else r: she runs the web site and has no need to see staff SSNs."
    run:
      cmd: ""
      out: |
        uid=1000(alice) gid=1001(alice) groups=1001(alice)
        uid=1001(hrclerk) gid=1002(hrclerk) groups=1002(hrclerk),1000(hr)
      hl: {"1000(hr)": info}
    tables: {"reading staff-export-2026-11.csv": {set: [[alice, alice, "may read (others: r)", ""], [hrclerk, "hrclerk, hr", "may read (others: r)", ""]]}}
    mark: {"reading staff-export-2026-11.csv": {alice: {"before (rw-r--r-- root)": bad}}}
  - caption: "Task 4 gives the file to group hr and sets 640, rw-r-----: read and write for root, read for hr, nothing for anyone else. (Task 4's rm -f also deletes the retired system's backup.)"
    run:
      cmd: "chgrp hr /srv/hr/staff-export-2026-11.csv; chmod 640 /srv/hr/staff-export-2026-11.csv"
      out: ""
  - caption: "The proof: the same read as alice is refused."
    run:
      cmd: "su -s /bin/sh alice -c 'cat /srv/hr/staff-export-2026-11.csv'"
      out: "cat: /srv/hr/staff-export-2026-11.csv: Permission denied"
      hl: {"Permission denied": ok}
    tables: {"reading staff-export-2026-11.csv": {set: [[alice, alice, "may read (others: r)", Permission denied]]}}
    mark: {"reading staff-export-2026-11.csv": {alice: {"after (rw-r----- hr)": ok}}}
  - caption: "hrclerk is in hr, and the group's r still lets HR do its job. Only root and the members of hr can read the export now (AC-6, least privilege)."
    tables: {"reading staff-export-2026-11.csv": {set: [[hrclerk, "hrclerk, hr", "may read (others: r)", "may read (group hr: r)"]]}}
    mark: {"reading staff-export-2026-11.csv": {hrclerk: {"after (rw-r----- hr)": ok}}}
```

**Task 4.** Let only HR read the staff export, and remove the retired system's backup.

```bash on:app1
chgrp hr /srv/hr/staff-export-2026-11.csv
chmod 640 /srv/hr/staff-export-2026-11.csv
rm -f /srv/backup/old-crm-2025-03.tar.gz
su -s /bin/sh alice -c 'cat /srv/hr/staff-export-2026-11.csv'
```

The last line is the proof: `su -s /bin/sh alice -c '…'` runs one command as `alice`, with `/bin/sh` as the shell. `rm -f` deletes the backup without asking.

```text
cat: /srv/hr/staff-export-2026-11.csv: Permission denied
```

### What happened

`alice` was refused, so the export is no longer readable by everyone. Each of the inventory's three lines now has an answer:

- the export is restricted to the people whose job needs it (AC-6),
- the log keeps orders without card numbers (PCI DSS 3.5.1),
- the backup is gone (SP 800-122 §4.2.1, SI-12(3)).

In a real organization, deleting the backup would follow the retention schedule and a record of the decision. Copies of it elsewhere, on backup media or a colleague's laptop, would need the same search.

```quiz
question: "HR says it needs the November export for one more payroll run. Which control does the shop apply to it, rather than deleting it?"
choices:
  - text: "Least privilege: keep it, readable only by the HR group"
    correct: true
    why: "Data with a business purpose stays, with access limited to the tasks that need it (AC-6)."
  - text: "Masking: replace the SSNs with stars"
    why: "Payroll needs the real SSNs; masking would break the purpose the file exists for."
  - text: "None: files on a server are protected by the server's firewall"
    why: "The firewall doesn't stop an account on the server reading a world-readable file."
```

## Summary

- You searched every file, log and archive for four kinds of personal data, and wrote an inventory of what was found where.
- Patterns err both ways. Too many false positives hide the real findings, and a false negative goes unseen, so a report should name the patterns it used.
- The Luhn check removed the order numbers. It doesn't prove that a number is a card, because about one random number in ten passes.
- Text inside a compressed archive is invisible to a plain search, so an archive has to be unpacked into the scan.
- You stopped the leak first, by changing the service's setting and restarting it, and only then cleaned the log. The other order means cleaning twice.
- You truncated the stored card numbers to their last four digits, and proved it with the same general test that found them.
- Data with a purpose stays, readable only by the people who need it. Data without one is deleted.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| PII | Information that identifies a person, or is linked to someone who can be identified | What counts as personal data |
| Regular expression | A short text that describes the shape of what you want to find | Discovery is pattern matching, with errors both ways |
| False positive | A match that isn't the data | Discovery is pattern matching, with errors both ways |
| False negative | Real data that the pattern misses | Discovery is pattern matching, with errors both ways |
| Check digit | A last digit calculated from the others, so that a mistake shows | The Luhn check |
| Inventory | The list of files that hold personal data and the kinds in each | Part 1 — Find it |
| Masking | Hiding digits when a number is shown | Mask, truncate, delete |
| Truncation | Keeping only some digits in storage and throwing the rest away | Mask, truncate, delete |
| Least privilege | Each person gets only the access their job needs | Least privilege on the files that stay |

## Verify

```console
labctl check compliance-pii-discovery
```

## Implementation notes

- The order service opens its log for every line, so editing the log in place is safe here. A service that keeps its log open would go on writing to the old, replaced file after `sed -i`. Such services are restarted or told to reopen their logs, usually by the log rotation tool.
- Real discovery tools add more patterns (names, dates of birth, passport numbers), file types (spreadsheets, Portable Document Format (PDF) files, databases) and confidence scores. The method, patterns plus validation plus an inventory, is the same.

## Further consideration

1. The order log still holds every customer's mail address. Does the shop need it there? What would SP 800-122's "minimum necessary" principle suggest, and what would the shop lose?
2. How would your scan miss a card number written `4111 1111 1111 1111` or `4111-1111-1111-1111`? Change the pattern to find both, and count how many new false positives it brings.
3. The masked log is clean, but `app1`'s journal, a crash dump or a database backup taken last week might not be. Where else would you look, and how would you scan each?

## Reference

- [NIST SP 800-122, Guide to Protecting the Confidentiality of Personally Identifiable Information (April 2010)](https://csrc.nist.gov/pubs/sp/800/122/final): §2.1 the definition of PII, quoted; §4.2.1 minimizing use, collection and retention, quoted in part.
- [NIST SP 800-53 Rev. 5, Release 5.2.0 (August 2025)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), read in the [OSCAL catalog](https://github.com/usnistgov/oscal-content/tree/main/nist.gov/SP800-53/rev5/json): AC-6 Least Privilege (quoted); SI-12, SI-12(1) and SI-12(3) titles.
- [PCI DSS v4.0.1, Requirements and Testing Procedures (June 2024)](https://www.pcisecuritystandards.org/document_library/): Requirement 3.2.1 retention and disposal, 3.4.1 masking on display, 3.5.1 rendering stored PAN unreadable, its applicability notes on logs and backups, and testing procedure 3.5.1.b. Summarized, not quoted; the standard is copyright PCI SSC.
- [ISO/IEC 7812-1:2017, Identification cards: Identification of issuers, Part 1: Numbering system](https://www.iso.org/standard/70484.html): Annex B, the Luhn formula for the check digit; the method as described in [Luhn algorithm (Wikipedia)](https://en.wikipedia.org/wiki/Luhn_algorithm), which also gives the errors it detects and misses (all single digits, almost all adjacent swaps, not 09 and 90) and its purpose, accidental errors rather than attacks; Luhn as an IBM scientist (Concepts).
- Hans P. Luhn, [Computer for Verifying Numbers, US patent 2,950,048](https://patents.google.com/patent/US2950048A/en), filed 6 January 1954, granted 23 August 1960, assigned to International Business Machines Corporation: the swapped-digit problem and the portable check-digit computer (Introduction; the Luhn check fold in Concepts).
- [Stripe, Testing](https://docs.stripe.com/testing): test card numbers 4242424242424242, 5555555555554444, 378282246310005 and 4000000000000002 (a generic decline); [Braintree, Testing](https://developer.paypal.com/braintree/docs/reference/general/testing/): Visa test number 4111111111111111.
- [GNU sed manual, Command-Line Options](https://www.gnu.org/software/sed/manual/html_node/Command_002dLine-Options.html): `-i` edits in place through a temporary output file; `-E` extended regular expressions.
- [GNU grep manual](https://www.gnu.org/software/grep/manual/grep.html): `-r`, `-h`, `-o`, `-E`, `-q`, `-c` and `\b` (Parts 1 and 3).
- [GNU tar manual](https://www.gnu.org/software/tar/manual/tar.html): `-x`, `-z`, `-O` (`--to-stdout`), `-f`.
- [GNU coreutils: ls, chgrp and chmod](https://www.gnu.org/software/coreutils/manual/html_node/index.html): the long listing, group ownership and numeric modes (Part 4).
- [SSA, Social Security Number Randomization FAQ](https://www.ssa.gov/employer/randomizationfaqs.html), [IRS Publication 4757](https://www.irs.gov/pub/irs-access/p4757_accessible.pdf), [NANPA, 555 Line Numbers](https://nanpa.com/numbering/555-line-numbers) and [RFC 2606 §3](https://www.rfc-editor.org/rfc/rfc2606.html): why the lab's SSNs, phone numbers and mail addresses can't belong to anyone.
