# Why frameworks, controls and audits exist

## Introduction

**What it is, and the problem it solves.** A security team that writes nothing down still makes
choices. It decides which servers get patched first, who may log in, and what gets logged. Frameworks, controls and audits exist so those choices
are made on purpose, written in a shared language, and checked by someone independent.

The whole field follows one simple chain. Start with **risk** (what could go wrong and how bad it
would be). Turn that into a high-level **outcome** in a framework, then a **control**, then an exact
**setting** on a server, and finally **evidence** that an auditor can check.

Every rule in this module began as someone's answer to "what could go wrong, and how bad would it
be?".

**Where it came from.** The framework at the center of this module, the National Institute of
Standards and Technology (NIST) Cybersecurity Framework (CSF), has a short and public origin.

**The order.** Executive Order 13636, *Improving Critical Infrastructure Cybersecurity*, signed on
12 February 2013, began by saying that repeated cyber intrusions into critical infrastructure showed
security had to improve. It wrote no new rules. It asked NIST to lead the building of a framework to
reduce cyber risk, using voluntary consensus standards and industry best practices wherever
possible, with open public review, and to publish it within a year. A separate voluntary program
would encourage owners and operators to adopt it.

**Built in public.** A request for information on 26 February 2013 drew over 270 responses, and
five workshops around the country, from Pittsburgh to San Diego, gathered comments from over 3,000
attendees. A preliminary version came out on 1 July 2013 and Version 1.0 on 12 February 2014, a
year to the day after the order.

The card in "Why NIST wrote it" steps through that year, and the rest of that section shows what
the framework became.

**Where it's used today.** Each kind of rule has its own reach. United States federal agencies must
protect their systems under the Federal Information Security Modernization Act of 2014 (FISMA) and
meet NIST's mandatory standards. Anyone who stores, processes or transmits payment card data is bound
by the Payment Card Industry Data Security Standard (PCI DSS) through the contract that lets them
take cards. The European Union's General Data Protection Regulation (GDPR) covers anyone processing
personal data. CSF 2.0 is written for organizations of every size and sector, not only government.
"Where the rules come from" explains each of them.

**Where this lesson fits.** This primer opens the module and tells the field's story once. The
readings that follow explain one kind of document each: `compliance-reading-nist-controls` (the
control catalog), `compliance-reading-stigs` (configuration checklists), `compliance-reading-pci`
(card data) and `compliance-reading-pii` (personal data). The labs take single controls down to
settings and evidence, starting with the `compliance-controls` series (`compliance-controls-failed-logins` first). "How this
module fits together" draws the whole map.

## Before you start

- `security-reading-threat-model` (22-security): how to think like a defender, with confidentiality,
  integrity, availability and threat modeling with STRIDE. This module adds the compliance side.
- What a server, a password login and a firewall are. The lesson assumes no knowledge of laws,
  standards or audits.

## Risk: the reason for all of it

**Risk** is how worried you should be about something that might happen. It has two parts: how
**likely** it is, and how bad the **impact** would be. NIST puts it formally in Special Publication (SP) 800-30. Risk is "a measure of the
extent to which an entity is threatened by a potential circumstance or event", weighed by impact and
likelihood.

A bicycle makes it concrete. Leave it unlocked outside a station every day and theft is likely;
if it's the bike you ride to work, the impact is high. Leave an old spare bike in a locked garage
and both are low. You buy a heavy lock for the first and don't bother for the second. Nobody told
you to: you weighed likelihood and impact and chose.

The analogy stops at one point. A bike thief is one person nearby. An attacker on the Internet can
try thousands of organizations at once, so "nobody would bother with us" is rarely true.

Organizations weigh each risk, then pick one of four responses. The CSF names them for negative risks:

- **Mitigate:** add a control to lower the risk.
- **Transfer:** share the cost through insurance, or hand the work to a provider who carries it.
- **Avoid:** stop doing the risky thing altogether.
- **Accept:** decide to live with the risk, and write that decision down.

A table listing risks with their scores, owners and chosen responses is called a **risk register**.

```show
title: A small bookshop scores two risks
text: Step through how the owner of an online bookshop scores one risk, treats it, and accepts another. Each line is a way to reach a machine.
simplifies: Two risks scored with plain words instead of a scoring method, and only two of the four responses used. A real register has dozens of rows, and each score is argued over.
stage:
  nodes:
    guesser: {at: [40, 130], icon: "🕵", label: "password guesser"}
    srv1: {at: [260, 130], kind: server, label: "srv1 · shop orders"}
    owner: {at: [480, 130], kind: operator, label: "shop owner"}
    laptop: {at: [480, 300], icon: "💻", label: "spare laptop"}
  links:
    - guesser-srv1
    - srv1-owner
    - owner-laptop
tables:
  "risk register":
    columns: [risk, likelihood, impact, response]
    rows: []
simulate:
  - caption: srv1 holds the shop's orders and accepts Secure Shell (SSH) logins from the Internet. Automated tools try common passwords against servers like it all day.
    send: [{from: guesser, to: srv1, label: "admin / 123456", color: "#c92a2a"}]
    ports: {srv1:guesser: {text: "SSH open", tone: warn}}
  - caption: "The owner writes it in the risk register and scores it. Likely, because the guessing never stops; high impact, because srv1 holds every order. Likely and high puts it at the top of the list, with no response chosen yet."
    ports: {owner:srv1: {text: "likely · high", tone: bad}}
    tables: {"risk register": {set: [["password guessing on srv1", likely, high, "not chosen yet"]]}}
  - caption: "The response is to mitigate: add a control. srv1 now locks an account after a few wrong passwords, and staff sign in with a second factor as well."
    send: [{from: owner, to: srv1, label: "lockout + 2nd factor", color: "#2b8a3e"}]
    ports: {owner:srv1: {text: "control added", tone: ok}}
    tables: {"risk register": {set: [["password guessing on srv1", likely, high, mitigate]]}}
  - caption: "The guesser keeps trying, but the account locks after the limit. The register keeps the original score; what is left over after the control, the residual risk, is much lower."
    send: [{from: guesser, to: srv1, label: "another guess", color: "#c92a2a", drop: "account locked"}]
    ports: {srv1:guesser: {text: "lockout on", tone: ok}}
  - caption: "A second risk: the old spare laptop, which stays in the shop and holds nothing but a printer driver, could be stolen. That is unlikely and would cost little, so the owner accepts the risk and writes that decision down."
    ports: {owner:laptop: {text: "accepted", tone: muted}}
    tables: {"risk register": {set: [["spare laptop stolen", unlikely, low, accept]]}}
  - caption: "The result: a register with two scored risks and two different responses, one lowered with a control and one accepted on paper. Every framework in this module starts from a list like this."
```

Every framework in this module is, underneath, a long list of mitigations that other people found
worth doing for common risks. That's why it saves time: you don't have to discover them one breach
at a time. It's also why it never replaces your own judgment, because nobody else knows what your
srv1 holds.

```quiz
question: "A shop's back-office server holds only a copy of the public price list. Someone proposes the same strict controls as the payment server. What's the best reply?"
choices:
  - text: "Score its risk first: low impact may justify lighter controls, written down as a decision"
    correct: true
    why: "Controls follow risk. A low-impact asset can get lighter treatment if the owner records why, which is what accepting a risk means."
  - text: "Every server must always get every control, or the shop isn't secure"
    why: "Controls cost time and money; spending them evenly leaves less for the assets that matter most."
  - text: "No controls are needed at all, because nobody would attack it"
    why: "That's skipping the scoring. Attackers scan everything, and a weak server can be a step towards a valuable one."
```

## Where the rules come from

Some security rules you must follow, and some you choose. The difference is who can make you, and
what happens if you don't. There are three common sources.

A **law or regulation** is set by a government and enforced by a regulator or court. In the United
States, the **Federal Information Security Modernization Act of 2014 (FISMA)** requires federal
agencies to protect their information systems. Agencies must also meet the mandatory security
standards NIST writes for them.

In the European Union (EU), the **General Data Protection Regulation (GDPR)**, Article 32, covers
anyone processing personal data. It requires measures "to ensure a level of security appropriate to
the risk". Breaking that duty can bring a fine of up to 10 million euros or 2% of worldwide annual
turnover, whichever is higher (Article 83(4)).

A **contract** binds you because you signed it. The **Payment Card Industry Data Security Standard
(PCI DSS)**, now version 4.0.1, is written by the PCI Security Standards Council, an industry body,
not a government. The Council states that it does not enforce compliance. Instead, the card brands
enforce it through the bank that lets a shop take cards: if you accept cards, your contract requires
you to meet the standard.

A **voluntary framework** is guidance you adopt because it helps. The NIST Cybersecurity Framework
2.0 is the main example. It describes outcomes and "does not prescribe how outcomes should be
achieved". Voluntary can still become mandatory, though. The CSF notes it may be adopted voluntarily
"and through governmental policies and mandates", and a customer's contract can require it of you.

| Source | Example | Who sets it | What makes you follow it |
|---|---|---|---|
| Law | FISMA, for American federal agencies | Congress; NIST writes the standards | federal law and oversight |
| Law | GDPR, for personal data of people in the European Union | the European Union | regulators and fines |
| Contract | PCI DSS v4.0.1, for anyone who stores, processes or transmits card data | the PCI Security Standards Council | card brands and banks, by agreement |
| Framework | NIST CSF 2.0 | NIST | your own choice, or a customer's contract |

```show
title: Where one shop's security requirements come from
text: Step through the rules reaching a small European online shop that takes card payments, and an American federal agency for contrast. Each line joins a source of rules to an organization it reaches.
simplifies: One shop and one agency. The bank between the shop and the card brands, and the PCI Security Standards Council that writes PCI DSS, are folded into one node; real organizations answer to many more sources.
stage:
  nodes:
    brands: {at: [40, 150], icon: "💳", label: "card brands · bank"}
    shop: {at: [260, 150], kind: server, label: "online shop"}
    law: {at: [480, 30], icon: "⚖", label: "laws: GDPR · FISMA"}
    nist: {at: [480, 270], icon: "📘", label: "NIST publications"}
    agency: {at: [700, 150], icon: "🏛", label: "federal agency"}
  links:
    - brands-shop
    - shop-law
    - shop-nist
    - law-agency
    - nist-agency
tables:
  "obligations":
    columns: [source, who follows it, why they must]
    rows: []
simulate:
  - caption: "The shop keeps customers' names and addresses, which are personal data. The General Data Protection Regulation (GDPR), an EU law, applies whatever the shop thinks of it: Article 32 requires security appropriate to the risk."
    send: [{from: law, to: shop, label: "GDPR Art. 32", color: "#1c7ed6"}]
    tables: {"obligations": {set: [[GDPR, shop, "law: regulators and fines"]]}}
  - caption: "The shop takes card payments. Its agreement with the bank requires PCI DSS, which the card brands enforce through that bank, not a government."
    send: [{from: brands, to: shop, label: "PCI DSS by contract", color: "#e8590c"}]
    tables: {"obligations": {set: [[PCI DSS, shop, "contract with the bank"]]}}
  - caption: "The shop also adopts the NIST Cybersecurity Framework (CSF) to organize all of it. Nobody makes it do so; it's a common language for the work."
    send: [{from: nist, to: shop, label: "CSF · voluntary", color: "#2b8a3e"}]
    tables: {"obligations": {set: [[NIST CSF, shop, "none: its own choice"]]}}
  - caption: "For contrast, the federal agency. FISMA, an American federal law, requires it to protect its systems and to meet the mandatory security standards NIST writes for agencies."
    send:
      - {from: law, to: agency, label: "FISMA", color: "#1c7ed6"}
      - {from: nist, to: agency, label: "mandatory standards", color: "#c92a2a"}
    tables: {"obligations": {set: [[NIST standards, federal agency, "law: FISMA"]]}}
  - caption: "The result: the same publisher sits in two rows, guidance for the shop and an obligation for the agency. What decides whether you must follow a rule is who can make you, which is why compliance work starts with \"which rules apply to us, and why?\"."
    ports:
      shop:nist: {text: "chosen", tone: muted}
      agency:nist: {text: "required", tone: bad}
```

The same document can sit in different rows for different organizations. NIST's control catalog,
SP 800-53, is guidance for a shop and an obligation for a federal agency. That is why compliance
work starts with one question: "which rules apply to us, and why?". The CSF even has an outcome for
it: **GV.OC-03**, "Legal, regulatory, and contractual requirements regarding cybersecurity —
including privacy and civil liberties obligations — are understood and managed".

```quiz
question: "A small shop says: 'PCI DSS isn't a law, so we can ignore it.' What's wrong with that?"
choices:
  - text: "It binds the shop by contract: the agreement to accept cards requires it, and the card brands enforce it"
    correct: true
    why: "PCI DSS is an industry standard, not a law, but taking cards means agreeing to it, and the brands and banks enforce it."
  - text: "Nothing: only laws can require security measures"
    why: "Contracts require security measures all the time; PCI DSS is the best-known case."
  - text: "PCI DSS is in fact an American federal law"
    why: "It's written by the PCI Security Standards Council, an industry body, and applies worldwide to anyone handling card data."
```

## The NIST Cybersecurity Framework 2.0

### Why NIST wrote it

Picture the security lead at a power company, a water utility or a bank. Each already has standards,
checklists and advice from consultants, but no shared way to say what good security looks like.
When a regulator, a partner or their own board asks "how well protected are you?", every answer comes
in a different shape.

In February 2013 the United States government asked NIST to lead the building of a framework that
would reduce cyber risk to critical infrastructure (the systems a country can't run without).
Version 1.0 came out a year later; the Introduction tells how, and the card below steps through it.
**The decision: a voluntary framework of outcomes, built with the people who would use it, that
points to existing standards instead of replacing them.**

```show
title: From an executive order to CSF 1.0 in one year
text: Step through how NIST built the first Cybersecurity Framework, in public, between February 2013 and February 2014 (Executive Order 13636; NIST, History and Creation of the Framework).
simplifies: "Three parties stand for many: industry means every company, association and member of the public who answered. Only the main milestones are shown; there were further drafts and a request for comments."
stage:
  nodes:
    wh: {at: [40, 120], icon: "🏛", label: the President}
    nist: {at: [290, 120], icon: "🔬", label: NIST}
    ind: {at: [540, 120], kind: operator, label: industry and public}
  links:
    - wh-nist
    - nist-ind
tables:
  "the year, milestone by milestone":
    columns: [date, milestone]
    rows: []
simulate:
  - caption: "Executive Order 13636 says repeated intrusions into critical infrastructure show security must improve. It asks NIST to lead a framework built from voluntary standards and best practices, final within one year (EO 13636 §1, §7)."
    send:
      - {from: wh, to: nist, label: "EO 13636: build a framework"}
    ports: {nist:wh: {text: "due in 1 year", tone: warn}}
    tables: {"the year, milestone by milestone": {set: [["12 Feb 2013", "EO 13636 signed"]]}}
  - caption: "NIST starts by asking, not writing: a request for information goes out two weeks later (NIST, History and Creation of the Framework)."
    send:
      - {from: nist, to: ind, label: "request for information"}
    tables: {"the year, milestone by milestone": {set: [["26 Feb 2013", "request for information"]]}}
  - caption: "Over 270 responses come back before the comment period closes on 8 April 2013 (NIST, History and Creation of the Framework)."
    send:
      - {from: ind, to: nist, label: "over 270 responses"}
    ports: {ind:nist: {text: "270+ responses", tone: info}}
    tables: {"the year, milestone by milestone": {set: [["8 Apr 2013", "over 270 responses"]]}}
  - caption: "Five workshops follow, from an online session in April to Raleigh in November, with over 3,000 attendees; a preliminary version comes out on 1 July (NIST, History and Creation of the Framework)."
    send:
      - {from: nist, to: ind, label: "five workshops, drafts"}
      - {from: ind, to: nist, label: "comments, 3,000+ attendees", at: 0.8}
    ports: {ind:nist: {text: "3,000+ attend", tone: info}}
    tables: {"the year, milestone by milestone": {set: [["Apr-Nov 2013", "five workshops, 3,000+ attendees"], ["1 Jul 2013", "preliminary version"]]}}
  - caption: "Version 1.0 is released on 12 February 2014, one year after the order: a voluntary framework of outcomes, pointing to existing standards (NIST, History and Creation of the Framework)."
    send:
      - {from: nist, to: ind, label: "CSF Version 1.0, voluntary", color: "#2b8a3e"}
    ports: {nist:wh: {text: "on time: 1 year", tone: ok}}
    tables: {"the year, milestone by milestone": {set: [["12 Feb 2014", "CSF Version 1.0"]]}}
```

Version 2.0 keeps that shape: outcomes that say what good looks like, and references out to detailed
documents such as SP 800-53, as the rest of this section shows.

The CSF is a list of good security outcomes, organized so any team can find its place in it. Version
2.0 was published on 26 February 2024 as NIST Cybersecurity White Paper (CSWP) 29. It is written for
organizations of every size and sector, not only government.

Its **Core** is a three-level outline, like a book with parts, chapters and numbered items:

- Six **Functions** at the top, each named after a verb.
- 22 **Categories** inside those Functions.
- **Subcategories** inside each Category: specific outcomes with short codes such as **PR.AA-03**.

Read **PR.AA-03** from left to right: Function `PR` (Protect), Category `AA` (Identity Management,
Authentication, and Access Control), outcome 03. Gaps in the numbering are outcomes that moved when
version 1.1 became 2.0.

| Function | In one line (CSF 2.0) | One outcome from it |
|---|---|---|
| **Govern** (GV) | strategy, expectations and policy are set and monitored | GV.OC-03: legal, regulatory and contractual requirements are understood and managed |
| **Identify** (ID) | the current risks are understood | ID.AM-01: inventories of hardware are maintained |
| **Protect** (PR) | safeguards are used | PR.AA-03: users, services, and hardware are authenticated |
| **Detect** (DE) | possible attacks are found and analyzed | DE.CM-01: networks and network services are monitored to find potentially adverse events |
| **Respond** (RS) | action is taken on a detected incident | RS.MI-01: incidents are contained |
| **Recover** (RC) | affected assets and operations are restored | RC.RP-03: backups are checked for integrity before they're used to restore |

Version 2.0's new features, in NIST's words, "highlight the importance of governance and supply
chains". Govern sits at the center of the CSF's own picture, a wheel, because it shapes how the
other five are done. The CSF is explicit that the Functions aren't steps in order: Govern,
Identify, Protect and Detect go on all the time, and Respond and Recover stay ready.

```show
title: The six Functions, one bookshop
text: "Step through the CSF 2.0 Core from the top: the six Functions, then one outcome from each, with the bookshop's way of meeting it in the caption. Each outcome's function column points at its Function."
simplifies: "One Subcategory per Function out of the Core's 106, and each Function's description shortened to a few words. The order of the steps is only for reading: the CSF says the order of the Core implies no sequence, and the Functions run at the same time."
scene:
  type: table
  from: "NIST CSWP 29 (CSF 2.0), §2 Functions, Table 1 and Appendix A (Core)"
  refs: {"one outcome each": {function: "CSF 2.0 Functions"}}
tables:
  "CSF 2.0 Functions":
    columns: [Function, ID, "its outcome, in short"]
    rows:
      - [Govern, GV, "strategy, policy set, monitored"]
      - [Identify, ID, current risks understood]
      - [Protect, PR, safeguards used]
      - [Detect, DE, attacks found and analyzed]
      - [Respond, RS, action on a detected incident]
      - [Recover, RC, assets and operations restored]
  "one outcome each":
    columns: [Subcategory, says, function]
    rows: []
simulate:
  - caption: "The Core's top level: six Functions, each named after a verb, with 22 Categories under them. Govern informs how the other five are done, which is why the CSF's own picture puts it in the middle of a wheel."
    mark: {"CSF 2.0 Functions": {Govern: info}}
  - caption: "GV.OC-03: legal, regulatory and contractual requirements are understood and managed. The bookshop's owner lists the rules that apply, the GDPR and PCI DSS, and who looks after each."
    tables: {"one outcome each": {set: [[GV.OC-03, "legal, contract duties managed", Govern]]}}
  - caption: "ID.AM-01: inventories of hardware managed by the organization are maintained. The shop knows srv1, its laptops and the firewall exist, and who owns each."
    tables: {"one outcome each": {set: [[ID.AM-01, hardware inventories kept, Identify]]}}
  - caption: "PR.AA-03: users, services, and hardware are authenticated. Every login to srv1 is checked, with a lockout after repeated wrong passwords."
    tables: {"one outcome each": {set: [[PR.AA-03, "authenticated: users, svcs, hw", Protect]]}}
  - caption: "DE.CM-01: networks and network services are monitored to find potentially adverse events. The firewall's logs go to a collector, and an alert fires on traffic that should never happen."
    tables: {"one outcome each": {set: [[DE.CM-01, networks monitored, Detect]]}}
  - caption: "RS.MI-01: incidents are contained. A laptop caught calling an unknown server is taken off the network first, questions later."
    tables: {"one outcome each": {set: [[RS.MI-01, incidents contained, Respond]]}}
  - caption: "RC.RP-03: the integrity of backups is verified before using them for restoration. Before restoring srv1 from last night's backup, the shop checks it wasn't damaged or tampered with."
    tables: {"one outcome each": {set: [[RC.RP-03, backups checked before restore, Recover]]}}
  - caption: "Six outcomes, none ever finished, and each says what good looks like, not how to get there. PR.AA-03 doesn't say lock after three tries: the sections below follow it down to an exact setting on srv1."
    mark: {"one outcome each": {PR.AA-03: info}}
```

Notice what the outcomes don't say. PR.AA-03 doesn't say "lock after three tries" or "use a second
factor". Choosing *how* is left to you, and to the detailed documents the CSF links to.

NIST calls those links **Informative References**. You can browse them in the online **CSF 2.0
Reference Tool**, part of NIST's Cybersecurity and Privacy Reference Tool (CPRT). For PR.AA-03, the
references include SP 800-53 control AC-7, which the next sections follow.

```quiz
question: "Which CSF Function does 'the backup is checked before we restore from it' belong to?"
choices:
  - text: "Recover"
    correct: true
    why: "RC.RP-03 is the integrity of backups being verified before they're used for restoration, part of putting things back after an incident."
  - text: "Protect"
    why: "Protect does have an outcome for creating and testing backups (PR.DS-11), but checking one before a restore is part of recovery."
  - text: "Detect"
    why: "Detect is about finding attacks and anomalies, not restoring systems."
```

## Profiles and tiers: where you are and where you're going

The Core is the same for everyone. A **profile** is your copy of it, filled in. A **Current
Profile** says which outcomes you achieve today and how well. A **Target Profile** says which you
want, given your risks and requirements. The difference between the two is the **gap**, and the
plan to close it is the actual work.

Think of a renovation survey. The surveyor writes down the house as it is (current), you agree what
it should become (target), and the builder's schedule is the gap plan. The analogy holds well,
except that a house stays still while it waits, and threats don't.

```mermaid
flowchart TD
  S["1. Scope: which part of the organization?"] --> G["2. Gather: policies, risks, requirements"]
  G --> C["3. Create the Current and Target Profiles"]
  C --> A["4. Analyze the gaps, write an action plan"]
  A --> I["5. Implement, then update the profile"]
  I -. repeat .-> S
```

These five steps come from CSF 2.0, section 3.1. The action plan in step 4 can be a risk register or
a **Plan of Action and Milestones (POA&M)**, a list of open gaps with owners and due dates. A
**Community Profile** is a shared target published for one sector or threat type, so organizations
can start from it instead of a blank page.

| Outcome | Current | Target | Gap |
|---|---|---|---|
| ID.AM-01 hardware inventory | a spreadsheet, a year old | kept current, checked monthly | review routine |
| PR.AA-03 users authenticated | passwords only, no lockout | lockout and a second factor | configure srv1 |
| DE.CM-01 networks monitored | firewall logs stay on the firewall | central collector with alerts | build a collector |

**Tiers** measure something different: how mature your risk-management *process* is, not which
outcomes you meet. There are four tiers: **Partial** (Tier 1, ad hoc), **Risk Informed** (Tier 2),
**Repeatable** (Tier 3, formal policy) and **Adaptive** (Tier 4, improving continuously). Tiers are
not a score to maximize. The CSF suggests moving up only when your risks or mandates are higher, or
when the extra rigor pays for itself.

<details class="deeper"><summary>Going deeper: what each tier looks like</summary>

CSF 2.0 Appendix B gives a "notional illustration" of the tiers, for governance and for day-to-day
risk management. In short:

| Tier | Governance | Risk management |
|---|---|---|
| 1 Partial | strategy applied ad hoc; priorities not based on objectives or threats | risk handled case by case; little awareness of supplier risk |
| 2 Risk Informed | practices approved by management, but not organization-wide policy | awareness exists, but no organization-wide approach; assessments not repeated |
| 3 Repeatable | practices formally approved and expressed as policy | methods applied consistently and monitored |
| 4 Adaptive | executives weigh cyber risk like financial risk; budgets follow the risk picture | practices adapt from lessons learned; near real-time view of supplier risk |

A small shop at Tier 2 can be perfectly sensible. A bank with regulators asking hard questions will
usually aim higher.

</details>

```quiz
question: "An organization's Current Profile says its authentication outcome is met with passwords only; its Target Profile adds a second factor. What is the second factor?"
choices:
  - text: "Part of the gap between the two profiles, to go into the action plan"
    correct: true
    why: "The gap is what the target has and the current state lacks; closing it is the action plan's job."
  - text: "A change of tier from Partial to Adaptive"
    why: "Tiers describe how risk is managed overall, not whether one outcome is met."
  - text: "A new Subcategory the organization adds to the CSF Core"
    why: "The Core is the same for everyone; a profile only records how each outcome is met."
```

## From an outcome to evidence

An outcome is too vague to configure, so each layer below it gets more specific. There are four
links in the chain, and every requirement in this module follows it.

1. **The outcome** says what good looks like. CSF PR.AA-03: "Users, services, and hardware are
   authenticated".
2. **The control** says what to do, with blanks for your own values. SP 800-53 Revision 5 (release
   5.2.0, August 2025) is NIST's catalog of controls across 20 families. Control **AC-7,
   Unsuccessful Logon Attempts**, limits consecutive invalid logon attempts during a time period.
   When that limit is passed, the system must lock the account (for a set time or until an
   administrator releases it), delay the next prompt, or notify an administrator. The blanks you fill
   in are called **organization-defined parameters**.
3. **The setting** says what to configure on one product. The Defense Information Systems Agency
   (DISA) publishes Security Technical Implementation Guides (STIGs), the configuration standards
   for American Department of Defense systems. In the Red Hat Enterprise Linux (RHEL) 9 STIG, rule
   RHEL-09-411075 says the system "must automatically lock an account when three unsuccessful logon
   attempts occur". Its fix is one line in `/etc/security/faillock.conf`: `deny = 3`.
4. **The evidence** proves the setting is there and works. SP 800-53A names three ways an assessor
   collects it: **examine** (read the configuration and policy), **interview** (ask the
   administrators), and **test** (try wrong passwords and watch the account lock).

```show
title: AC-7 from outcome to evidence on srv1
text: "Step down the chain, from a CSF outcome to the records an assessor takes away. The top three layers are documents; the bottom two are a real run of the compliance-controls-failed-logins lab on srv1."
simplifies: "One outcome, one control and one rule; one outcome really maps to several controls. srv1 in the lab runs Debian, not RHEL: its pam_faillock has the same default, deny = 3, so the RHEL rule's number is what it enforces. Interviews are left out."
scene:
  type: tree
  layout: outline
  from: "CSWP 29, SP 800-53r5 AC-7, RHEL 9 STIG; compliance-controls-failed-logins Task 1 run"
  nodes:
    - {id: out, label: "outcome: PR.AA-03"}
    - {id: ctl, label: "control: AC-7", parent: out, hidden: true}
    - {id: rule, label: "rule: RHEL-09-411075", parent: ctl, hidden: true}
    - {id: set, label: "setting: deny = 3", parent: rule, hidden: true}
    - {id: test, label: "test: 5 wrong, 1 right", parent: set, hidden: true}
    - {id: recs, label: "faillock: 3 records", parent: set, hidden: true}
    - {id: log, label: "journal: account locked", parent: set, hidden: true}
simulate:
  - caption: "The outcome (CSF 2.0): PR.AA-03, users, services and hardware are authenticated. It says nothing about how, so the Reference Tool points to controls, among them AC-7."
    mark: {out: {text: "what good looks like", tone: info}}
  - caption: "The control (SP 800-53): AC-7, Unsuccessful Logon Attempts, limits consecutive bad logons in a time period and then locks the account, delays the next prompt or tells an administrator. The numbers are blanks for the organization to fill in."
    add: [ctl]
    mark: {ctl: {text: "what to do", tone: info}}
  - caption: "The rule (STIG): for a RHEL 9 server the blanks are filled. RHEL-09-411075 locks an account after three failures, with one line in /etc/security/faillock.conf."
    add: [rule]
    mark: {rule: {text: "lock at 3", tone: info}}
  - caption: "The setting on srv1: Task 1 of the failed-logins lab puts pam_faillock before and after pam_unix in common-auth. With no faillock.conf values yet, it uses the module's default, deny = 3."
    add: [set]
    mark: {set: {text: "pam_faillock default", tone: ok}}
  - caption: "The test: five wrong passwords from ws1, then the right one. bad-logins printed attempts 1 to 5 refused, then the right password refused too."
    add: [test]
    mark: {test: {text: "right one refused", tone: ok}}
  - caption: "The records: faillock --user tester lists three failures, at 03:15:04, 03:15:08 and 03:15:12 from 192.168.3.10. The third locked the account, so the fourth and fifth were never counted."
    add: [recs]
    mark: {recs: {text: "locked at the third", tone: ok}}
  - caption: "And the journal: pam_faillock logged that tester's account was temporarily locked. Setting, test and records together are the evidence an assessor reads against AC-7 to call it satisfied on srv1."
    add: [log]
    mark: {log: {text: "examine + test", tone: ok}, out: {text: "traced to proof", tone: ok}}
```

Each link answers a different question. The outcome answers *why*, the control *what*, the setting
*how on this product*, and the evidence *how do we know*. If you can't follow a setting up to a
control, nobody can tell you why it's there; if you can't follow a control down to evidence, nobody
can tell you it works.

<details class="deeper"><summary>Going deeper: how a STIG rule points back to its control</summary>

A STIG rule doesn't name the 800-53 control directly. It carries one or more Control Correlation
Identifiers (CCIs), each a single, testable statement drawn from a control. RHEL-09-411075 lists
CCI-000044, which corresponds to AC-7's first part, the limit of consecutive invalid logon attempts
in a time period. Tools that read STIG results use these identifiers to report findings by control.
The STIG reading covers rules, their parts and severities in full.

The STIG fixes the parameter at three. A different organization, under a different baseline, may
choose another limit and still meet AC-7, because AC-7 leaves the number to the organization. The
`compliance-controls-failed-logins` lab chooses its own values and records why.

</details>

```quiz
question: "An assessor asks why srv1 has a specific lockout value in its configuration file. Which answer shows the full compliance chain?"
choices:
  - text: "A product rule sets the value, to satisfy a security control, which supports a high-level framework outcome"
    correct: true
    why: "That traces the setting up through the product rule and the control to the outcome it serves (for example, RHEL-09-411075 → AC-7 → PR.AA-03), which is what a reviewer needs."
  - text: "It's the default on every Linux server"
    why: "A default is not a reason, and lockout limits are a choice the organization makes and records."
  - text: "The framework itself mandates that exact number"
    why: "High-level frameworks such as the CSF name outcomes only; exact numbers come from the organization's parameters or a product baseline."
```

## Who checks whom

A rule that nobody checks soon stops being followed. There are four common kinds of check, and what
mostly separates them is how independent the checker is from the people being checked.

- A **self-assessment** is done by the team that runs the system. It is cheap, frequent, and finds
  obvious gaps, though nobody marks their own homework strictly. Under PCI DSS, many smaller
  merchants report with a **Self-Assessment Questionnaire (SAQ)**. The card brands and the bank
  decide which form applies.
- An **internal audit** is done by the organization's own audit team. That team reports to
  management or the board rather than to the system's owners, so it is more independent, though
  still inside the company.
- A **third-party assessment** is done by an outside firm. Under PCI DSS that is a **Qualified
  Security Assessor (QSA)**, one of the "independent security organizations" qualified by the PCI
  Security Standards Council. The QSA writes a **Report on Compliance (ROC)**.
- An **authorization** is a decision, not a test. In American federal systems, an **authorizing
  official** (a senior official) reads the assessment results and formally accepts the remaining
  risk so the system may operate (SP 800-53 control CA-6; SP 800-37 Revision 2).

```show
title: Four checks on the same server
text: Step through three checks of srv1, from least to most independent, then the decision a federal system also needs. Each line joins a checker to what it looks at.
simplifies: One server and one control; real assessments cover hundreds of controls and many systems. The checks come from different regimes (the SAQ and QSA from PCI DSS, the authorizing official from American federal rules), and which ones apply depends on the rules the organization answers to.
stage:
  nodes:
    srv1: {at: [40, 150], kind: server, label: "srv1"}
    team: {at: [300, 30], kind: operator, label: "owner's own team"}
    audit: {at: [300, 150], kind: operator, label: "internal audit"}
    qsa: {at: [300, 270], kind: operator, label: "outside assessor"}
    ao: {at: [560, 270], kind: operator, label: "authorizing official"}
  links:
    - srv1-team
    - srv1-audit
    - srv1-qsa
    - qsa-ao
tables:
  "checks this year":
    columns: [check, done by, produces]
    rows: []
simulate:
  - caption: "A self-assessment: the team that runs srv1 checks it against the requirements. Cheap and frequent, and it finds obvious gaps, but nobody marks their own homework strictly. Under PCI DSS, many smaller merchants report this way on a Self-Assessment Questionnaire (SAQ)."
    send: [{from: team, to: srv1, label: "self-check", color: "#1c7ed6"}]
    tables: {"checks this year": {set: [[self-assessment, "owner's team", "checklist, or an SAQ"]]}}
  - caption: "An internal audit: the company's own audit team samples srv1's evidence. It reports to management or the board rather than to srv1's owners, so it is more independent, though still inside the company."
    send: [{from: audit, to: srv1, label: "show me AC-7", color: "#1c7ed6"}]
    tables: {"checks this year": {set: [[internal audit, "company audit team", "audit report"]]}}
  - caption: "A third-party assessment: an outside firm repeats the tests itself rather than trusting results the team prepared. Under PCI DSS that is a Qualified Security Assessor (QSA), who writes a Report on Compliance (ROC)."
    send: [{from: qsa, to: srv1, label: "retest lockout", color: "#e8590c"}]
    tables: {"checks this year": {set: [[third-party, "outside firm, e.g. a QSA", "Report on Compliance"]]}}
  - caption: "An authorization is a decision, not a test. For an American federal system, the authorizing official, a senior official, reads the assessment results and formally accepts the remaining risk so the system may operate. The risk is then theirs."
    send: [{from: qsa, to: ao, label: "results + open items", color: "#1c7ed6"}]
    ports: {ao:qsa: {text: "accepts risk", tone: ok}}
    tables: {"checks this year": {set: [[authorization, "authorizing official", "decision to operate"]]}}
  - caption: "The result: four checks, four products. The further a checker sits from the team that runs srv1, the less its result depends on the people being checked. On a federal system, the last one is not a check at all but the decision that srv1 may run."
```

Assessors write what they find as **findings**: the requirement, what they tested, what they saw,
and why it falls short. This module's last lab hands you findings written that way and asks you to
fix the system without switching the control off.

```quiz
question: "Why does an outside assessor repeat a lockout test rather than read the team's test results?"
choices:
  - text: "Independence: the assessor needs evidence they saw produced, not only what the checked team chose to hand over"
    correct: true
    why: "The value of a third party is that it doesn't rely on the people being checked; repeating the test is how it earns that."
  - text: "The team's results are always false"
    why: "They're usually honest; the point is that an independent check doesn't depend on that."
  - text: "Repeating tests is required by the NIST CSF"
    why: "The CSF names outcomes, not assessment methods; assessment methods come from documents such as SP 800-53A and each standard's own rules."
```

## What "compliant" means, and what it doesn't

**Compliant** means an assessor checked the system against a named set of requirements, at a
particular time, and found them met. That's useful, and it's narrower than it sounds. It's not the
same as **secure**, for three reasons.

First, it's a snapshot. A yearly vehicle safety inspection is a good comparison: the car passed on
the day, and the certificate says nothing about the brakes three months later. Where the analogy
fails is that brakes wear slowly, while one hasty change can undo a server control in seconds.

Second, the requirements cover only what they cover. A shop can meet every PCI DSS requirement for
its card systems and still lose its customer list from a server outside that scope. Third, a
requirement can be met on paper and not in practice: a policy that exists but nobody follows,
or a rule that's in the configuration but not loaded.

```show
title: Compliant on Monday, open on Wednesday
text: "Step through how a passed test and a secure server drift apart. Each column is a day, each row what someone would find on srv1 that day; the values are from real runs of the compliance-controls-failed-logins lab."
simplifies: "Days stand for steps. Monday is Task 1 of that lab (pam_faillock with its default deny = 3); Wednesday is a throwaway run with deny = 0. The fix column is Monday's setting again, not a new run. Real drift is usually many small changes, not one."
scene:
  type: lanes
  from: "compliance-controls-failed-logins, Task 1 (README) and a throwaway run with deny = 0"
  lanes: [{setting: "faillock.conf"}, {test: "the lockout test"}, {report: "the report says"}]
  slots: [{mon: Monday}, {tue: Tuesday}, {wed: Wednesday}, {fix: the fix}]
start:
  mark: {setting.mon: {text: "deny = 3 (default)", tone: ok}}
simulate:
  - caption: "Monday. The assessor sends five wrong passwords, then the right one: faillock keeps three records, the third locks tester, and the right password is refused too. The report says AC-7 is satisfied."
    pins: {now: mon}
    mark: {test.mon: {text: "locked at the 3rd", tone: ok}, report.mon: {text: satisfied, tone: ok}}
  - caption: "Tuesday. Users are getting locked out, and an administrator sets deny = 0 in faillock.conf to stop the calls. On pam_faillock, 0 switches the lockout off. The report still says satisfied."
    pins: {now: tue}
    mark: {setting.tue: {text: "deny = 0", tone: bad}, report.tue: {text: "still: satisfied", tone: warn}}
  - caption: "Wednesday. Eight wrong passwords in a row, all refused, and then the right one logs in: faillock --user tester lists no records at all. Guessing can go on without limit. Compliant on paper, open in practice."
    pins: {now: wed}
    mark: {test.wed: {text: "8 wrong, then logged in", tone: bad}, report.wed: {text: "still: satisfied", tone: warn}}
  - caption: "What catches it is monitoring that never stops: a scheduled configuration check, part of continuous monitoring (control CA-7), compares srv1 with its baseline and flags the changed file."
    pins: {now: fix}
    mark: {report.fix: {text: drift flagged, tone: warn}}
  - caption: "The fix keeps the control on. The administrator puts the lockout back, as on Monday, and solves the real problem, users forgetting passwords, with a reset process. The next check runs tomorrow, because the next change could too."
    mark: {setting.fix: {text: "deny = 3 again", tone: ok}, test.fix: {text: "as Monday", tone: ok}, report.fix: {text: satisfied again, tone: ok}}
```

None of this makes compliance pointless. It forces the basics to be written down, gives a shared
language with customers and regulators, and gets an outsider to look. Treat it as a floor, not a
ceiling, and the controls that matter most to your risks as the work you'd do anyway.

```quiz
question: "A shop passed its PCI DSS assessment in March. In June, card data leaks from it. Which statement is fair?"
choices:
  - text: "The March result shows the requirements were met when assessed; it can't show what changed afterwards"
    correct: true
    why: "An assessment is a point-in-time check against named requirements, which is why continuous monitoring exists."
  - text: "The assessor must have lied, because compliant systems can't be breached"
    why: "Compliance means requirements were met at the time checked; systems change, and no list covers every risk."
  - text: "The breach proves PCI DSS is useless"
    why: "Its requirements still close many common paths; a breach shows they were not met, not enough, or no longer in place."
```

## Two risks outside your own systems: suppliers and people

Most of this module is about settings and evidence on systems you run. Two risks sit outside them, and every framework has controls for both. The Center for Internet Security (CIS) Controls give them a control each.

**Suppliers.** Cloud services, managed IT providers, payroll companies and software vendors all hold your data or reach your network. A breach at one of them can be your breach. CIS Control 15, Service Provider Management, asks for:

- an inventory of service providers, and a policy for managing them;
- a classification of how much each one matters;
- security requirements in their contracts;
- an assessment of each, and ongoing monitoring;
- a secure end when the contract ends.

The inventory, the policy, the classification and the contract review are all revisited at least once a year, and providers are reassessed at least yearly or when a contract is new or renewed.

**People.** Many incidents start with a person: an approved login prompt that wasn't theirs, a file sent to the wrong address. CIS Control 14, Security Awareness and Skills Training, asks for a security awareness program, with training at hire and at least once a year. It covers recognizing social engineering, good authentication habits, handling data, reporting incidents and missing updates, and the dangers of insecure networks. Particular roles get training of their own.

Both produce evidence an auditor asks for, in the same way as the technical controls: a provider inventory with review dates, a contract clause, a training record.

```show
title: Suppliers and people, as an auditor sees them
text: Step through the two CIS Controls and the evidence each one leaves.
simplifies: "Four of the seven Control 15 safeguards and two of the nine Control 14 safeguards are shown."
scene:
  type: table
  from: "CIS Controls Assessment Specification, Controls 14 and 15 (cas.docs.cisecurity.org)"
tables:
  "control, safeguard, evidence":
    columns: [safeguard, asks for, evidence]
    rows: []
simulate:
  - caption: "15.1: an inventory of service providers, reviewed at least once a year."
    tables: {"control, safeguard, evidence": {set: [["15.1 provider inventory", "a list, reviewed yearly", "inventory + date"]]}}
  - caption: "15.3 and 15.4: classify each provider by how much it matters, and put security requirements in its contract."
    tables: {"control, safeguard, evidence": {set: [["15.3, 15.4 classify, contract", "requirements in contracts", "contract clause"]]}}
  - caption: "15.5: assess each provider, at least once a year or when a contract is new or renewed."
    tables: {"control, safeguard, evidence": {set: [["15.5 assess", "yearly reassessment", "assessment report"]]}}
  - caption: "14.1 and 14.2: an awareness program with training at hire and yearly, including how to recognize social engineering."
    tables: {"control, safeguard, evidence": {set: [["14.1, 14.2 awareness", "training at hire, yearly", "training records"]]}}
  - caption: "Each row is a control like any other: something written, something done, and a record that proves it."
```

## How this module fits together

The readings explain each kind of document once. The labs then take one control at a time down the
chain on real nodes: `srv1` (the server under assessment), `ws1` (a staff workstation), and `fw1`
(the boundary firewall).

```mermaid
flowchart TD
  P["this primer: risk, sources, CSF, the chain"] --> N["reading: SP 800-53 controls and the RMF"]
  N --> L["labs: three controls to settings and evidence"]
  N --> S["reading: STIGs, SCAP and CIS Benchmarks"]
  P --> C["reading: PCI DSS"] --> CS["lab: scope a cardholder data environment"]
  P --> D["reading: personal data and privacy law"] --> DD["lab: find and mask personal data"]
  L --> T["lab: audit findings"]
  CS --> T
  DD --> T
```

The 22-security labs already met CSF outcomes without naming them. The zone firewalls meet
**PR.IR-01**, "Networks and environments are protected from unauthorized logical access and usage".
The central log collector supports **PR.PS-04**, "Log records are generated and made available for
continuous monitoring", as well as DE.CM-01.

Here you will learn to describe that work in an assessor's terms and produce the evidence. After
this module, 36-cyber-hardening applies whole baselines with automated scans. Later modules take
risk, data protection, logging, identity, vulnerabilities and incident response one at a time.

## Summary

- Risk has two parts, likelihood and impact. An organization mitigates, transfers, avoids or accepts each risk, and an accepted risk is written down.
- Some rules bind you by law, some by contract and some only because you chose them. The same document can be an obligation for one organization and guidance for another.
- The CSF 2.0 has six Functions: Govern, Identify, Protect, Detect, Respond and Recover. They aren't steps in order, and their outcomes say what good looks like, not how to get there.
- A Current Profile says where you are and a Target Profile where you want to be; the gap between them is the work. Tiers describe how risk is managed, not which outcomes are met.
- Every requirement follows one chain: outcome (why), control (what), setting (how on this product) and evidence (how we know).
- A self-assessment, an internal audit and a third-party assessment differ mostly in how independent the checker is. An authorization is a decision to accept the remaining risk, not a test.
- Compliant isn't the same as secure. An assessment is a snapshot, covers only its own requirements, and can be met on paper but not in practice.
- Suppliers and people carry risk too, and their controls leave evidence like any other: an inventory, a contract clause, a training record.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Risk | How worried to be about something that might happen: its likelihood and its impact | Risk: the reason for all of it |
| Risk register | A table of risks with their scores, owners and chosen responses | Risk: the reason for all of it |
| Voluntary framework | Guidance adopted because it helps, unlike a law or a contract | Where the rules come from |
| Function | One of the six top-level groups of outcomes in the CSF | The NIST Cybersecurity Framework 2.0 |
| Profile | An organization's own copy of the CSF Core, filled in for today (current) or for the goal (target) | Profiles and tiers: where you are and where you're going |
| Tier | How mature the risk-management process is, from Partial to Adaptive | Profiles and tiers: where you are and where you're going |
| Control | What to do to reach an outcome, with blanks for the organization's own values | From an outcome to evidence |
| Organization-defined parameter | A blank in a control that the organization fills in | From an outcome to evidence |
| Evidence | Proof that a setting is there and works, collected by examining, interviewing and testing | From an outcome to evidence |
| Finding | An assessor's record of a requirement, what was tested, what was seen and why it falls short | Who checks whom |
| Authorization | A senior official's decision to accept the remaining risk so a system may operate | Who checks whom |
| Compliant | Checked against a named set of requirements, at a particular time, and found to meet them | What "compliant" means, and what it doesn't |

## Check your understanding

1. A hospital's laptops hold patient records, and theft from cars is common. Using likelihood and
   impact, how would you score that risk, and which of the four responses fits?

   <details class="deeper"><summary>Answer</summary>

   Likely (laptops are often stolen from cars) and high impact (patient records are sensitive
   personal data), so a high risk. Mitigate it: encrypt the disks so a stolen laptop exposes
   nothing. Transferring it with insurance alone would pay for the loss but not protect the
   patients.

   </details>

2. Your company sells software to a federal agency, and the contract says you must follow NIST SP
   800-171. Is that a law, a contract or a voluntary framework for you?

   <details class="deeper"><summary>Answer</summary>

   A contract. The document is NIST guidance, but your obligation comes from the agreement you
   signed, just as PCI DSS binds a shop through its card agreement.

   </details>

3. A team says: "We finished Protect last quarter, so now we move on to Detect." The CSF says its
   Functions aren't steps in order. What is wrong with the team's plan, and which Function shapes how
   all the others are done?

   <details class="deeper"><summary>Answer</summary>

   Protect is never finished: Govern, Identify, Protect and Detect go on all the time, and Respond and
   Recover stay ready. Govern sits at the center, because it sets the strategy, roles, policy and the
   legal and contractual context that shape how the other five are done.

   </details>

4. Name the four links in the compliance chain from a high-level goal down to proof on a server,
   and the question each link answers.

   <details class="deeper"><summary>Answer</summary>

   **Outcome** (why: what good looks like, such as authenticating users), **control** (what: the
   safeguard to put in place, with blanks for your values), **setting** (how on this product: the
   exact file and value on a server), and **evidence** (how we know: configuration files,
   interviews and test results that prove it works).

   </details>

5. A report says srv1 was compliant on 1 March. What two questions should you ask before you trust
   it today?

   <details class="deeper"><summary>Answer</summary>

   Compliant with *what* (which requirements, and was srv1 in scope)? And what has changed since 1
   March, and is anything watching for that change (continuous monitoring)?

   </details>

## Where you'll see this

- `compliance-reading-nist-controls`: SP 800-53's families and a control's parts, baselines, and
  the Risk Management Framework, with AC-7 assessed end to end.
- `compliance-controls-failed-logins`, `compliance-controls-audit-events` and
  `compliance-controls-boundary`: AC-7, AU-2 and SC-7 taken from the control to a setting and the
  evidence file on `srv1` and `fw1`.
- `compliance-reading-stigs`: STIG rules, their parts and severities, and CIS Benchmarks.
- `compliance-reading-pci` and `compliance-pci-scoping`: PCI DSS, scope and segmentation.
- `compliance-reading-pii` and `compliance-pii-discovery`: personal data, the GDPR and finding it.
- `compliance-troubleshooting`: audit findings to fix without switching the control off.
- `baseline-primer` (36-cyber-hardening): whole baselines applied and rescanned.

## Reference

- [Executive Order 13636, Improving Critical Infrastructure Cybersecurity, Federal Register Vol. 78, No. 33 (19 February 2013)](https://www.govinfo.gov/content/pkg/FR-2013-02-19/html/2013-03915.htm): signed 12 February 2013; §1 repeated intrusions into critical infrastructure; §7 NIST to lead a framework using voluntary consensus standards and industry best practices, open public review, final version within one year; §8 voluntary program (Introduction; why NIST wrote it)
- [NIST, History and Creation of the Framework](https://nist.gov/cyberframework/online-learning/history-and-creation-framework): request for information of 26 February 2013 and its over 270 responses (closing 8 April 2013); the five workshops (April to November 2013) and over 3,000 attendees; preliminary version 1 July 2013; Version 1.0 on 12 February 2014 (Introduction; why NIST wrote it)
- [NIST, Framework for Improving Critical Infrastructure Cybersecurity (publication page)](https://www.nist.gov/publications/framework-improving-critical-infrastructure-cybersecurity): EO 13636 directed NIST to work with stakeholders on a voluntary framework based on existing standards, guidelines and practices (Introduction; why NIST wrote it)
- [CIS Controls Assessment Specification, Control 14](https://cas.docs.cisecurity.org/en/latest/source/Controls14/) and [Control 15](https://cas.docs.cisecurity.org/en/latest/source/Controls15/): Safeguards 14.1–14.9 (awareness training at hire and annually) and 15.1–15.7 (service providers, annual reviews and reassessment) (suppliers and people)
- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0, 26 February 2024](https://doi.org/10.6028/NIST.CSWP.29): abstract ("does not prescribe how outcomes should be achieved"); §1 (Core, Profiles, Tiers; adopted voluntarily and through mandates); §2 and Table 1 (six Functions, 22 Categories and identifiers; Functions are concurrent; Govern at the center); Preface (new features on governance and supply chains); §3.1 (Current, Target and Community Profiles; the five profile steps, POA&M); §3.2 and Appendix B (the four Tiers); §4 (Informative References, with SP 800-53 as the example); §5 (mitigate, transfer, avoid, accept); Appendix A (106 Subcategories counted; text of GV.OC-03, ID.AM-01, PR.AA-03, PR.DS-11, PR.IR-01, PR.PS-04, DE.CM-01, RS.MI-01, RC.RP-03)
- [NIST CSRC: CSWP 29 publication page](https://csrc.nist.gov/pubs/cswp/29/the-nist-cybersecurity-framework-csf-20/final): no newer version as of December 2026; links to the CSF 2.0 Reference Tool and the CSF 2.0 dataset in CPRT
- [NIST CSF 2.0 Reference Tool, export of the Core with Informative References](https://csrc.nist.gov/Projects/Cybersecurity-Framework/Filters#/csf/filters): PR.AA-03's references include SP 800-53 Rev. 5.2.0 AC-07
- [NIST Cybersecurity and Privacy Reference Tool (CPRT)](https://csrc.nist.gov/projects/cprt): what CPRT is
- [NIST SP 800-30 Rev. 1, Guide for Conducting Risk Assessments, via the CSRC glossary entry "risk"](https://csrc.nist.gov/glossary/term/risk): the definition of risk quoted
- [NIST SP 800-53 Rev. 5, Release 5.2.0 (27 August 2025)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): current release; and [the OSCAL catalog, version 5.2.0](https://github.com/usnistgov/oscal-content/tree/main/nist.gov/SP800-53/rev5): 20 families; text of AC-7 (statement, parameters), CA-2, CA-6 (authorizing official authorizes the system to operate) and CA-7 (continuous monitoring); AC-7's examine, interview and test objects
- [NIST SP 800-53A Rev. 5 (January 2022; Release 5.2.0, August 2025)](https://csrc.nist.gov/pubs/sp/800/53/a/r5/final): the assessment procedures and their examine, interview and test methods
- [NIST SP 800-37 Rev. 2, via the CSRC glossary entry "authorizing official"](https://csrc.nist.gov/glossary/term/authorizing_official): the authorizing official as the senior official who accepts the risk of operating a system
- [NIST: FISMA background](https://csrc.nist.gov/projects/risk-management/fisma-background): FISMA 2014 (Public Law 113-283) amends FISMA 2002; agencies comply with NIST's mandatory standards
- [Regulation (EU) 2016/679 (GDPR), EUR-Lex](https://eur-lex.europa.eu/eli/reg/2016/679/oj/eng): Article 32(1) ("a level of security appropriate to the risk"); Article 83(4) (up to 10 000 000 EUR or 2% of worldwide annual turnover, whichever is higher)
- [PCI SSC blog: Just published, PCI DSS v4.0.1](https://blog.pcisecuritystandards.org/just-published-pci-dss-v4-0-1): v4.0.1, a limited revision of v4.0 (June 2024), the current version in the [PCI SSC document library](https://www.pcisecuritystandards.org/document_library/)
- [PCI SSC FAQ: involvement of the PCI SSC in compliance validation](https://www.pcisecuritystandards.org/faq/articles/Frequently_Asked_Question/what-is-the-involvement-of-the-pci-ssc-on-the-compliance-validation-processes-for-pci-dss-assessments-and-scan-reports): the Council does not enforce compliance; payment brands and acquirers decide validation (SAQ or ROC)
- [PCI SSC: Qualified Security Assessors](https://www.pcisecuritystandards.org/assessors_and_solutions/qualified_security_assessors/): QSAs are independent security organizations qualified by the Council
- [RHEL 9 STIG, rule RHEL-09-411075 (V-258054), Version 2 Release 10, as mirrored by stigaview](https://stigaview.com/products/rhel9/v2r10/RHEL-09-411075): rule title, medium severity, CCI-000044 and CCI-002238, check and fix text (`deny = 3` in `/etc/security/faillock.conf`); version list and dates on [the RHEL 9 index](https://stigaview.com/products/rhel9/); originally published by DISA as the RHEL 9 STIG
- [faillock.conf(5) manual page](https://man7.org/linux/man-pages/man5/faillock.conf.5.html): `deny` defaults to 3, and 0 turns the lockout off (the drift card)
- [NIST National Checklist Program repository](https://ncp.nist.gov/repository): lists DISA STIGs among the published security configuration checklists
- [stigviewer.com: CCIs mapped to SP 800-53 AC-7](https://stigviewer.com/controls/800-53/AC-7): CCI-000044 corresponds to AC-7 a (fold)
