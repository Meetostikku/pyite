# Personal data: PII, privacy law and breaches

## Introduction

**What it is, and the problem it solves.** A firewall protects a network. Privacy law protects people, and it reaches into every system that
holds something about them: the personnel database, a shop's order history, a web server's log, the
backup nobody remembers taking. Before you can protect that data you have to recognize it, and that is
harder than it sounds, because data that looks harmless on its own often isn't.

This lesson walks through personal data in four steps. First, how the United States National
Institute of Standards and Technology (NIST) defines personally identifiable information (PII) and
rates the harm of losing it. Next, how to hold less of it and protect what stays. Then, the two
families of privacy law most teams meet: the European Union's (EU) General Data Protection
Regulation (GDPR), and the United States' patchwork of sector laws, state privacy laws and state
breach notification laws.

Finally, it traces a breach from the first alert to the last notice letter. None of this is legal
advice: real decisions about which law applies are made with a lawyer and a privacy officer, as NIST
itself says.

**Where it came from.** Two dates anchor the laws in this lesson. The first American breach
notification law, California's, came into force on 1 July 2003, and the GDPR has applied since 25 May
2018. "Breach notification laws in every state" tells the story of California's law in a fold, and
"The GDPR: personal data, controllers and processors" starts from the regulation's text.

**Where this lesson fits.** `compliance-primer` opened this module with risk and with the difference
between a law, a contract and a voluntary framework. `compliance-reading-pci` covered one kind of
personal data, card numbers, under a contract. This lesson covers all personal data under the law.
`compliance-pii-discovery` then finds and masks it on a real server.

## Before you start

- This module's primer: risk as likelihood and impact, and the difference between a law and a
  contract.
- `compliance-reading-nist-controls`: the SP 800-53 families, the low, moderate and high impact
  levels, and the privacy baseline. The sections that use them recall what they need.

## What counts as PII

**The plain idea.** PII is information that can tell you *who* a record is about, or that is tied to
someone whose identity is known. A name obviously is. So is a passport number. A list of credit scores
with nothing else is not, because no score points to a person.

NIST Special Publication (SP) 800-122, *Guide to Protecting the Confidentiality of Personally
Identifiable Information* (April 2010, still the current version), uses a definition taken from a
2008 Government Accountability Office report:

> PII is "any information about an individual maintained by an agency, including (1) any information
> that can be used to distinguish or trace an individual's identity, such as name, social security
> number, date and place of birth, mother's maiden name, or biometric records; and (2) any other
> information that is linked or linkable to an individual, such as medical, educational, financial,
> and employment information." (SP 800-122 §2.1)

Two verbs carry the first half. To **distinguish** someone is to identify them: a name, a Social
Security number (SSN), a fingerprint. To **trace** someone is to work out something about what they
did: an audit log of user actions traces people even if you never read a name in it. The second half
is about everything else that hangs off an identity: a diagnosis, a salary, a grade.

```mermaid
flowchart TD
  F["a field or a dataset"] --> D{"Can it distinguish<br/>or trace a person?"}
  D -->|yes| P[PII]
  D -->|no| L{"Is it linked or linkable<br/>to someone identifiable?"}
  L -->|yes| P
  L -->|no| N["not PII, but still<br/>check how sensitive it is"]
```

SP 800-122 §2.2 lists examples. Read them as questions: "could this field, alone or with the others
I hold, point to a person?"

| Kind | Examples from SP 800-122 §2.2 |
|---|---|
| Name | full name, maiden name, mother's maiden name, alias |
| Personal identification number | SSN, passport, driver's license, taxpayer identification, patient identification, financial account or credit card number |
| Address | street address, email address |
| Asset information | an Internet Protocol (IP) address or other persistent identifier that consistently links to a person or a small group |
| Telephone numbers | mobile, business, personal |
| Personal characteristics | photographs (especially of the face), x-rays, fingerprints, retina scans, voice signatures |
| Personally owned property | vehicle registration or title number |
| Linked or linkable to one of the above | date and place of birth, race, religion, weight, activities, location, employment, medical, education and financial information |

One footnote matters in practice: partial identifiers, such as the first or last few digits of an SSN,
"are also often considered PII", because they are still nearly unique. Masking a number reduces the
risk; it doesn't always take the field out of scope.

```quiz
question: "A spreadsheet holds only employee numbers and the dates each employee badged into the server room. Is it PII under SP 800-122?"
choices:
  - text: "Yes: it can trace what identifiable people did, and the employee number links to the personnel system"
    correct: true
    why: "Tracing an individual's activities is part of the definition, and an employee number is linked to a name in another system."
  - text: "No: there are no names in it"
    why: "PII is not only names. Information that traces activity, or links to an identity held elsewhere, counts too."
  - text: "Only if it also holds an SSN"
    why: "An SSN raises the sensitivity, but any identifier that distinguishes or traces a person already makes the data PII."
```

## Linked and linkable: how a record becomes a person

**The plain idea.** Data that names no one can still identify someone once it meets other data. A
table of birth dates and postal codes looks anonymous. Join it to a list that *does* have names and the
same two columns, and many rows have exactly one match.

SP 800-122 §2.1 draws the line by where that other data is:

- **Linked** information is already logically associated with other information about the person. If
  the second source sits on the same or a closely related system without controls keeping them
  apart, the data counts as linked.
- **Linkable** information *could* be associated. The second source is further away (another system
  in the organization, public records, or anything a search engine finds), yet still obtainable.

The guide's own example is an intranet web log holding only IP addresses, pages and times (§3.3.2).
On its own it names nobody. Because a closely related system logs which user signed in from which IP
address and administrators can read both, the web log holds linked PII.

How few fields does it take? Latanya Sweeney studied 1990 United States census data. She found that 87% of the population — 216 million
of 248 million people — likely had a unique combination of five-digit Zone Improvement Plan (ZIP)
code, gender and date of birth. Even city, gender and date of birth was likely unique for about
half (Carnegie Mellon University, Data Privacy Working Paper 3, 2000).

A name alone is often shared by many people. By contrast, "date of birth plus ZIP code plus
gender" acts almost like a fingerprint, and it is exactly what many "de-identified" datasets keep.

She also showed it on real data. In Massachusetts, the Group Insurance Commission, which buys
health insurance for state employees, held visit records for about 135,000 employees and their
families. Believing the records anonymous, with names removed, it gave a copy to researchers and
sold one to industry.

For twenty dollars Sweeney bought the voter list for Cambridge, Massachusetts,
which held each voter's name, address, ZIP code, birth date and gender. William Weld, then the
state's governor, lived in Cambridge and his records were in the commission's data. Six voters shared his
birth date, three of them were men, and only he lived in his ZIP code.

Removing names had not made the data anonymous. **Sweeney's answer, in her 2002 *k-anonymity*
paper, was a test a release must pass: each person's record must look the same, on the fields
someone could link, as at least k−1 others in the release.** Her work enforced it by
generalizing values and suppressing some, which is what the de-identification steps later in this
lesson do with age bands and shortened ZIP codes.

```show
title: Re-identifying an "anonymous" health record in Massachusetts
text: Step through how Sweeney joined a released insurance dataset to a twenty-dollar voter list on three columns (Sweeney, k-anonymity, 2002, Example 1).
simplifies: "Two datasets and one person; the commission's data held nearly a hundred fields per visit, and no medical details are shown here. The table counts only what Sweeney reports from the voter list."
stage:
  nodes:
    gic: {at: [40, 40], icon: "🏥", label: insurance commission}
    release: {at: [280, 40], icon: "📄", label: "release, no names"}
    others: {at: [520, 40], icon: "🎓", label: "researchers, industry"}
    sweeney: {at: [280, 260], icon: "🔍", label: Sweeney}
    voters: {at: [40, 260], icon: "📋", label: Cambridge voter list}
  links:
    - gic-release
    - release-others
    - release-sweeney
    - voters-sweeney
tables:
  "insurance release (no names)":
    columns: [held, value]
    rows:
      - [people covered, "about 135,000"]
      - [kept per visit, "ZIP, birth, gender, diagnosis…"]
      - [given to, "researchers; sold to industry"]
  "Cambridge voter list ($20)":
    columns: [voters who match, count]
    rows: []
simulate:
  - caption: "The commission removes names and releases its state employees' health records, believing them anonymous. On its own, the release names nobody (Sweeney 2002, Example 1)."
    send:
      - {from: gic, to: release, label: names removed}
      - {from: release, to: others, label: "copies given, sold", at: 0.8}
    ports: {release:gic: {text: no names, tone: warn}}
  - caption: "The Cambridge voter list costs twenty dollars and holds name, address, ZIP code, birth date and gender: the same three columns the release kept. That makes the release linkable (Sweeney 2002, Example 1)."
    send:
      - {from: voters, to: sweeney, label: "$20: name, ZIP, birth, gender"}
      - {from: release, to: sweeney, label: "ZIP, birth, gender", at: 0.8}
    ports: {release:gic: {text: linkable, tone: bad}, sweeney:release: {text: 3 shared columns, tone: bad}}
  - caption: "Filter the voter list by the governor's birth date: six voters (Sweeney 2002, Example 1)."
    ports: {sweeney:voters: {text: 6 voters, tone: warn}}
    tables: {"Cambridge voter list ($20)": {set: [[same birth date, "6"]]}}
  - caption: "Of those six, three are men (Sweeney 2002, Example 1)."
    ports: {sweeney:voters: {text: 3 voters, tone: warn}}
    tables: {"Cambridge voter list ($20)": {set: [[and male, "3"]]}}
  - caption: "Of those three, only one lives in his five-digit ZIP code. Joined on three columns, the 'anonymous' record has a name (Sweeney 2002, Example 1)."
    ports: {sweeney:voters: {text: 1 voter, tone: bad}}
    tables: {"Cambridge voter list ($20)": {set: [[and in his ZIP code, "1"]]}}
  - caption: "Neither dataset was secret, and neither named a diagnosis alone. Data that can be joined like this is linkable PII, which is why the next sections rate it and reduce it."
    ports: {release:others: {text: linkable PII, tone: bad}}
```

```quiz
question: "Your team stores a web log of IP addresses on one server and the Virtual Private Network (VPN) sign-in log, mapping users to IP addresses, on another server that the same administrators read. Which is it?"
choices:
  - text: "Linked PII: the identifying source is on a closely related system with no effective separation"
    correct: true
    why: "SP 800-122 calls this linked. If the second log were in an unrelated system or only in public records, it would be linkable."
  - text: "Not PII, because neither log holds names"
    why: "The sign-in log ties each IP address to a user account, which is an identity; together they trace people."
  - text: "Linkable, because the data is on two different servers"
    why: "Two servers are not enough separation: the same people can read both, so the guide treats the data as linked."
```

## How much harm would a leak do: confidentiality impact levels

**The plain idea.** Not every piece of PII needs the same armor. A list of newsletter subscribers
and a list of undercover police officers can have exactly the same columns, but a leak of the second
can get someone killed. SP 800-122 §3 gives a way to rate this, so protection matches the harm.

The **PII confidentiality impact level** is low, moderate or high, reusing the impact words from
NIST's security categorization (see `compliance-reading-nist-controls`). The guide gives plain
examples of harm to individuals at each level (§3.1):

| Level | Harm to the person, in SP 800-122's examples |
|---|---|
| Low | nothing worse than inconvenience, "such as changing a telephone number" |
| Moderate | financial loss from identity theft or denied benefits, public humiliation, discrimination, potential blackmail |
| High | serious physical, social or financial harm: potential loss of life, loss of livelihood, or wrongful detention |

The organization can be harmed too: administrative burden, financial loss, lost reputation and
public trust, and legal liability.

To pick a level, SP 800-122 §3.2 asks you to weigh six factors **together**, since one factor
pointing high can override others pointing low:

| Factor | Question it asks | Example |
|---|---|---|
| Identifiability | How easily does it identify specific people? | names, fingerprints and SSNs identify directly; ZIP code and date of birth indirectly; area code and gender usually not at all |
| Quantity of PII | How many people are in it? | a breach of 25 records and one of 25 million differ; a small dataset must not be rated lower just for being small |
| Data field sensitivity | How sensitive is each field, and each combination? | an SSN, medical history or account number weighs more than a phone number; name plus card number more than either alone |
| Context of use | Why was it collected, and would revealing even that harm someone? | the same name, address and phone number list is low for a newsletter, moderate for retirement claimants, high for undercover officers |
| Obligation to protect | Does a law, regulation or contract require protection? | the Health Insurance Portability and Accountability Act of 1996 (HIPAA) for health data; organizational policy |
| Access to and location | How many people and systems reach it, and does it leave the building? | data on field workers' laptops or in offsite backups is more likely to be lost or stolen |

```show
title: Rating a whistleblowing database
text: Step through SP 800-122's own example 3 (§3.3.3), one factor at a time, and watch the rating form.
simplifies: The guide weighs the factors together; here they are added one per step to make the reasoning visible, and the sixth factor, obligation to protect, is left out.
stage:
  nodes:
    form: {at: [60, 150], icon: "📝", label: "web report form"}
    db: {at: [320, 150], kind: server, label: "reports database"}
    team: {at: [580, 150], icon: "🕵", label: "investigators"}
  links:
    - form-db
    - db-team
tables:
  "PII impact factors":
    columns: [factor, finding]
    rows: []
simulate:
  - caption: Staff report fraud, waste and abuse through a form. It doesn't ask for personal details, but about 50 of nearly 1,000 reports volunteer a name, address, email or phone number in the free text.
    send: [{from: form, to: db, label: "report + free text", color: "#1c7ed6"}]
    tables: {"PII impact factors": {set: [[identifiability, "some reports name people"], [quantity, "about 50 records with PII"]]}}
  - caption: The free text holds names and contact details. On their own those fields are ordinary; what they sit next to is not.
    tables: {"PII impact factors": {set: [[field sensitivity, "contact details in narrative"]]}}
  - caption: Context decides it. Exposing who reported whom could bring retribution, blackmail, loss of a job or physical harm, to reporters and to the accused.
    tables: {"PII impact factors": {set: [[context of use, "retribution, physical harm"]]}}
  - caption: Only a few investigators read it, from internal systems. That keeps access narrow, but it can't outweigh the context.
    send: [{from: db, to: team, label: "few readers, internal", color: "#2b8a3e"}]
    tables: {"PII impact factors": {set: [[access and location, "few people, internal only"]]}}
  - caption: "Weighed together, the rating is high. A few dozen records and narrow access would point low, but context outweighs them: a leak could cost someone their job or their safety. High-impact PII gets the strongest safeguards, which the next section lists."
    ports: {db:team: {text: "impact: high", tone: bad}}
```

```quiz
question: "Two systems hold the same three fields: name, home address, phone number. One is a charity's newsletter list, the other lists people in a witness protection scheme. What does SP 800-122 say about their impact levels?"
choices:
  - text: "They can differ, because context of use is a factor: likely low for the newsletter, high for the witness list"
    correct: true
    why: "SP 800-122 §3.2.4 uses this exact pattern: identical fields, different purposes, different harm and so different levels."
  - text: "They must be the same, because the impact level follows the data fields"
    why: "Fields are only one of six factors. The guide says the factors are weighed together, and context can override the others."
  - text: "Both are low, because none of the fields is an SSN"
    why: "A missing SSN doesn't make data low. Revealing who is in a witness scheme could cost a life, which is the definition of high."
```

## Holding less, and hiding the rest

**The plain idea.** The PII you never collected can't leak. What you must keep, you can often keep in
a form that identifies nobody, show only in part, and let only the right people see. SP 800-122 §4 sorts
its safeguards into operational ones (policy, training), privacy-specific ones and security controls.

**Minimize collection and retention** (§4.2.1). Collect only what the purpose needs (the "minimum
necessary" principle) and review holdings regularly. PII that is no longer relevant and necessary is
destroyed properly, which includes sanitizing retired disks. Example: a shop that asks for date of
birth "for marketing" holds a field that makes every customer record far more identifiable, for little
benefit.

**De-identify** (§4.2.3). De-identified records have had enough PII removed or obscured ("masked or
obfuscated") that what remains doesn't identify anyone, with no reasonable basis to think it could.
The guide allows a re-identification code or pseudonym, kept separately and known only to authorized
people. Its example: test results for research, with patient numbers replaced by random values and the
cross-reference table on a separate system.

**Anonymize** (§4.2.4). Anonymized data is de-identified data for which "a code or other association
for re-identification no longer exists". Techniques include generalizing (an age band instead of a
birth date), suppressing records or fields, adding noise, swapping fields between records, and
replacing values with an average. The guide warns that full anonymity is hard as public data and
computing power grow.

**Pseudonymize, in the GDPR's sense.** Under GDPR Article 4(5), pseudonymization processes data so
it "can no longer be attributed to a specific data subject without the use of additional
information". That extra information is kept separately and protected, matching SP 800-122's
de-identification with a key. The catch is Recital 26: pseudonymized data that can be re-attributed
with that extra information is *still personal data*. Only truly anonymous data falls outside the
regulation.

**Mask and truncate.** Masking hides part of a value when shown, such as a receipt displaying
`************1111`. Truncation keeps only part of a value in storage, permanently. Card data has its
own rules under the Payment Card Industry Data Security Standard (PCI DSS) v4.0.1. Requirement
3.4.1 allows at most the issuer prefix and last four digits on display for people without a business
need. Requirement 3.5.1 lists truncation among the ways to make a stored card number unreadable (see
`compliance-reading-pci`).

**Control access and train people** (§4.3, §4.1.2). The guide maps PII onto SP 800-53 controls:

- **Access Enforcement (AC-3):** reach PII through an application showing only the fields a role
  needs, rather than the raw database.
- **Separation of Duties (AC-5):** keep people who use de-identified data out of the role that can
  re-identify it.
- **Least Privilege (AC-6):** give each user only the rights their task needs.

Everyone with access to PII is also trained on what PII is, the rules, retention, disposal, and how
to recognize and report an incident.

```show
title: One personnel record, made safer step by step
text: Step through the safeguards applied to a record before it goes to an analytics team.
simplifies: One record and three steps; real pipelines do this in bulk and test the result for re-identification risk. All values are fake.
stage:
  nodes:
    hrdb: {at: [60, 150], kind: server, label: "personnel system"}
    keys: {at: [320, 30], icon: "🔑", label: "key table (separate)"}
    pipe: {at: [320, 150], icon: "⚙", label: "export job"}
    team: {at: [600, 150], icon: "📊", label: "analytics team"}
  links:
    - hrdb-pipe
    - pipe-keys
    - pipe-team
tables:
  "exported record":
    columns: [field, value]
    rows:
      - [name, Dana Example]
      - [SSN, 900-12-3456]
      - [born, "1961-07-31"]
      - [ZIP code, "02139"]
      - [salary, "54,000"]
simulate:
  - caption: Minimize. The analysts study pay by age band and region, so the export drops the name and SSN, which the purpose doesn't need.
    send: [{from: hrdb, to: pipe, label: "full record", color: "#1c7ed6"}]
    tables: {"exported record": {del: [name, SSN]}}
  - caption: "Generalize. A full birth date plus ZIP code is close to unique, so the job keeps a five-year band of birth years and only the first three digits of the ZIP code."
    tables: {"exported record": {set: [[born, "1960-64"], [ZIP code, "021xx"]]}}
  - caption: Pseudonymize. Each row gets a random identifier; the table linking it back to the employee stays in a separate system the analysts can't read.
    send: [{from: pipe, to: keys, label: "id P-7731 = Dana", color: "#2b8a3e"}]
    tables: {"exported record": {set: [[pseudonym, P-7731]]}}
  - caption: "The analysts get rows they can count and compare but not name. Under the GDPR this is still personal data, because the key table exists; it would become anonymous only if no one could re-identify the rows, for example once the key table is destroyed and nothing else links them."
    send: [{from: pipe, to: team, label: "P-7731, 1960-64, 021xx", color: "#e8590c"}]
    ports: {team:pipe: {text: pseudonymized, tone: warn}}
```

```quiz
question: "A company replaces customer names with random IDs and keeps the ID-to-name table on a separate, locked-down server. Under the GDPR, is the dataset anonymous?"
choices:
  - text: "No: it is pseudonymized, and pseudonymized data that can be re-attributed is still personal data"
    correct: true
    why: "Recital 26 says so directly. It would be anonymous only if no one could reasonably re-identify the people, for example if the table were destroyed and nothing else linked."
  - text: "Yes: no one without the table can tell who is who"
    why: "Keeping the key separate is what pseudonymization requires, but the data still relates to identifiable people while the key exists."
  - text: "Yes, as long as the key server is encrypted"
    why: "Encryption protects the key but doesn't change what the data is: re-identification is still possible for whoever holds the key."
```

## The privacy controls in SP 800-53

SP 800-53 Rev. 5 (current release 5.2.0, August 2025) folded privacy into the same catalog as
security. Its Personally Identifiable Information Processing and Transparency (PT) family has eight
controls:

- **PT-1:** policy and procedures.
- **PT-2:** authority to process PII.
- **PT-3:** purposes of processing.
- **PT-4:** consent.
- **PT-5:** privacy notice.
- **PT-6:** the system of records notice that United States federal agencies publish.
- **PT-7:** specific categories of PII, such as SSNs.
- **PT-8:** computer matching requirements.

Privacy also runs through other families. For example, SI-12(1) limits the PII elements a system
keeps, and IR-8(1) adds breaches to the incident response plan. SP 800-53B sets a separate **privacy
baseline** for any system that processes PII, regardless of its low, moderate or high security
categorization. How families, baselines and tailoring work is in `compliance-reading-nist-controls`.

```mermaid
flowchart TD
  Q{"Does the system process PII?"} -->|no| S["security baseline only<br/>(low, moderate or high)"]
  Q -->|yes| B["security baseline<br/>plus the privacy baseline"]
  B --> PT["PT family: authority, purpose,<br/>consent, notice"]
  B --> O["privacy controls in other families,<br/>e.g. SI-12(1), IR-8(1)"]
```

## The GDPR: personal data, controllers and processors

**The plain idea.** The GDPR, Regulation (EU) 2016/679, applies since 25 May 2018. It protects people
("data subjects") by putting duties on whoever decides why and how their data is used. It is broader
than PII as many people use the word: anything about an identifiable person counts.

**Personal data** (Article 4(1)) is "any information relating to an identified or identifiable natural
person". Someone is identifiable if they can be identified "directly or indirectly" — by a name,
identification number, location data, or online identifier. Factors specific to their physical,
physiological, genetic, mental, economic, cultural or social identity count too. So a cookie ID or a
delivery van's location trace is personal data when it relates to a person.

**Special categories** (Article 9(1)) receive extra protection. They cover data revealing racial or
ethnic origin, political opinions, religious or philosophical beliefs, or trade union membership.
They also include genetic data, biometric data used to identify someone, health data, and data about
sex life or sexual orientation. Processing them is prohibited unless an Article 9(2) exception
applies, such as explicit consent or employment law obligations.

**Controller and processor** (Article 4(7) and (8)). The **controller** "determines the purposes and
means of the processing". The **processor** "processes personal data on behalf of the controller". A
shop that uses a payroll company is the controller of its staff's data; the payroll company is its
processor.

Think of the controller as the client who decides what to build and the processor as the
contractor who builds it. The analogy stops where the law does: a processor that starts using the
data for purposes and means it decides itself is treated as a controller for that processing
(Article 28(10)).

**Where it applies** (Article 3). The GDPR covers organizations established in the EU, wherever the
processing happens. It also covers organizations outside the EU that offer goods or services to
people in the EU, or monitor their behavior there.

```show
title: Who is who in one customer order
text: Step through the GDPR roles as a customer in Lyon buys from a shop based outside the EU.
simplifies: One order and one processor. Real shops have many processors (hosting, email, payments), each under a contract with the controller.
stage:
  nodes:
    cust: {at: [60, 150], icon: "🧍", label: "customer (data subject)"}
    shop: {at: [330, 150], kind: server, label: "shop (controller)"}
    mail: {at: [600, 60], kind: cloud, label: "email (processor)"}
    sa: {at: [600, 250], icon: "🏛", label: "supervisory authority"}
  links:
    - cust-shop
    - shop-mail
    - shop-sa
simulate:
  - caption: The customer, in the EU, orders from the shop. The shop is outside the EU but offers goods to people there, so Article 3(2) brings it under the GDPR.
    send: [{from: cust, to: shop, label: "name, address, order", color: "#1c7ed6"}]
  - caption: The shop decides why it holds the data (to deliver the order) and how. That makes it the controller, and the contract is its lawful basis.
    ports: {shop:cust: {text: controller, tone: info}}
  - caption: It hands the address to an email service to send the dispatch notice. The email service acts only on the shop's instructions, so it is a processor.
    send: [{from: shop, to: mail, label: "send dispatch notice", color: "#e8590c"}]
    ports: {mail:shop: {text: processor, tone: info}}
  - caption: "Duties follow the roles. If the shop suffers a breach, it is the controller that must judge the risk and notify the supervisory authority, the public body that enforces the GDPR. A processor's duty is to tell the shop. Knowing who is controller tells you who answers to the customer and the regulator."
    send: [{from: shop, to: sa, label: "breach notice, if needed", color: "#c92a2a"}]
```

```quiz
question: "A hospital uses a cloud provider to host its patient records. The provider never looks at the data and acts only on the hospital's instructions. Who is the controller?"
choices:
  - text: "The hospital: it decides the purposes and means of the processing"
    correct: true
    why: "Article 4(7) defines the controller by who decides why and how. The cloud provider processes on the hospital's behalf, which makes it a processor."
  - text: "The cloud provider, because the data is on its servers"
    why: "Where data is stored doesn't decide the role. A processor holds data on the controller's behalf."
  - text: "Both are controllers, because both handle health data"
    why: "Joint controllers both decide purposes and means. Here only the hospital does."
```

## The GDPR's principles, lawful bases and rights

**The plain idea.** Every use of personal data must follow a few principles, rest on one of six legal
grounds, and leave the person able to ask what you hold and to push back.

**Principles** (Article 5(1)). Personal data must be:

- processed lawfully, fairly and transparently;
- collected for specified, explicit and legitimate purposes, and not reused incompatibly (purpose
  limitation);
- limited to what is necessary (data minimization);
- accurate and kept up to date;
- kept in identifiable form no longer than necessary (storage limitation);
- secured against loss or misuse (integrity and confidentiality).

Article 5(2) adds **accountability**: the controller must be able to *demonstrate* compliance, which
means records, not good intentions.

**Lawful bases** (Article 6(1)). At least one must apply to each processing:

| Basis | Example |
|---|---|
| (a) Consent for specific purposes | a newsletter sign-up box the person ticks |
| (b) Performance of a contract, or steps before one at the person's request | the delivery address for an order |
| (c) A legal obligation on the controller | keeping payroll records that tax law requires |
| (d) Vital interests of the person or someone else | sharing a patient's allergy with an emergency doctor |
| (e) A task in the public interest or official authority | a council keeping its register of electors |
| (f) Legitimate interests, unless overridden by the person's rights | a shop's fraud checks on orders |

Public authorities can't use (f) for their tasks, and the person's interests count more when they are
a child.

**Rights** (Articles 15–22), in outline:

- **Access (15):** see what data is held and how it is used.
- **Rectification (16):** fix inaccurate data.
- **Erasure (17):** the "right to be forgotten", in defined cases.
- **Restriction (18):** limit processing while a dispute is resolved.
- **Notification duty (19):** tell recipients about corrections, erasures or restrictions.
- **Data portability (20):** receive data in a reusable form.
- **Object (21):** stop certain uses, such as direct marketing.
- **Automated decisions (22):** not be subject to decisions based solely on automated processing,
  including profiling, with legal or similarly significant effects.

Article 12(3) sets the clock: answer "without undue delay and in any event within one month". That
deadline can extend by two months for complex or numerous requests.

```show
title: An access request, start to finish
text: Step through a customer's request to see their data, and the one-month clock in Article 12(3).
simplifies: One request through one controller; checking identity and collecting data from every system are each shown as one step.
stage:
  nodes:
    cust: {at: [60, 150], icon: "🧍", label: "customer"}
    dpo: {at: [320, 150], icon: "👤", label: "privacy team"}
    crm: {at: [600, 60], kind: server, label: "orders system"}
    logs: {at: [600, 250], kind: server, label: "web logs"}
  links:
    - cust-dpo
    - dpo-crm
    - dpo-logs
tables:
  "request":
    columns: [item, state]
    rows:
      - [received, day 0]
      - [deadline, one month]
simulate:
  - caption: The customer asks what data the shop holds about them (Article 15). The clock starts when the request arrives.
    send: [{from: cust, to: dpo, label: "what do you hold on me?", color: "#1c7ed6"}]
  - caption: The privacy team confirms it is really the customer asking, so it doesn't hand one person's data to another.
    send: [{from: dpo, to: cust, label: "confirm identity", color: "#1c7ed6"}]
  - caption: It collects the data from every system that holds it, including the web logs that tie the customer's account to IP addresses.
    send:
      - {from: dpo, to: crm, label: query, color: "#2b8a3e"}
      - {from: dpo, to: logs, label: query, color: "#2b8a3e", at: 0.5}
  - caption: "It replies with a copy of the data, the purposes, the recipients and the retention period, inside one month. The customer now knows what the shop holds and can use the other rights, such as rectification or erasure, if something is wrong. A complex or large request could have taken up to two months more."
    send: [{from: dpo, to: cust, label: "copy + purposes + retention", color: "#e8590c"}]
    tables: {"request": {set: [[answered, "within the month"]]}}
```

<details class="deeper"><summary>Going deeper: fines and the proposed changes</summary>

Article 83 sets two ceilings for fines:

- **Controller and processor obligations**, including Articles 25 to 39 (security and breach
  notification among them): "up to 10 000 000 EUR, or in the case of an undertaking, up to 2 % of the
  total worldwide annual turnover of the preceding financial year, whichever is higher".
- **The principles, lawful bases, special categories, data subject rights and international
  transfers**: "up to 20 000 000 EUR, or in the case of an undertaking, up to 4 % of the total
  worldwide annual turnover of the preceding financial year, whichever is higher".

In November 2025 the European Commission proposed a "Digital Omnibus" that would, among other
things, lengthen the breach notice window to the supervisory authority to 96 hours and require it
only for high-risk breaches. As of December 2026 it is still in the European Parliament's committees
and not law; the 72-hour rule below is what applies.

</details>

```quiz
question: "A shop keeps every customer's full order history forever, in case it's useful one day. Which GDPR principle does that break most directly?"
choices:
  - text: "Storage limitation: identifiable data must not be kept longer than the purpose needs"
    correct: true
    why: "Article 5(1)(e). The shop needs to decide how long each purpose (delivery, returns, tax records) really needs the data, then delete or anonymize it."
  - text: "Accuracy"
    why: "Old orders can be perfectly accurate. The problem is keeping them without a purpose that still needs them."
  - text: "None, as long as the data is encrypted"
    why: "Encryption serves integrity and confidentiality, a different principle. It doesn't make indefinite retention lawful."
```

## United States: sector laws and state laws

**The plain idea.** The United States has no single federal privacy law covering everyone. Instead
there are federal laws for particular sectors, comprehensive privacy laws passed by individual states,
and a breach notification law in every state.

**Sector laws**, one line each:

- **HIPAA:** its Privacy Rule, issued by the Department of Health and Human Services, protects
  "protected health information". It covers health plans, health care clearinghouses, health care
  providers conducting certain electronic transactions, and their business associates.
- **The Gramm-Leach-Bliley Act (GLBA):** financial institutions (loans, financial advice, insurance)
  must explain information-sharing practices and offer certain opt-outs. They must also run an
  information security program under the Federal Trade Commission's Safeguards Rule.
- **The Children's Online Privacy Protection Act (COPPA):** online services directed to children
  under 13, or knowingly collecting their data, need verifiable parental consent first.
- **The Family Educational Rights and Privacy Act (FERPA):** schools receiving Department of
  Education funds must let parents (and students from 18 or at college) see and correct education
  records, and limit their disclosure.

**Comprehensive state laws** cover personal data in general, the way the GDPR does. The best known
is the California Consumer Privacy Act (CCPA) of 2018. Voters amended it through the California
Privacy Rights Act (CPRA) (Proposition 24, November 2020), which took effect on 1 January 2023. It
applies to for-profit businesses doing business in California that meet any one of three thresholds:

- annual gross revenue above an inflation-adjusted figure ($26,625,000 for 2025–2026; $28,488,750
  from 1 January 2027);
- buying, selling or sharing the personal information of 100,000 or more California residents or
  households;
- earning half or more of revenue from selling or sharing personal information.

Consumers get rights to know, delete, opt out of sale or sharing, non-discrimination, and (added
by the CPRA) to correct and to limit the use of sensitive personal information. The Attorney General
and the California Privacy Protection Agency enforce it. Many other states have passed comprehensive
laws since; the International Association of Privacy Professionals keeps a tracker of which.

```mermaid
flowchart TD
  D["Personal data about a person in the United States"] --> S{"Which sector?"}
  S -->|health plan or provider| H[HIPAA]
  S -->|financial institution| G[GLBA]
  S -->|online, child under 13| C[COPPA]
  S -->|school records| F[FERPA]
  D --> P{"State comprehensive law?<br/>e.g. CCPA in California"}
  D --> N["State breach notification law<br/>(every state)"]
```

```quiz
question: "A small Texas web shop sells to customers in California and asks whether the CCPA applies. What decides it?"
choices:
  - text: "Whether it does business in California and meets at least one threshold: revenue, 100,000 residents or households, or half its revenue from selling or sharing data"
    correct: true
    why: "Those are the CCPA's applicability tests. A small shop below all three is outside it, even with California customers."
  - text: "Nothing: the CCPA covers every business that has a California customer"
    why: "The CCPA only covers businesses that meet at least one of its thresholds."
  - text: "Whether its servers are in California"
    why: "The test is about doing business in California and the thresholds, not where the servers sit."
```

## Breach notification laws in every state

**The plain idea.** When certain personal information is stolen or exposed, the people it belongs to
have a right to be told, so they can cancel cards, freeze credit or watch for fraud. Every state has
a law that says when.

The National Conference of State Legislatures records that all 50 states, the District of Columbia,
Guam, Puerto Rico and the Virgin Islands have breach notification laws. They require private
businesses — and in most states government bodies too — to notify people when security breaches
expose personally identifiable information.

California's was the first, in force since 1 July 2003. It answered a rise in identity theft, whose
victims have to act quickly to limit the damage (the fold after Washington's rules tells more).

These laws typically define five things:

- who must comply;
- what "personal information" means (such as a name combined with an SSN, driver's license, state
  identification number, or account number);
- what counts as a breach (such as unauthorized acquisition);
- how and when notice must be given;
- exemptions, typically for encrypted data.

Washington State shows the pattern in detail. Under the Revised Code of Washington (RCW) 19.255.005,
personal information is a first name or initial and last name combined with any of the following:

- an SSN, driver's license or state identification card number;
- an account, credit or debit card number "in combination with any required security code, access
  code, or password";
- full date of birth, health insurance data, or biometric data.

A username or email address with its password counts too.

Notice is required when the information "was not secured" (RCW 19.255.010), and data counts as
secured when encrypted to NIST's standard. That is the **safe harbor**: losing a properly encrypted
laptop usually needs no notice, unless the decryption key was taken as well.

Washington's deadline is 30 calendar days after discovery,
and a breach affecting more than 500 Washington residents is also reported to the Attorney General.
Other states set different definitions, deadlines and thresholds, which is why the next decision
always involves counsel.

<details class="deeper"><summary>Going deeper: the first breach notification law</summary>

It was California's. Senate Bill 1386, by Senator Peace with Assembly Member Simitian as principal coauthor, was approved by the Governor on 25 September 2002 and became
operative on 1 July 2003.

Its findings name the problem it answered: identity theft "is one of the
fastest growing crimes committed in California", and victims "must act quickly to minimize the
damage", so prompt notice of possible misuse is "imperative". Notice had to come "in the most
expedient time possible and without unreasonable delay" ([Senate Bill 1386, Chapter 915, Statutes of
2002](http://www.leginfo.ca.gov/pub/01-02/bill/sen/sb_1351-1400/sb_1386_bill_20020926_chaptered.html)).

Its definition is much like Washington's in this lesson: a name with an SSN, a driver's license or
state identification number, or an account or card number with its access code, "when either the
name or the data elements are not encrypted".

</details>

```show
title: Three lost laptops, three different answers
text: Step through how a typical state law treats the same loss under three conditions, using Washington's rules.
simplifies: One state's law and one data type. A real assessment checks every state where affected people live, plus contracts and sector laws.
stage:
  nodes:
    laptop: {at: [60, 150], icon: "💻", label: "stolen laptop"}
    assess: {at: [330, 150], icon: "⚖", label: "privacy + counsel"}
    people: {at: [600, 60], icon: "👥", label: "affected residents"}
    ag: {at: [600, 250], icon: "🏛", label: "Attorney General"}
  links:
    - laptop-assess
    - assess-people
    - assess-ag
tables:
  "three cases":
    columns: [case, disk encrypted, key taken too, notice due]
    rows: []
simulate:
  - caption: "Each time, the laptop holds names with Social Security numbers (SSNs) of more than 500 Washington residents. Case 1: the disk was fully encrypted and the key wasn't with it. The data was secured, so the safe harbor applies and no notice is due."
    send: [{from: laptop, to: assess, label: "encrypted, key safe", color: "#2b8a3e"}]
    tables: {"three cases": {set: [["1", "yes", "no", "no"]]}}
  - caption: Case 2. Same disk, but the password was on a sticky note in the bag. The means to decipher it was taken too, so the encryption no longer protects anyone and notice is due.
    send: [{from: laptop, to: assess, label: "encrypted, key taken", color: "#c92a2a"}]
    tables: {"three cases": {set: [["2", "yes", "yes", "yes"]]}}
  - caption: Case 3. The disk wasn't encrypted. Names with SSNs are personal information, and they weren't secured, so notice is due.
    send: [{from: laptop, to: assess, label: "plain text", color: "#c92a2a"}]
    tables: {"three cases": {set: [["3", "no", "-", "yes"]]}}
  - caption: "In cases 2 and 3 the residents are told within 30 days of discovery, and because more than 500 are affected, the Attorney General is notified as well. The same loss needed no letters at all in case 1: encryption decides it, but only while the key stays safe."
    send:
      - {from: assess, to: people, label: "notice letters", color: "#e8590c"}
      - {from: assess, to: ag, label: "report", color: "#e8590c", at: 0.5}
```

```quiz
question: "An attacker copies a database of names and card numbers. The card numbers were encrypted, but the key was stored in the same database. Does the encryption safe harbor usually apply?"
choices:
  - text: "No: the key was acquired too, so the data wasn't effectively secured"
    correct: true
    why: "Laws such as Washington's require notice when the means to decipher secured data was also acquired. Encryption only protects data whose key stayed safe."
  - text: "Yes: the card numbers were encrypted, which is all the law asks"
    why: "The safe harbor assumes the attacker can't read the data. With the key in the same place, they can."
  - text: "Only if fewer than 500 people are affected"
    why: "The 500 figure decides whether the Attorney General is also told; it doesn't decide whether individuals must be."
```

## A breach from discovery to notice

**The plain idea.** A breach involving personal data is a security incident with extra questions:
*whose* data, *which* data, and *who must be told by when*. Getting those answers fast is why the
plan is written before the breach, not during it.

SP 800-122 §5 adds PII-specific steps to the incident handling lifecycle. When someone reports a
breach, it recommends asking a clear set of intake questions:

- who found it, when, and what happened;
- which system was affected and what it connects to;
- what data was involved, on what medium, and what controls were in place;
- how many people may be affected, and whether law enforcement was contacted.

It also warns not to wipe affected media until someone decides whether the PII must be preserved as
evidence. NIST's current incident response guide is SP 800-61 Rev. 3 (April 2025), framed in the
Cybersecurity Framework 2.0's terms; `soc-reading-incident-response` covers it.

The notification duties come from several directions at once:

- **The GDPR** (Articles 33 and 34):
  - The controller notifies the supervisory authority "without undue delay and, where feasible, not
    later than 72 hours after having become aware of it", unless risk to people is unlikely (Article
    33(1)). A late notice gives reasons, and details may follow in phases (Article 33(4)).
  - A processor tells its controller without undue delay (Article 33(2)).
  - Every breach is documented, whether notified or not (Article 33(5)).
  - If the risk to people is *high*, they must be told in clear, plain language, unless safeguards
    such as encryption made the data unintelligible (Article 34).
- **State laws:** notice to residents, and often a regulator, on each state's deadline.
- **Contracts:** a business taking cards has agreed to its acquiring bank's and the card brands'
  rules. PCI DSS v4.0.1 requirement 12.10.1 expects the incident response plan to cover notifying
  the payment brands and acquirers.

```show
title: A shop's breach, from alert to lessons learned
text: Step through one breach of customer data at a web shop with customers in the EU and in several states.
simplifies: The stages overlap in reality, and the legal assessment is one box here. Each frame stands for a whole conversation or report.
stage:
  nodes:
    alert: {at: [40, 150], icon: "🚨", label: "alert: odd export"}
    ir: {at: [260, 150], icon: "🛡", label: "incident team"}
    legal: {at: [480, 150], icon: "⚖", label: "privacy + counsel"}
    sa: {at: [740, 30], icon: "🏛", label: "EU authority"}
    cust: {at: [740, 150], icon: "👥", label: "customers"}
    brands: {at: [740, 270], icon: "💳", label: "card brands, acquirer"}
  links:
    - alert-ir
    - ir-legal
    - legal-sa
    - legal-cust
    - legal-brands
tables:
  "breach record":
    columns: [item, value]
    rows: []
simulate:
  - caption: Detect. Monitoring flags a large export from the orders database at 02:10 on a Tuesday. The incident team confirms it isn't a scheduled job; awareness of a breach starts the GDPR's 72-hour clock.
    send: [{from: alert, to: ir, label: "export of customer table", color: "#c92a2a"}]
    tables: {"breach record": {set: [[discovered, "Tue 02:10"]]}}
  - caption: Contain. The team blocks the attacker's access and revokes the stolen credentials, but keeps the server's disks and logs as evidence instead of wiping them.
    ports: {ir:alert: {text: contained, tone: ok}}
    tables: {"breach record": {set: [[contained, "Tue 06:40"]]}}
  - caption: Assess. Which data and whose? The logs show names, addresses and email addresses for every customer in the table, some in the EU, some in several states. Card numbers were tokenized and the vault wasn't touched.
    send: [{from: ir, to: legal, label: "what data, whose, how many", color: "#1c7ed6"}]
    tables: {"breach record": {set: [[data, "name, address, email"], [people, "all customers, EU + states"], [cards, "not exposed"]]}}
  - caption: "Decide. Counsel works through each duty. The GDPR authority must be told, since there is a risk to people. Each state's definition is checked one by one: Washington's, for example, counts an email address only together with its password, so name, address and email alone may not require notice there. The card brands are told what the plan requires, even though no cards were exposed."
    tables: {"breach record": {set: [[duties, "EU authority; some states; brands per contract"]]}}
  - caption: Notify. The authority gets a first report inside 72 hours, with details to follow. Customers get clear notices where the law or the risk calls for them, saying what happened and what they can do.
    send:
      - {from: legal, to: sa, label: "Art. 33 notice, Thu 01:30", color: "#e8590c"}
      - {from: legal, to: cust, label: "notice + advice", color: "#e8590c", at: 0.5}
      - {from: legal, to: brands, label: "incident report", color: "#e8590c", at: 1.0}
  - caption: "Lessons learned. Why could one account export the whole customer table? Why did the database hold addresses of customers who hadn't ordered in years? The fixes go back into access control and retention, and the breach record, which the GDPR requires whether or not a notice was sent, shows the regulator what was done."
    tables: {"breach record": {set: [[follow-up, "limit exports; enforce retention"]]}}
```

```mermaid
flowchart TD
  A[detect] --> B[contain, keep evidence]
  B --> C[assess: what data, whose, how many]
  C --> D{notification duties}
  D --> E[EU authority within 72 h if risk]
  D --> F[people: high risk or state law]
  D --> G[card brands and acquirer per contract]
  E & F & G --> H[lessons learned]
```

```quiz
question: "A processor that hosts a controller's customer database finds a breach on Monday. What must the processor do under the GDPR?"
choices:
  - text: "Notify the controller without undue delay; the controller decides on notifying the authority and the people affected"
    correct: true
    why: "Article 33(2) puts the processor's duty on telling the controller. The 72-hour notice to the supervisory authority is the controller's duty."
  - text: "Notify the supervisory authority within 72 hours itself"
    why: "Article 33(1) gives that duty to the controller. The processor's job is to tell the controller promptly so it can meet the deadline."
  - text: "Wait until it knows every detail, then notify everyone at once"
    why: "Article 33(4) lets information be provided in phases precisely so that waiting for every detail doesn't delay the notice."
```

## The fake personal data in PYITE labs

Every name, number and address in PYITE's labs is invented, and chosen so it can't be someone's real
data even by accident:

| Kind | Range used | Why it can't be real |
|---|---|---|
| Social Security numbers | area numbers 900–999 (the first three digits) | the Social Security Administration excludes 000, 666 and 900–999 from assignment |
| Phone numbers | 555-0100 to 555-0199 | the North American Numbering Plan Administrator (NANPA) reserves them as "fictitious, non-working numbers" for entertainment and advertising |
| Email and web addresses | `example.com`, `example.org`, `example.net` | RFC 2606 reserves these names for documentation and examples |
| Card numbers | payment providers' published test numbers, such as Stripe's `4242 4242 4242 4242` | they only work in a provider's test mode and pass the Luhn check (the checksum formula cards use to catch mistyped digits) like a real card |

One caution about the first row: a number beginning with 9 is never an SSN, yet the Internal Revenue
Service issues Individual Taxpayer Identification Numbers (ITINs) in that same nine-digit format.
ITINs begin with 9 and use fourth and fifth digits in 50–65, 70–88, 90–92 or 94–99. Fake SSNs that
avoid those middle digits can't match a real ITIN either.

In `compliance-pii-discovery` you hunt for this data on `app1`, a small shop's
server. You find it with regular
expressions, discard false positives with the Luhn check, record the findings in an inventory, mask
what must stay, and delete the copy nobody needs.

```mermaid
flowchart TD
  V["a value that looks like PII"] --> Q1{"SSN pattern?"}
  Q1 -->|"area 900-999"| OK1[fake by design]
  Q1 -->|other area| R[treat as real: report it]
  V --> Q2{"phone 555-01xx?"}
  Q2 -->|yes| OK2[fictitious range]
  V --> Q3{"card number?"}
  Q3 --> L{"passes Luhn?"}
  L -->|no| FP[false positive]
  L -->|yes| R
```

```quiz
question: "A lab needs fake Social Security numbers (SSNs) for a discovery exercise. Why pick them from a range the issuer never assigns, instead of random nine-digit numbers?"
choices:
  - text: "A random number could belong to a real person; a never-assigned range can't, yet it still looks like the real thing to a discovery tool"
    correct: true
    why: "Test data must be obviously fake to people and still realistic to tools. For SSNs, the Social Security Administration excludes area numbers 900–999 from assignment."
  - text: "Numbers from an unassigned range fail every pattern match, so tools ignore them"
    why: "They match the usual SSN pattern, which is the point: a discovery tool should still find them."
  - text: "Random numbers are too hard to generate"
    why: "Generating them is easy; the problem is that a random one could be someone's real number."
```

## Summary

- PII is any information that can distinguish or trace a person, or that is linked or linkable to one. A record needs no name to count.
- A few ordinary fields together, such as ZIP code, gender and date of birth, can single out one person, so removing names doesn't make data anonymous.
- Rate the harm of a leak from six factors weighed together. The same fields can be low in one context and high in another.
- The safest data is data you never collected. What stays can be de-identified, masked, truncated and limited to the people who need it.
- Under the GDPR, pseudonymized data is still personal data. The controller decides why and how data is used and answers for it; the processor acts for the controller.
- The United States has sector laws, comprehensive laws in some states, and a breach notification law in every state.
- In a breach, contain it, keep the evidence, and find out whose data and which data. Then work through each duty to notify; the GDPR allows 72 hours for the authority.
- Encryption can remove the duty to notify, but only while the key is safe.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| PII | Information that can distinguish or trace a person, or is linked or linkable to one | What counts as PII |
| Linked and linkable | Linked data sits close to the source that names the person; linkable data could be joined to a more distant one | Linked and linkable: how a record becomes a person |
| PII confidentiality impact level | Low, moderate or high harm if the data leaks, weighed from six factors | How much harm would a leak do: confidentiality impact levels |
| Minimization | Collecting and keeping only what the purpose needs | Holding less, and hiding the rest |
| Pseudonymized | Not attributable to a person without extra information kept separately; still personal data | Holding less, and hiding the rest |
| Anonymized | De-identified, with no code or other link left for re-identification | Holding less, and hiding the rest |
| Personal data | Any information about an identified or identifiable natural person, the GDPR's term | The GDPR: personal data, controllers and processors |
| Controller | Whoever decides why and how personal data is processed | The GDPR: personal data, controllers and processors |
| Processor | Whoever processes personal data on the controller's behalf | The GDPR: personal data, controllers and processors |
| Lawful basis | One of the six grounds, at least one of which every processing needs | The GDPR's principles, lawful bases and rights |
| Supervisory authority | The public body that enforces the GDPR and receives breach notices | The GDPR: personal data, controllers and processors |
| Safe harbor | The rule that losing properly encrypted data usually needs no notice, if the key is safe | Breach notification laws in every state |

## Check your understanding

1. A marketing team says its customer file is anonymous because it holds no names, only five-digit
   ZIP code, gender and full date of birth. What would you tell them, and what would you change?
2. Rate a dataset of 300 employees' names, home addresses and salaries kept on a laptop that
   travels to trade fairs. Which of SP 800-122's factors push the rating up, and which safeguard
   would you apply first?
3. Your company keeps the table that maps pseudonyms back to customers. A colleague says that makes
   the dataset safe to share freely under the GDPR. Why is that wrong, and what would make it
   anonymous?
4. A breach is discovered on Friday evening. Which GDPR deadline starts, what if not every fact is
   known by then, and who has to be told if the risk to customers is high?
5. Why might the same stolen laptop require notice in one state and not in another, or not at all?

## Where you'll see this

- `compliance-pii-discovery`: find fake PII in an export, a log and a forgotten backup on
  `app1`, a shop's server, with regular expressions and the Luhn check, then mask, minimize and delete.
- `compliance-troubleshooting`: an assessor's findings to repeat, trace and fix.
- `compliance-reading-pci` and `compliance-pci-scoping`: card data, masking and truncation, and the
  incident plan's duties to the card brands.
- `soc-reading-incident-response`: the incident response lifecycle.

## Reference

- [NIST SP 800-122, Guide to Protecting the Confidentiality of Personally Identifiable Information (April 2010)](https://csrc.nist.gov/pubs/sp/800/122/final): §2.1 definition, distinguish and trace, linked and linkable; §2.2 examples and the partial-identifier footnote; §3.1 impact levels and harm examples; §3.2.1–3.2.6 the six factors; §3.3.2 intranet log and §3.3.3 fraud reporting examples; §4.1.2 training; §4.2.1 minimizing; §4.2.3 de-identifying; §4.2.4 anonymizing techniques; §4.3 security controls (AC-3, AC-5, AC-6); §5 incident response for breaches involving PII. Checked on CSRC as the current final version.
- [L. Sweeney, Simple Demographics Often Identify People Uniquely, Carnegie Mellon University, Data Privacy Working Paper 3 (2000)](https://dataprivacylab.org/projects/identifiability/paper1.pdf): abstract, the 87% figure (216 of 248 million) for ZIP code, gender and date of birth, and about half for place, gender and date of birth.
- [L. Sweeney, k-anonymity: a model for protecting privacy, International Journal on Uncertainty, Fuzziness and Knowledge-based Systems 10(5), 2002](https://dataprivacylab.org/dataprivacy/projects/kanonymity/kanonymity.pdf): abstract (the k-anonymity test, at least k−1 others); footnote 1 (enforcement through generalization and suppression); Example 1 (the Group Insurance Commission data for about 135,000 state employees and families, given to researchers and sold to industry; the twenty-dollar Cambridge voter list and its fields; six voters with Governor Weld's birth date, three men, one in his ZIP code) (linked and linkable)
- [NIST SP 800-53 Rev. 5, Security and Privacy Controls, Release 5.2.0 (August 2025)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final) and the [OSCAL catalog and privacy baseline profile](https://github.com/usnistgov/oscal-content/tree/main/nist.gov/SP800-53/rev5/json): PT-1 to PT-8 titles, SI-12(1) and IR-8(1) in the privacy baseline; [SP 800-53B](https://csrc.nist.gov/pubs/sp/800/53/b/upd1/final) for the privacy baseline.
- [Regulation (EU) 2016/679 (GDPR), official text on EUR-Lex](https://eur-lex.europa.eu/eli/reg/2016/679/oj/eng), read via the article-by-article reproduction at [gdpr-info.eu](https://gdpr-info.eu/): Art. 3 territorial scope; Art. 28(10) processor acting as controller; Art. 99(2) application from 25 May 2018; Art. 4(1), (5), (7), (8), (12) definitions; Art. 5 principles; Art. 6(1) lawful bases; Art. 9 special categories; Art. 12(3) one-month response; Arts. 15–22 rights; Art. 33 and 34 breach notice; Art. 83(4) and (5) fines; Recital 26 pseudonymized and anonymous data.
- [European Parliament Legislative Observatory, 2025/0360(COD) Digital Omnibus](https://oeil.europarl.europa.eu/oeil/en/procedure-file?reference=2025/0360(COD)): status "awaiting committee decision" in December 2026; the proposed 96-hour, high-risk-only breach notice as summarized by [Mayer Brown (January 2026)](https://www.mayerbrown.com/en/insights/publications/2026/01/eu-omnibus-proposal-key-changes-for-global-businesses).
- [NCSL, Security Breach Notification Laws (updated 17 January 2022)](https://www.ncsl.org/technology-and-communication/security-breach-notification-laws): all 50 states, the District of Columbia, Guam, Puerto Rico and the Virgin Islands; what the laws typically define, including the encryption exemption.
- [Wikipedia, Security breach notification laws](https://en.wikipedia.org/wiki/Security_breach_notification_laws), State laws: the California law was the first such law, enacted in 2002 and effective 1 July 2003 (reading-pii, history of breach notice).
- [California Senate Bill 1386 (2002), as chaptered](http://www.leginfo.ca.gov/pub/01-02/bill/sen/sb_1351-1400/sb_1386_bill_20020926_chaptered.html): Chapter 915, approved by the Governor 25 September 2002, filed 26 September 2002, operative 1 July 2003 (Section 5); author Senator Peace, principal coauthor Assembly Member Simitian; findings in Section 1(c) and (e); Civil Code 1798.82(a) timing and (e) definition with the "not encrypted" condition.
- [RCW 19.255.005](https://app.leg.wa.gov/RCW/default.aspx?cite=19.255.005) and [RCW 19.255.010](https://app.leg.wa.gov/RCW/default.aspx?cite=19.255.010) (Washington State): definition of personal information and "secured", the key-acquired exception, the 30-day deadline and the 500-resident Attorney General notice.
- [California Attorney General, California Consumer Privacy Act](https://oag.ca.gov/privacy/ccpa): CPRA as Proposition 24 (November 2020), effective 1 January 2023, applicability thresholds, consumer rights, enforcement; [California Privacy Protection Agency, Updated Monetary Thresholds (posted 8 December 2026)](https://www.cppa.ca.gov/regulations/cpi_adjustment.html): $26,625,000 for 2025–2026 and $28,488,750 from 1 January 2027.
- [IAPP, US State Privacy Legislation Tracker (last updated 30 November 2026)](https://iapp.org/resources/article/us-state-privacy-legislation-tracker/): which states have comprehensive laws (count not given here because it isn't on the public page).
- [HHS, Summary of the HIPAA Privacy Rule](https://www.hhs.gov/hipaa/for-professionals/privacy/laws-regulations/index.html): covered entities and protected health information.
- [FTC, Gramm-Leach-Bliley Act](https://www.ftc.gov/business-guidance/privacy-security/gramm-leach-bliley-act): Privacy Rule and Safeguards Rule; [FTC, Complying with COPPA: Frequently Asked Questions](https://www.ftc.gov/business-guidance/resources/complying-coppa-frequently-asked-questions): FAQ I.1 verifiable parental consent, children under 13, rule amended 22 April 2025.
- [Department of Education, FERPA](https://studentprivacy.ed.gov/ferpa) and [What is FERPA?](https://studentprivacy.ed.gov/faq/what-ferpa): 34 CFR 99.1 applicability; rights transfer at 18 or at a postsecondary institution.
- [PCI DSS v4.0.1, Requirements and Testing Procedures (June 2024)](https://www.pcisecuritystandards.org/document_library/): requirement 3.4.1 masking on display, 3.5.1 truncation among ways to render stored card numbers unreadable, 12.10.1 incident response plan including notification of payment brands and acquirers (summarized, not quoted).
- [NIST SP 800-61 Rev. 3 (April 2025)](https://csrc.nist.gov/pubs/sp/800/61/r3/final): current incident response guide, a CSF 2.0 community profile, superseding Rev. 2.
- [SSA, Social Security Number Randomization FAQ](https://www.ssa.gov/employer/randomizationfaqs.html): randomization from 25 June 2011, excluding area numbers 000, 666 and 900–999.
- [IRS Publication 4757 (Rev. 6-2026)](https://www.irs.gov/pub/irs-access/p4757_accessible.pdf): ITIN format, first digit 9 and fourth and fifth digit ranges.
- [NANPA, 555 Line Numbers](https://nanpa.com/numbering/555-line-numbers): 555-0100 through 555-0199 reserved as fictitious numbers.
- [RFC 2606, Reserved Top Level DNS Names (BCP 32, June 1999)](https://www.rfc-editor.org/rfc/rfc2606.html): §3 example.com, example.net, example.org.
- [Stripe, Testing](https://docs.stripe.com/testing): Visa test number 4242424242424242 and the rule not to use real card details.
