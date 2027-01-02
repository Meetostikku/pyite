# PCI DSS: protecting cardholder data

## Introduction

**What it is, and the problem it solves.** Every shop that takes a card payment makes a promise it may never have read: to protect the card
numbers that pass through its tills. The promise is the Payment Card Industry Data Security Standard
(PCI DSS), and it reaches far more businesses than any government security rule. A corner café with
one card reader, a web shop, a hotel chain and the company that runs a payment gateway all sit
under it.

This lesson walks through the standard in five steps. First, who writes and enforces it. Next, which
parts of a card's data you may keep and which you must delete at once. Then, the 12 requirements
traced along one real payment, followed by **scope** (which decides how much work compliance is) and
how a business proves it complies. All card numbers here are published test numbers such as
4111 1111 1111 1111, which no bank issues to a real customer.

**Where it came from.** The standard is written by a council that the card brands founded
together in 2006. "Who sets the rules, and who enforces them" starts with that story, because it
explains why a private standard reaches so many businesses.

**Where this lesson fits.** `compliance-primer` opened this module and set PCI DSS beside laws and
voluntary frameworks as the main example of a rule that binds you by contract. This lesson reads
the standard itself. `compliance-pci-scoping` then applies its scope and segmentation ideas to a
real network, and `compliance-reading-pii` widens the view from card data to all personal data.

## Before you start

- This module's primer: the difference between a law, a contract and a voluntary framework, and what
  an assessor means by evidence.
- What a firewall and a network segment are. The 22-security labs listed under "Where you'll see
  this" teach zones and segmentation; you don't need them to follow the lesson.

## Who sets the rules, and who enforces them

The standard is written by the Payment Card Industry Security Standards Council (PCI SSC), founded in
2006 by five card brands: American Express, Discover, JCB International, Mastercard and Visa. The
Council writes and maintains the standards, trains assessors and keeps lists of approved products.
It does not check anyone or fine anyone: its own site says plainly that its role is developing
standards, not enforcing them.

Enforcement is by **contract**. A shop that wants to take cards signs an agreement with an
**acquirer** (also called a merchant bank), the bank that processes its card payments. The acquirer,
in turn, must follow the card brands' rules, and those rules require PCI DSS.

So the chain of
obligation runs brand to acquirer to merchant. Whether a business must validate its compliance, and
how, is up to those that run the compliance programs: the brands and acquirers (PCI DSS v4.0.1
§2). Any consequence of falling short is therefore set by those contracts, not by a court.

```mermaid
flowchart TD
  SSC[PCI SSC: writes the standard] -.publishes.-> DSS[PCI DSS v4.0.1]
  B[card brands: Visa, Mastercard, ...] -->|brand rules require PCI DSS| A[acquirer: merchant bank]
  A -->|merchant agreement| M[merchant: the shop]
  B -->|rules for| SP[service providers: gateways, hosting]
  DSS -.applies to.-> M
  DSS -.applies to.-> SP
```

**It is not a law, mostly.** PCI DSS is a private industry standard. A few places have written it
into law: Nevada Revised Statutes (NRS) section 603A.215 requires businesses in Nevada that accept
payment cards to follow the current PCI DSS for those transactions. Where a requirement conflicts
with a country, state or local law, the law applies (PCI DSS v4.0.1 §1, "Limitations").

**Who it applies to.** Any entity that stores, processes or transmits card data, or could affect
its security (§2). That covers merchants, the banks on both sides of a payment, and **service
providers** such as payment gateways, hosting firms, or a company managing a shop's firewall.

Even a
shop that hands every payment to a third party keeps a duty. It must make sure the third party
protects the data, and some requirements (managing service providers, having an incident response
plan) still apply to it (§2).

**Versions.** v4.0 was published in March 2022, and v3.2.1 (the version older guides describe) was
retired on 31 March 2024. In June 2024, the Council published v4.0.1, a limited revision that
clarifies wording without adding new requirements. v4.0 was retired on 31 December 2024, leaving
v4.0.1 as the only active version. The future-dated requirements introduced in v4.0 became mandatory
on 31 March 2025.

```quiz
question: "A small shop's owner says: 'PCI DSS is a law, so the government will fine me if I don't comply.' What is the most accurate correction?"
choices:
  - text: "It's a contract obligation: the acquirer, under the card brands' rules, decides what the shop must validate and applies the penalties"
    correct: true
    why: "The Council writes the standard; brands and acquirers enforce it through the merchant agreement. Only a few laws, such as Nevada's NRS 603A.215, also require it."
  - text: "The PCI Security Standards Council audits shops and issues the fines"
    why: "The Council states that it develops standards and does not enforce them; it neither audits merchants nor fines them."
  - text: "It only applies to shops that store card numbers"
    why: "It applies to any entity that stores, processes or transmits card data, or could affect its security. A shop that never stores a number is still covered."
```

## What is on a card: cardholder data and sensitive authentication data

PCI DSS protects **account data**, and splits it into two kinds that are treated very differently
(PCI DSS v4.0.1 §2, Table 2):

| Kind | Elements | Plain meaning |
|---|---|---|
| **Cardholder Data (CHD)** | Primary Account Number (PAN), cardholder name, expiration date, service code | What identifies the account: the long number on the front, and details that go with it |
| **Sensitive Authentication Data (SAD)** | full track data (the magnetic stripe, or its equivalent on the chip), the card verification code, Personal Identification Numbers (PINs) and PIN blocks | What proves the card or the person is real during a payment |

The **PAN** is what makes data "cardholder data". The name, expiry date and service code only need
the standard's protection when they are stored or sent along with a PAN (§2). A list of customer
names on its own is a privacy matter, not a PCI one.

The **card verification code** is the three or
four digits printed on the card, which web shops ask for to show the buyer has the card in hand. A
**PIN block** is the PIN after the terminal has encrypted it.

The one rule worth memorizing: **sensitive authentication data is never stored after
authorization, even if it is encrypted** (Requirement 3.3.1). Authorization is finished when the
merchant gets the approve or decline answer back. Before that moment the data may sit in memory, and
if it is stored at all it must be strongly encrypted (3.3.2); after it, the data must be made
unrecoverable. The only exception is for card issuers, under their own rules (3.3.3).

Why so strict? The standard's guidance gives three reasons:

- With **full track data**, a criminal can copy the card and use it (3.3.1.1).
- With the **card verification code**, they can make fraudulent online and phone orders (3.3.1.2).
- With a **PIN**, they can make PIN-based payments (3.3.1.3).

The guidance also warns where such data hides: logs, debug and trace files, database tables and
memory dumps. Requirement 3 separates data a business may need later (the PAN, for refunds or
recurring payments) from data it never needs again once the payment is approved.

```show
title: What the till may keep after one card payment
text: Step through one card-present payment and watch what till1 holds before and after the acquirer answers.
simplifies: One terminal talks straight to the acquirer; real payments pass a gateway or processor and the card brand's network, and whether a PIN goes online depends on the card.
stage:
  nodes:
    card: {at: [40, 130], icon: "💳", label: "test card 4111…1111"}
    till1: {at: [300, 130], kind: host, label: "till1 · payment terminal"}
    acq: {at: [580, 130], icon: "🏦", label: "acquirer"}
  links:
    - card-till1
    - till1-acq
tables:
  "till1: data held":
    columns: [element, kind, state]
    rows: []
simulate:
  - caption: The customer inserts the card. till1 reads the chip, which carries the account number, the expiry date and the chip's equivalent of the full track data. The customer types a PIN, which the terminal encrypts at once into a PIN block.
    send:
      - {from: card, to: till1, label: "chip data + PIN", color: "#1c7ed6"}
    tables:
      "till1: data held":
        set:
          - [PAN 4111 1111 1111 1111, cardholder data, in memory]
          - [expiry date, cardholder data, in memory]
          - [chip track data, sensitive auth data, in memory]
          - [PIN block, sensitive auth data, in memory]
  - caption: till1 sends an authorization request to the acquirer, encrypted on its way across the Internet. Everything the issuer needs to decide goes in it.
    send:
      - {from: till1, to: acq, label: "authorization request", color: "#e8590c"}
    ports: {till1:acq: {text: "encrypted", tone: ok}}
  - caption: The acquirer relays the issuer's answer, approved. Authorization is now complete, and from this moment Requirement 3.3.1 applies.
    send:
      - {from: acq, to: till1, label: "approved", color: "#2b8a3e"}
  - caption: till1 wipes the sensitive authentication data. Encrypting it and keeping it would not be enough; it must be unrecoverable.
    ports: {till1:card: {text: "SAD wiped", tone: ok}}
    tables:
      "till1: data held":
        set:
          - [chip track data, sensitive auth data, deleted]
          - [PIN block, sensitive auth data, deleted]
  - caption: "The shop keeps the PAN only because it needs it for refunds, and only in an unreadable form, here a token from its payment provider. Refunds don't need the expiry date, so it isn't kept, and the receipt shows only the last four digits. In the end till1 holds no sensitive authentication data and no readable card number."
    tables:
      "till1: data held":
        set:
          - [PAN 4111 1111 1111 1111, cardholder data, "stored as token"]
          - [receipt, cardholder data, "printed ************1111"]
          - [expiry date, cardholder data, deleted]
```

```quiz
question: "A web shop's developer wants to keep each customer's card verification code, strongly encrypted, so returning customers can pay with one click. Is that allowed?"
choices:
  - text: "No: sensitive authentication data must not be stored after authorization, encrypted or not"
    correct: true
    why: "Requirement 3.3.1 forbids keeping it after authorization even if encrypted; one-click payments use a stored PAN (protected) or a token instead."
  - text: "Yes, as long as the encryption key is kept on a different server"
    why: "Key separation is how stored PANs are protected; for sensitive authentication data, no form of storage after authorization is allowed."
  - text: "Yes, because the code is cardholder data, like the expiry date"
    why: "The card verification code is sensitive authentication data, the kind that is never kept after authorization."
```

## Showing a card number and storing it

A card number needs protecting in two different places, and PCI DSS uses two different words for
them. **Masking** is about what people *see*; **rendering unreadable** is about what is *stored*.
Mixing them up is one of the commonest mistakes, and the standard warns they are not
interchangeable (Requirement 3.4.1 guidance).

**Masking (Requirement 3.4.1).** When a PAN appears on a screen, report or receipt, it must be
masked. At most the **Bank Identification Number (BIN)** (the leading digits identifying the issuing
bank) and the last four digits may be visible. Only staff with a documented business need may see
more.

The guidance adds: show only what the task needs. A call center agent confirming a card needs
`**** **** **** 1111`; a fraud analyst routing by issuer may need the BIN too. Masking changes only
the display: the full number may still sit in the database behind it.

**Rendering unreadable (Requirement 3.5.1).** Wherever a PAN is **stored**, in a database, a file,
a log or a backup, it must be unreadable, by one of four methods:

| Method | What it does | Test card 4111 1111 1111 1111 becomes | Can the shop get the number back? |
|---|---|---|---|
| **Truncation** | removes digits for good | `411111******1111` (digits gone, not hidden) | no |
| **Index token** | replaces the number with a stand-in; the real one lives in a separate, protected token vault | `tok_8f3a91c2` (made up) | only through the vault |
| **One-way hash** | a keyed, strong hash of the whole PAN (3.5.1.1) | a fixed-length digest | no, but the same PAN always gives the same hash, so it can be matched |
| **Strong encryption** | reversible encryption, with key management processes | ciphertext | yes, with the key, which must itself be protected |

Two traps the standard calls out. First, if a hashed version and a truncated version of the same
PAN sit in one environment, someone could combine them to rebuild the number. Extra controls must
stop that (3.5.1). Second, encrypting the data does not by itself take a system out of scope. Any
system that encrypts, decrypts or manages the keys stays in scope, and so does encrypted data stored
alongside its key (§4, "Encrypted Cardholder Data and Impact on PCI DSS Scope").

An everyday analogy: masking is a cashier covering most of your card with a thumb while reading it
back to you. Truncation is cutting the card in half and throwing away the middle. The analogy stops
at tokens, which work like a cloakroom ticket: worthless to a thief, while the cloakroom (the
vault) still holds the coat and must be guarded.

```mermaid
flowchart TD
  P[PAN 4111 1111 1111 1111] --> Q{where is it?}
  Q -->|on a screen or receipt| M["mask: at most BIN + last four, Req 3.4.1"]
  Q -->|stored anywhere| U{render unreadable, Req 3.5.1}
  U --> T[truncate]
  U --> K[index token]
  U --> H[keyed hash]
  U --> E[strong encryption + key management]
```

```quiz
question: "The order screen shows `************1111`, but the database column behind it holds the full number in plain text. Does the shop meet Requirement 3?"
choices:
  - text: "No: the display is masked (3.4.1), but the stored PAN must also be rendered unreadable (3.5.1)"
    correct: true
    why: "Masking protects what people see; it says nothing about storage. The stored number needs truncation, a token, a keyed hash or encryption."
  - text: "Yes: masking the number is the same as truncating it"
    why: "Truncation removes digits from the stored data for good; masking only hides them on the screen, and the standard says the terms are not interchangeable."
  - text: "Yes, because the database server is on the inside of the firewall"
    why: "A firewall limits who can reach the server; Requirement 3.5.1 applies to stored PANs wherever they are, inside or not."
```

## The 12 requirements, along one payment

PCI DSS v4.0.1 has 12 principal requirements grouped under six goals (§1, Table 1). Each one
breaks into numbered sub-requirements with testing procedures; the table gives each in plain words
with one example of what it means on a shop's network. The sub-requirement numbers are where an
assessor would look.

| Goal | # | In plain words | On a real network |
|---|---|---|---|
| Build and keep a secure network and systems | 1 | Put network security controls (firewalls and the like) around card data, allowing only the traffic that is needed | fw1 lets the till reach the payment gateway on Hypertext Transfer Protocol Secure (HTTPS) and drops everything else into and out of the card zone (1.3.1, 1.3.2) |
| | 2 | Configure every system securely, never as it came out of the box | the router's and the till's default admin accounts are disabled or get new passwords (2.2.2) |
| Protect account data | 3 | Keep as little stored card data as possible and protect what is kept | no sensitive authentication data after approval (3.3.1); stored PANs tokenized (3.5.1) |
| | 4 | Encrypt card data strongly when it crosses open, public networks | the till's connection to the acquirer uses current Transport Layer Security (TLS), trusted and unexpired certificates, no fallback to old versions (4.2.1) |
| Run a vulnerability management program | 5 | Protect systems from malicious software | anti-malware on the back-office PC, unless a written evaluation shows a system isn't at risk (5.2.1) |
| | 6 | Build and maintain secure systems and software | critical security patches installed within a month of release (6.3.3) |
| Use strong access control | 7 | Give access to card data only to those whose job needs it | cashiers can take payments but cannot open the payment database (7.2.1) |
| | 8 | Identify every user and authenticate them properly | administrators need Multi-Factor Authentication (MFA) to reach the card zone from anywhere other than the console (8.4.2); passwords of at least 12 characters (8.3.6) |
| | 9 | Restrict physical access to card data | the payment terminals are checked for tampering and skimmers (9.5.1.2); paper with card numbers is cross-cut shredded (9.4.6) |
| Monitor and test networks regularly | 10 | Log and monitor all access to systems and card data | audit logs on for every in-scope system (10.2.1), security events reviewed every day (10.4.1) |
| | 11 | Test security regularly | internal vulnerability scans every three months, external ones by an Approved Scanning Vendor (ASV) (11.3.1, 11.3.2); segmentation tests (11.4.5) |
| Keep an information security policy | 12 | Back it all with written policies and programs | an incident response plan that says who calls the acquirer (12.10.1); scope confirmed every 12 months (12.5.2) |

The same payment as in the last card, now with the shop's network around it. Watch which
requirement guards each hop.

```show
title: One card payment, and the requirement that guards each hop
text: Step through a payment from the till to the acquirer, then the support and testing around it.
simplifies: One switch and one firewall stand for the shop's network, and the acquirer for the whole payment chain. Each requirement has dozens of sub-requirements; only the one that fits the hop is named.
stage:
  nodes:
    till1: {at: [40, 150], kind: host, label: "till1"}
    sw1: {at: [220, 150], kind: switch, label: "sw1 · card zone"}
    log1: {at: [220, 290], kind: server, label: "log1"}
    fw1: {at: [420, 150], kind: gateway, label: "fw1"}
    admin: {at: [420, 290], kind: host, label: "admin laptop"}
    inet: {at: [620, 150], kind: cloud, label: "Internet"}
    acq: {at: [820, 150], icon: "🏦", label: "acquirer"}
  links:
    - till1-sw1
    - sw1-log1
    - sw1-fw1
    - fw1-admin
    - fw1-inet
    - inet-acq
tables:
  "requirements on this payment":
    columns: [requirement, what it protects here]
    rows: []
simulate:
  - caption: The card is read at till1. The terminal itself must be inspected for skimmers and tampering, and the till must run hardened, patched software without vendor default passwords.
    ports: {till1:sw1: {text: "Req 2, 6, 9", tone: info}}
    tables:
      "requirements on this payment":
        set:
          - ["2, 6", "till1: secure config, patched"]
          - ["9", "terminal checked for tampering"]
  - caption: The request crosses sw1 to fw1. fw1 only allows till1 to reach the payment gateway; any other traffic into or out of the card zone is denied.
    send:
      - {path: [till1, sw1, fw1], label: "auth request", color: "#e8590c"}
    ports: {fw1:sw1: {text: "Req 1 · 1 flow", tone: ok}}
    tables:
      "requirements on this payment":
        set:
          - ["1", "fw1: only needed flows"]
  - caption: Leaving the shop, the request crosses the Internet, an open, public network, so it travels inside TLS with a valid certificate.
    send:
      - {path: [fw1, inet, acq], label: "TLS · auth request", color: "#e8590c"}
    ports: {fw1:inet: {text: "Req 4 · TLS", tone: ok}}
    tables:
      "requirements on this payment":
        set:
          - ["4", "encrypted over the Internet"]
  - caption: The approval comes back. till1 wipes the sensitive authentication data and stores only a token for refunds.
    send:
      - {path: [acq, inet, fw1, sw1, till1], label: "approved", color: "#2b8a3e"}
    tables:
      "requirements on this payment":
        set:
          - ["3", "no SAD kept, PAN as token"]
  - caption: Every step was logged to log1, which keeps the records and gets a daily review. log1 never sees a card number, but it is in scope because it supports the card zone's security.
    send:
      - {path: [till1, sw1, log1], label: "audit log", color: "#1c7ed6"}
      - {path: [fw1, sw1, log1], label: "audit log", color: "#1c7ed6", at: 0.5}
    tables:
      "requirements on this payment":
        set:
          - ["10", "logged, reviewed daily"]
  - caption: "Later an administrator connects to fix till1. fw1 only lets the admin laptop in after a password and a second factor, and only to till1's management port. The laptop itself runs anti-malware, because it reaches the card zone."
    send:
      - {path: [admin, fw1, sw1, till1], label: "SSH + MFA", color: "#1c7ed6"}
    ports: {fw1:admin: {text: "Req 7, 8 · MFA", tone: ok}}
    tables:
      "requirements on this payment":
        set:
          - ["5", "anti-malware on the admin laptop"]
          - ["7, 8", "named admin, MFA, least privilege"]
  - caption: Every three months, scans look for missing patches and open ports, and the written incident response plan says whom to call if something is found. Those are Requirements 11 and 12, which cover the whole picture.
    send:
      - {path: [admin, fw1, sw1, till1], label: "internal scan", color: "#1c7ed6"}
    tables:
      "requirements on this payment":
        set:
          - ["11", "quarterly scans, segmentation tests"]
          - ["12", "policy, scope, incident plan"]
  - caption: "All 12 requirements met on one payment's path, and none of them alone was enough: a tight firewall didn't encrypt, and encryption didn't stop a skimmer. Every system on this picture, log1 and the admin laptop included, is checked against them, which is why the next section is about keeping that set small."
```

```quiz
question: "The shop's till connects to the acquirer over plain unencrypted Hypertext Transfer Protocol (HTTP), even though the shop's firewall only allows that one connection. Is the card data protected on its way?"
choices:
  - text: "No: the firewall limits who can connect, but anyone on the public network the data crosses can still read it, so encryption in transit is a separate requirement that is not met"
    correct: true
    why: "A tight firewall rule (Requirement 1) limits who can talk; it does nothing for data read in transit across the Internet. Requirement 4 (4.2.1) asks for strong cryptography such as current TLS."
  - text: "Yes, because the firewall rule is tight"
    why: "Each requirement stands on its own. Meeting the firewall requirement does not cover encryption in transit."
  - text: "Only if the data is also stored encrypted"
    why: "Storage and transit are separate questions. Data on the move across a public network needs its own protection, whatever happens to it at rest."
```

## The cardholder data environment: what is in scope

The work of PCI DSS depends on how many systems it applies to, and that set is called its **scope**.
At its center is the **Cardholder Data Environment (CDE)** (PCI DSS v4.0.1 §4):

- system components, people and processes that store, process or transmit cardholder data or
  sensitive authentication data, **and**
- system components that handle none of it but have **unrestricted connectivity** to those that do.

Around the CDE, the scope also takes in anything that **could affect the security** of the card
data, even with no card data of its own. "System components" is meant broadly: network devices,
servers, virtual machines and containers, cloud services, workstations, printers, software, and
even the tools that deploy code to the CDE (§4).

The Council's information supplement *Guidance for PCI DSS Scoping and Network Segmentation* (version
1.1, May 2017) gives a practical way to sort every system, in three categories, checked from the top
down. A system falls into the first category whose description it matches:

| Category | A system is in it if… | Example in a shop |
|---|---|---|
| **CDE systems** | it stores, processes or transmits card data, **or** it sits on the same network segment (subnet, Virtual LAN (VLAN)) as a system that does | the tills; the store server holding tokens; an office PC plugged into the tills' VLAN |
| **Connected-to or security-impacting** | it is on another network but can reach the CDE (directly or through a jump server); or it can change how the CDE is secured or how card data is handled; or it provides a security service the CDE relies on (filtering, patches, authentication, time, log storage); or it does the segmenting | fw1; the log server; the Domain Name System (DNS) server the tills use; the authentication server that admins log in through |
| **Out of scope** | it handles no card data, is on another segment, cannot reach any CDE system, cannot reach it through an in-scope system, and matches nothing above | a guest Wi-Fi laptop on its own network that fw1 blocks from everything in the shop |

Both upper categories are fully in scope: each system is checked against every requirement that
applies to it. The supplement is explicit that a limited connection still counts: a server that may
reach the CDE on just one port is in scope, so its controls can be verified. And out of scope does
not mean safe: the supplement still recommends good security everywhere, because an attacker who
owns an out-of-scope laptop will look for a path in.

```mermaid
flowchart TD
  S[a system] --> Q1{stores, processes or transmits card data, or on the CDE's segment?}
  Q1 -->|yes| C[CDE system: in scope]
  Q1 -->|no| Q2{can reach the CDE, affect its security, serve it or segment it?}
  Q2 -->|yes| I[connected-to or security-impacting: in scope]
  Q2 -->|no| O[out of scope: still secure it]
```

Who draws the line? The business does, every year. Requirement 12.5.2 has it document and confirm
its scope at least once every 12 months and after significant changes: every data flow, every place
account data lives, every system connected to the CDE. The assessor then checks that scope during the
assessment; the two are separate activities (§4, "Annual PCI DSS Scope Confirmation").

<details class="deeper"><summary>Going deeper: modern networks, zero trust and the cloud</summary>

In September 2024 the Council published a second supplement, *PCI DSS Scoping and Segmentation
Guidance for Modern Network Architectures*, from a special interest group. It covers how zero trust
designs, microsegmentation and multi-cloud environments change the scope boundary, and how to keep an
inventory of cloud systems that exist only for minutes. Like all supplements, it explains the
standard and does not change it.

The ideas from `security-reading-zero-trust` (an enforcement point
in front of every resource) map onto it directly: each enforcement point is a segmenting control, so
it is itself in scope.

</details>

```quiz
question: "A time server gives the correct time to the tills and the store server. It never sees a card number. Where does it belong?"
choices:
  - text: "Connected-to or security-impacting: in scope, because the CDE relies on it for a security function"
    correct: true
    why: "Accurate time is what makes the audit logs trustworthy; the scoping supplement lists time servers among the systems that support PCI DSS requirements."
  - text: "Out of scope, because it stores no card data"
    why: "Handling no card data is only one of the out-of-scope tests; a system the CDE depends on for security is in scope."
  - text: "In the CDE itself"
    why: "Only if it handled card data or sat on the CDE's own segment. Here it serves the CDE from elsewhere, which is the connected-to category."
```

## Segmentation: shrinking the scope

On a **flat network**, where every device can reach every other one, the whole network is in scope
(§4, "Segmentation"). The office PCs, the printer and the manager's laptop all become CDE systems,
each one needing logging, patching, anti-malware and access control to PCI DSS standard.

**Segmentation** cuts the CDE off from the rest. PCI DSS does not require it, but strongly
recommends it. It shrinks the scope, cuts assessment cost and effort, and lowers risk by gathering
card data into fewer, better-guarded places. It can be done with firewalls, routers with strict
access lists, or other technology that limits which networks reach which (§4). The test is strict: a
system is out of scope only if, even when fully compromised, it **could not** affect the card data.

An analogy: a bank does not guard its whole building like the vault. It puts the money in one
room with one door, and guards the door. The analogy stops at the walls: a network "wall" is a set of
rules, and one extra rule can quietly open a hole, which is why it has to be tested.

```show
title: A flat shop network, then a firewall cuts out the CDE
text: Step through the same shop before and after segmentation, and watch the office PC leave scope, and come back.
simplifies: One switch and one firewall with two zones; a real design would add VLANs, a management network and rules for updates and time. The segmentation test is shown as a few probes.
stage:
  nodes:
    office: {at: [40, 60], kind: host, label: "office PC"}
    till1: {at: [40, 250], kind: host, label: "till1"}
    pay1: {at: [260, 300], kind: server, label: "pay1 · store server"}
    sw1: {at: [260, 160], kind: switch, label: "sw1"}
    fw1: {at: [480, 160], kind: gateway, label: "fw1"}
    inet: {at: [700, 160], kind: cloud, label: "Internet · acquirer"}
  links:
    - office-sw1
    - till1-sw1
    - pay1-sw1
    - sw1-fw1
    - office-fw1
    - fw1-inet
start:
  links: {office:fw1: down}
tables:
  "scope":
    columns: [system, category]
    rows:
      - [till1, CDE]
      - [pay1, CDE]
      - [office PC, "CDE (same VLAN)"]
      - [fw1, security-impacting]
simulate:
  - caption: The shop is flat. The office PC shares sw1 and the VLAN with till1 and pay1, so it is a CDE system. When a phishing email infects it, the malware reaches pay1 directly.
    send:
      - {path: [office, sw1, pay1], label: "malware probe", color: "#c92a2a"}
  - caption: The office PC is moved to its own port on fw1, a separate office zone. sw1 now carries only the card zone.
    links: {office:sw1: down, office:fw1: up}
    ports: {fw1:office: {text: "office zone", tone: info}, fw1:sw1: {text: "card zone", tone: info}}
  - caption: fw1's rules allow only the flows the card zone needs, such as pay1 to the acquirer over HTTPS. Everything from the office zone into the card zone is denied.
    send:
      - {path: [pay1, sw1, fw1, inet], label: "HTTPS to acquirer", color: "#e8590c"}
      - {path: [office, fw1, sw1, pay1], label: "malware probe", color: "#c92a2a", at: 0.8, drop: "office → card: deny"}
  - caption: A segmentation test (Requirement 11.4.5) probes every card-zone address and port from the office zone. Every probe is dropped, the results are saved as evidence, and the office PC leaves scope. fw1 stays in scope, because it does the segmenting.
    send:
      - {path: [office, fw1], label: "scan till1", color: "#1c7ed6", drop: "deny"}
      - {path: [office, fw1], label: "scan pay1", color: "#1c7ed6", at: 0.6, drop: "deny"}
    ports: {fw1:office: {text: "test: isolated", tone: ok}}
    tables:
      "scope":
        set:
          - [office PC, out of scope]
  - caption: "Months later someone adds a rule so the office PC can pull sales reports from pay1. The office PC can now reach the CDE, so it is back in scope as a connected-to system, and the segmentation must be tested again after this change. One rule undid the work: segmentation only shrinks scope while it is kept and tested, which you do in compliance-pci-scoping."
    send:
      - {path: [office, fw1, sw1, pay1], label: "report :8080", color: "#e8590c"}
    ports: {fw1:office: {text: "1 rule to CDE", tone: warn}}
    tables:
      "scope":
        set:
          - [office PC, connected-to]
```

**Segmentation must be tested.** If a business relies on segmentation to shrink its scope,
Requirement 11.4.5 requires penetration testing at least once every 12 months and after any change
to segmentation controls. The test must cover every segmentation control and confirm that the CDE is
isolated from every out-of-scope system. A qualified tester who is organizationally independent (not
necessarily an assessor) must run it.

For service providers, Requirement 11.4.6 raises that to at least once every six months, because
their networks are bigger, change more often, and a failure exposes many customers' data. The
guidance suggests host discovery and port scans from out-of-scope networks as the technique, which
is what you will run from the office network in `compliance-pci-scoping`.

```quiz
question: "A merchant's segmentation test last spring passed. In the autumn, a new firewall rule lets the warehouse network reach the payment server. What does PCI DSS expect?"
choices:
  - text: "The warehouse systems are now in scope, and the segmentation must be tested again after the change"
    correct: true
    why: "Any system that can reach the CDE is in scope, and 11.4.5 requires a test after any change to segmentation controls, not only once a year."
  - text: "Nothing until next spring's yearly test"
    why: "Twelve months is the longest gap; a change to the segmentation controls triggers a new test."
  - text: "Nothing, because the rule only opens one port"
    why: "The scoping supplement says a connection limited to specific ports still puts the system in scope."
```

## Proving it: self-assessment or an assessor's report

A business shows it complies in one of two ways, and its acquirer or the card brands decide which
(PCI DSS v4.0.1 §12):

- A **Self-Assessment Questionnaire (SAQ)**: the business checks itself against the requirements
  that fit its payment setup, and signs the result.
- A **Report on Compliance (ROC)**: a formal assessment written in the Council's template. It is
  usually done by a **Qualified Security Assessor (QSA)**, trained and listed by the Council and
  working for an independent assessor company.

Either way, the result is summarized in an **Attestation of Compliance (AOC)**, a signed declaration
on the Council's official form. It goes to the acquirer or brand along with any other requested
documents, such as external scan reports (§12).

The SAQs are cut to fit: the less a merchant touches card data, the shorter its questionnaire
(*SAQ Instructions and Guidelines*, v4.0.1 revision 1, April 2025):

| SAQ | Who it is for, in outline |
|---|---|
| A | online or mail and phone-order merchants that hand every card data function to compliant third parties, for example a payment page entirely hosted by the provider |
| A-EP | web shops whose own site does not receive card data but controls or affects the payment page the customer sees |
| B | only imprint machines or standalone dial-out terminals, nothing stored electronically |
| B-IP | only standalone approved terminals with an Internet Protocol (IP) connection to the processor |
| C-VT | staff key in one transaction at a time into a third party's web-based virtual terminal, on an isolated computer |
| C | payment application systems, such as a till system, connected to the Internet, with no electronic storage |
| P2PE | only terminals in a listed Point-to-Point Encryption (P2PE) solution, which encrypts the card data inside the terminal |
| SPoC | a phone or tablet with a listed secure card reader, new in v4.x |
| D | every other merchant (SAQ D for Merchants), and every service provider allowed to self-assess (SAQ D for Service Providers) |

The brands sort merchants into **levels**, mostly by yearly card transaction volume. Visa, for
example, counts its transactions over 12 months, and its acquirers make sure each merchant validates
at the right level. Each brand sets its own thresholds and validation rules, and they can change, so
they are not listed here; the acquirer tells you which applies.

```mermaid
flowchart TD
  A[acquirer or brand: which validation?] --> Q{SAQ-eligible?}
  Q -->|yes| S[self-assessment: pick the SAQ that fits]
  Q -->|no| R["assessment by a QSA: Report on Compliance"]
  S --> AOC[Attestation of Compliance, signed]
  R --> AOC
  AOC --> SUB[sent to acquirer or brand, with ASV scan reports]
```

```quiz
question: "A café's only card acceptance is a standalone terminal from a listed Point-to-Point Encryption solution, which encrypts the card data inside the terminal. How does the café find out how to validate?"
choices:
  - text: "Compare how it actually takes cards with each SAQ's eligibility description, pick the one that fits, and confirm with its acquirer"
    correct: true
    why: "SAQs are cut to how a merchant handles card data, and the acquirer decides which validation applies. Here the description for listed P2PE terminals fits, if the acquirer agrees."
  - text: "Always order a Report on Compliance by a QSA, to be safe"
    why: "A ROC is needed when the acquirer or brand requires one; otherwise the merchant uses the SAQ that matches how it takes cards."
  - text: "Do nothing: an encrypting terminal takes the café out of PCI DSS entirely"
    why: "The standard notes that a listed P2PE solution reduces the requirements a lot but does not remove PCI DSS altogether."
```

## Two ways to meet a requirement: defined and customized

v4.x offers two approaches (PCI DSS v4.0.1 §8). In the **defined approach**, the business meets
each requirement as written and the assessor runs the testing procedures printed beside it. It is
the default and suits most businesses. If a legitimate, documented constraint stops a requirement
being met as written, a **compensating control** can stand in, documented on a worksheet and
reviewed every year (Appendices B and C).

In the **customized approach**, the business meets a requirement's stated **Customized Approach
Objective** in its own way. For segmentation testing, the objective is roughly that segmentation is
checked by regular technical testing to stay effective. A business could, for example, propose
its own automated reachability tests to meet that objective instead of the defined penetration test.

There are no printed tests,
so the assessor must design them, and the business must show at least the security the defined
requirement gives, with more documentation. It is meant for risk-mature organizations, and not every
requirement offers it. Both can be mixed in one assessment.

```mermaid
flowchart TD
  R[one PCI DSS requirement] --> D{as written?}
  D -->|yes| DA[defined approach: the standard's testing procedures]
  D -->|constraint, documented| CC[defined approach with a compensating control]
  D -->|own design meets the objective| CA[customized approach: the assessor derives the tests]
```

## Summary

- PCI DSS is an industry standard enforced by contract: the card brands bind the acquirer, and the acquirer binds the shop. The council that writes it doesn't enforce it.
- Sensitive authentication data is never kept after authorization, even encrypted. The card number may be kept if there is a need for it, but only in an unreadable form.
- Masking protects what people see. Truncation, tokens, keyed hashes and encryption protect what is stored. One doesn't replace the other.
- The 12 requirements sit under six goals, and no single one protects a payment alone.
- Scope takes in the cardholder data environment and every system that can reach it or affect its security, even over one port.
- Segmentation isn't required, but it shrinks the scope. It has to be tested at least every 12 months (every six for service providers) and after every change to it.
- A business proves compliance with a self-assessment or an assessor's report, and its acquirer or the brands decide which.
- The defined approach meets a requirement as written. The customized approach meets its objective another way, with more documentation.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Acquirer | The bank that processes a merchant's card payments and enforces PCI DSS by contract | Who sets the rules, and who enforces them |
| Cardholder data | The card number, and the name, expiry date and service code kept with it | What is on a card: cardholder data and sensitive authentication data |
| Sensitive authentication data | Track data, the card verification code and the PIN: never kept after authorization | What is on a card: cardholder data and sensitive authentication data |
| Masking | Hiding digits when a card number is shown | Showing a card number and storing it |
| Truncation | Removing digits from a stored card number for good | Showing a card number and storing it |
| Index token | A stand-in for a card number; the real one sits in a protected vault | Showing a card number and storing it |
| Scope | The set of systems, people and processes that PCI DSS applies to | The cardholder data environment: what is in scope |
| Cardholder data environment | The systems that store, process or transmit card data, and those with unrestricted connectivity to them | The cardholder data environment: what is in scope |
| Connected-to or security-impacting | A system outside that environment that can reach it or affect its security; still in scope | The cardholder data environment: what is in scope |
| Segmentation | Cutting the cardholder data environment off from other networks | Segmentation: shrinking the scope |
| Self-Assessment Questionnaire | A business's own check against the requirements that fit its payment setup | Proving it: self-assessment or an assessor's report |
| Report on Compliance | A formal assessment, usually by a Qualified Security Assessor | Proving it: self-assessment or an assessor's report |

## Check your understanding

1. A hotel's booking system stores guests' card numbers, names and expiry dates, encrypted with a key
   kept on the same server. Which of these is cardholder data, and is the encryption enough to take
   that server out of scope?
2. A help desk screen shows full card numbers to every agent. What protection is missing, and how do
   you fix the display without changing how the numbers are stored?
3. A shop's office network and card terminals share one VLAN. Name two ways to bring the office out
   of scope, and what evidence an assessor would ask for.
4. Why is the firewall that separates the CDE from the office in scope, even though no card number is
   ever stored on it?
5. A service provider and a merchant both use segmentation. Where in the standard would you look to
   find how often each must test it, and what makes a provider's segmentation riskier than a single
   merchant's?

## Where you'll see this

- `compliance-pci-scoping`: a shop on one flat network; you list the systems that touch card data,
  cut the CDE out with nftables zones on fw1, and prove it with a segmentation test from the office network.
- `compliance-pii-discovery`: find full card numbers left in an application log, check
  them with the Luhn test, and mask what must stay to the last four digits.
- `compliance-controls-boundary`: deny by default and allow by exception on fw1, the same mechanism
  Requirement 1 asks for.
- `compliance-troubleshooting`: assessor findings to repeat, trace and fix with fresh evidence.
- `security-firewalls-zones` and `security-segmentation-vlan-zones`, `security-segmentation-vrf`,
  `security-segmentation-microsegmentation`: the firewalls, zones and segmentation methods this
  lesson relies on.
- `baseline-*` (36-cyber-hardening): scanning Linux hosts against a PCI DSS profile with OpenSCAP.

## Reference

- [PCI SSC Document Library](https://www.pcisecuritystandards.org/document_library/) — official source for:
  - *PCI DSS v4.0.1, Requirements and Testing Procedures* (June 2024; copy read via [a publicly hosted PDF of v4.0.1](https://www.middlebury.edu/sites/default/files/2025-01/PCI-DSS-v4_0_1.pdf), summarized, not quoted, copyright PCI SSC): Document Changes (v4.0 March 2022, v4.0.1 June 2024); §1 Table 1 (12 requirements, six goals) and "Limitations"; §2 applicability, Table 2 account data, Table 3 storage; §4 scope of the CDE, system components, annual scope confirmation, segmentation, encrypted data and scope; §8 defined and customized approaches, compensating controls; §11 and §12 ROC and assessment process with the AOC; Requirements 1.3.1, 1.3.2, 2.2.2, 3.3.1–3.3.3 (with the purpose notes of 3.3.1.1–3.3.1.3), 3.4.1 (masking and its guidance), 3.5.1, 3.5.1.1, 4.2.1, 5.2.1, 6.3.3, 7.2.1, 8.3.6, 8.4.2, 9.4.6, 9.5.1.2, 10.2.1, 10.4.1, 11.3.1, 11.3.2, 11.4.5, 11.4.6, 12.5.2, 12.10.1; Appendix G glossary (acquirer, merchant, service provider, masking, truncation, card verification code, authorization).
  - *PCI DSS Self-Assessment Questionnaire Instructions and Guidelines*, v4.0.1 revision 1 (April 2025; [PDF](https://dyaid2ib0e53p.cloudfront.net/wp-content/uploads/SAQ-Instructions-Guidelines-PCI-DSS-v4-0-1-r1.pdf)): SAQ overview and eligibility, the SAQ types table (A to D, SPoC new in v4.x), the AOC as part of each SAQ.
- [PCI SSC blog: Just published, PCI DSS v4.0.1 (11 June 2024)](https://blog.pcisecuritystandards.org/just-published-pci-dss-v4-0-1): limited revision, v4.0 retired 31 December 2024, future-dated requirements effective 31 March 2025 unchanged
- [PCI SSC blog: Now is the time to adopt the future-dated requirements of PCI DSS v4.x](https://blog.pcisecuritystandards.org/now-is-the-time-for-organizations-to-adopt-the-future-dated-requirements-of-pci-dss-v4-x): v3.2.1 retired 31 March 2024
- [PCI SSC: About us](https://www.pcisecuritystandards.org/about_us/): founded 2006 by American Express, Discover, JCB International, Mastercard and Visa; the Council develops standards and does not enforce them
- [PCI SSC Information Supplement: Guidance for PCI DSS Scoping and Network Segmentation, v1.1 (May 2017)](https://listings.pcisecuritystandards.org/documents/Guidance-PCI-DSS-Scoping-and-Segmentation_v1_1.pdf): §3 the three scoping categories, their order and criteria; §3.1 verifying out-of-scope systems
- [PCI SSC blog: PCI DSS Scoping and Segmentation Guidance for Modern Network Architectures (9 September 2024)](https://blog.pcisecuritystandards.org/new-information-supplement-pci-dss-scoping-and-segmentation-guidance-for-modern-network-architectures): zero trust, microsegmentation, multi-cloud scope
- [PCI SSC FAQ: Which SAQ should I complete?](https://www.pcisecuritystandards.org/faq/articles/Frequently_Asked_Question/which-self-assessment-questionnaire-saq-should-i-complete): the acquirer or brand decides eligibility and which SAQ
- [Nevada Revised Statutes 603A.215](https://www.leg.state.nv.us/nrs/nrs-603a.html): Nevada businesses that accept payment cards must comply with the current PCI DSS
- [Visa: Account information security program and PCI](https://corporate.visa.com/en/resources/security-compliance.html): merchant levels by Visa transaction volume over 12 months; acquirers ensure merchants validate at the right level
