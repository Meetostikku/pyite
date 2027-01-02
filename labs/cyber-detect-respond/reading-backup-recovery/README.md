# Backups you can restore: recovering from loss and ransomware

## Introduction

**The problem.** Data is lost in ordinary ways all the time: a disk fails, someone deletes the wrong folder, an update corrupts a database. A less ordinary way is one a security team meets often: **ransomware**, malicious software that encrypts an organization's files and demands payment for the key. Many ransomware groups also copy the data out first and threaten to publish it.

Modern ransomware uses public-key cryptography: the malware carries only the key that locks, while the attacker keeps the key that unlocks. Nothing on the victim's machine can undo the encryption, so a clean copy kept elsewhere is what's left (how that design came about is told next).

Against all of these, the defense is the same: a copy of the data, kept somewhere the loss can't reach, that you can put back.

**Where it came from.** Ransomware is older than it looks, and its history shows why a copy the attacker can't reach matters. The first known case, the "AIDS Trojan" written by Joseph Popp in 1989, hid files and encrypted only their names, and its key could be pulled out of the program itself, so no one had to pay.

In 1996 Adam Young and Moti Yung showed the fix from the attacker's side: with public-key cryptography the malware carries only the key that locks, while the attacker keeps the key that unlocks ([Wikipedia: Ransomware, History](https://en.wikipedia.org/wiki/Ransomware#History), citing Young and Yung, IEEE Symposium on Security and Privacy, 1996). Once that design is in use, nothing on the victim's machine can undo the encryption. A clean copy kept elsewhere is what's left.

**Where this lesson fits.** This reading follows the `soc-incident` series of the Detect and respond module, where `soc-incident-eradicate-recover` brought a service back after an intrusion; the copy that recovery depends on most is the subject here. No lab runs in it. After it, `soc-reading-asset-inventory` asks what there is to protect in the first place.

## Before you start

- `soc-reading-incident-response`: the Respond and Recover Functions of the Cybersecurity Framework (CSF) 2.0 of the National Institute of Standards and Technology (NIST), and why recovery is checked step by step. This lesson is about the thing recovery depends on most: a good copy of the data.
- Basics assumed: files, disks and servers, and what an administrator account can do.
- No lab runs here. The ideas come back in `soc-incident-eradicate-recover`, where a service is brought back after an intrusion.

## The problem: the copy you need is the one you can restore

The words matter here. A **backup** is a copy made so that data can be restored. A **restore** is putting it back. An organization doesn't need backups; it needs restores. A backup job that reports "success" every night says only that something was written. Whether that something can be read, is complete, and comes back in time is a separate question, and it is the one this lesson is about.

The CSF 2.0 says this in one line. Its Protect Function has the outcome PR.DS-11: backups of data are created, protected, maintained, and tested. Each of those four words gets a section below.

```mermaid
flowchart LR
  A["created: on a schedule that matches how much loss you can accept"] --> B["protected: a copy the attacker's account can't reach or change"]
  B --> C["maintained: kept as long as needed, then retired"]
  C --> D["tested: restored on purpose, timed and checked"]
  D --> E["recovery: the right copy, put back to a clean system"]
```

## How much loss, and how long: RPO and RTO

Before choosing how to back something up, the owner of the system answers two questions. NIST's contingency planning guide, Special Publication (SP) 800-34 Rev. 1, names them:

| Term | Question it answers | Set by |
|---|---|---|
| **Recovery Point Objective (RPO)** | To what point in time must the data be recovered? Put the other way: how much recent work can we afford to lose? | how often the data changes, and what losing a day of it costs |
| **Recovery Time Objective (RTO)** | How long can the system be down, from the outage until it works again? | how long the business can do without it |
| **Maximum Tolerable Downtime (MTD)** | How long can the business process the system supports be stopped before the damage is unacceptable? | the business; the RTO must fit inside it (the RPO is a separate limit, on data, not part of the MTD) |

The RPO sets how often you back up. With a backup every night, the worst case is losing almost a day of work: the RPO is about 24 hours. A database that can only lose minutes needs something more frequent, such as copying its transaction logs every few minutes.

The RTO sets how fast the restore must be. Restoring two terabytes from a copy in another building, over a slow link, may take longer than the RTO allows, even though the data is perfectly safe. That is why the RTO can only be known from a timed restore test, never from the backup job.

```show
title: One server's week, read as an RPO and an RTO
text: Step through a nightly backup schedule, a ransomware event on Thursday afternoon and the restore that follows.
simplifies: "One server with one nightly backup at 01:00; the hours are an example. Real schedules mix nightly full or incremental backups with more frequent copies for data that changes fast."
scene:
  type: lanes
  from: "NIST SP 800-34 Rev. 1 (§3.2.1): RPO, RTO and MTD; the times are an example, not a measured run"
  lanes: [{backups: nightly backups}, {data: server data}]
  slots: [{mon: "Mon 01:00"}, {tue: "Tue 01:00"}, {wed: "Wed 01:00"}, {thu: "Thu 01:00"}, {hit: "Thu 15:00"}, {fix: "Fri 09:00"}]
simulate:
  - caption: "Every night at 01:00 a backup is taken. Each one is a restore point: a moment the data can be put back to."
    mark: {backups.mon: {text: copy, tone: ok}, backups.tue: {text: copy, tone: ok}, backups.wed: {text: copy, tone: ok}, backups.thu: {text: copy, tone: ok}}
  - caption: "Thursday at 15:00 the server's files are encrypted. Work done since 01:00 that day exists only on the encrypted disk."
    pins: {now: hit}
    mark: {data.hit: {text: encrypted, tone: bad}, data.thu: {text: "14 h of work at risk", tone: warn}}
  - caption: "If Thursday's 01:00 copy is good, the loss is 14 hours of work: inside an RPO of 24 hours. A nightly backup can never promise better than that."
    mark: {backups.thu: {text: "restore point", tone: info}}
  - caption: "The restore finishes Friday at 09:00, 18 hours after the event. That is within an RTO of 24 hours only if the restore was timed in a test beforehand; nobody knew it would take 18 hours from the backup job's report."
    pins: {now: fix}
    mark: {data.fix: {text: restored, tone: ok}}
```

## Full, incremental, differential, and why a snapshot is not a backup

There are three ways to choose what each backup copies:

| Kind | Copies | To restore you need | Trade-off |
|---|---|---|---|
| **full** | everything | that one backup | simplest to restore; slowest to take and largest |
| **incremental** | what changed since the last backup of any kind | the last full plus every incremental since | fastest to take; a restore needs the whole chain, and one bad link breaks it |
| **differential** | what changed since the last full | the last full plus the latest differential | grows each day until the next full |

Many modern tools, such as `restic` and BorgBackup, blur this: they split files into pieces, store each piece once, and let every snapshot look like a full backup while only new pieces are written. The question to ask of any tool is the same: what must be intact for a restore to work?

A **snapshot** in a storage system or virtual machine platform is a frozen view of a volume at one moment, often kept on the same storage. It is excellent for undoing a bad update in seconds. It is not a backup on its own, because it shares the fate of the system: if the storage fails, the snapshot goes with it, and an attacker with administrator rights on that system can usually delete snapshots too. Ransomware commonly does exactly that before it starts encrypting.

## 3-2-1, and a copy ransomware can't reach

A long-standing rule of thumb, which the Cybersecurity and Infrastructure Security Agency (CISA) calls a trusted guideline, is **3-2-1**: keep **3** copies of the data, on **2** different kinds of storage, with **1** copy off-site. As an illustration, each number covers one way of losing data: one copy can be damaged, one kind of media can fail in the same way, one building can burn. (The sources here don't say why the rule has these numbers.)

Ransomware added a fourth question: can the attacker reach the copy? An attacker who has taken over an administrator account can reach anything that account can reach. A backup share that is always mounted on the server, or a backup server that accepts deletes from the same domain administrator account (one with administrator rights across a whole Windows domain), will be encrypted or wiped along with everything else.

CISA's #StopRansomware Guide warns that ransomware looks for reachable backups to delete or encrypt, and therefore asks for backups that are **offline** (not reachable from the network at all) and encrypted, and for their availability and integrity to be tested.

Two practical forms of a copy out of reach:

- **Offline**: tapes or disks that are disconnected and stored away. Nothing on the network can touch them; a restore needs someone to fetch them.
- **Immutable**: storage that refuses to change or delete a copy until a retention date has passed, whatever account asks. Object stores offer this as an *object lock*; some backup appliances offer it too. It stays online for fast restores, but the server it protects can't erase it.

The Center for Internet Security (CIS) Controls v8.1 make the same point in Control 11, Data Recovery: Safeguard 11.4 asks for an isolated instance of recovery data, for example through offline, cloud or off-site destinations.

```show
title: The same attack, two kinds of backup
text: An attacker holds a domain administrator account. Step through what that account can reach.
simplifies: "One file server, one mounted backup share and one immutable copy; the attacker's way in is left out. The backup server and the immutable store stand for any storage the attacker's account can or can't change."
stage:
  nodes:
    adm: {at: [60, 140], icon: "🕵", label: "stolen admin account"}
    fs: {at: [280, 60], kind: server, label: "file server"}
    share: {at: [280, 230], kind: server, label: "backup share (mounted)"}
    imm: {at: [540, 140], kind: server, label: "immutable copy"}
  links:
    - adm-fs
    - adm-share
    - fs-share
    - share-imm
simulate:
  - caption: "The account signs in to the file server, as an administrator can."
    send: [{path: [adm, fs], label: "admin login", color: "#c92a2a"}]
  - caption: "Before encrypting anything, it looks for backups. The share is mounted and writable with the same rights, so its copies are deleted first."
    send: [{path: [adm, share], label: "delete backups", color: "#c92a2a"}]
    ports: {share:adm: {text: "wiped", tone: bad}}
  - caption: "Then the file server's data is encrypted."
    ports: {fs:adm: {text: "encrypted", tone: bad}}
  - caption: "The immutable copy was written by the backup job with a retention date. A delete from any account is refused until that date, so it survives."
    send: [{path: [share, imm], label: "delete? refused", color: "#c92a2a", drop: true}]
    ports: {imm:share: {text: "intact", tone: ok}}
  - caption: "The recovery starts from the immutable copy. The mounted share helped with everyday restores but was no defense against this account."
    ports: {imm:share: {text: "restore from here", tone: ok}}
```

## Protecting the backup system itself

If backups are what lets an organization refuse to pay, the backup system becomes a target in its own right. CIS Safeguard 11.3 asks that recovery data be protected with controls equivalent to those on the original data. In practice that means:

- **Separate credentials.** The accounts that run and administer backups are not everyday administrator accounts, and they use multi-factor authentication. A stolen domain administrator account should not be able to delete backups.
- **Encryption.** Backups hold everything, including personal data, so they are encrypted, in transit and at rest. The encryption key is kept apart from the backups, and its loss is planned for: an encrypted backup without its key can't be restored.
- **Least privilege.** The server being backed up can write new backups, but not delete or rewrite old ones. Pull-based designs, where the backup server connects to the client, or append-only repositories, do this.
- **Monitoring.** A backup job that suddenly fails, a retention setting that is shortened, or many deletes on the backup store are alerts worth a security analyst's attention: they often come before the encryption starts.

## Restore tests: the only proof

A backup is only known to work once something has been restored from it. CIS Safeguard 11.5 asks for backup recovery to be tested quarterly, or more often, on a sample of the systems in scope. A good test answers four questions, and the backup job's "success" answers none of them:

| Question | How the test answers it |
|---|---|
| Is the data there and readable? | restore it to a spare place, open the files, start the database |
| Is it complete? | compare file counts, sizes or checksums with the source at the backup's time |
| How long does it take? | time the whole restore, including fetching an offline copy, and compare with the RTO |
| Can we do it without the people who set it up? | follow the written procedure, ideally with someone who hasn't done it before |

Most backup tools also have a self-check that reads the repository and verifies its internal structure, such as `restic check` (it reads the stored data itself only when asked, with `--read-data`). It is a useful nightly job, but it proves the backup is consistent, not that the application comes back working. Only a restore shows that.

```show
title: What a restore test finds that a backup report can't
text: Step through one quarterly restore test of a database server's backup.
simplifies: "An example test; the findings are typical kinds of failure, not results from a measured run."
scene:
  type: table
  from: "CIS Safeguard 11.5 (quarterly restore tests); an example test, not a measured run"
tables:
  "restore test, database server":
    columns: [check, result, what it tells you]
    rows: []
simulate:
  - caption: "The nightly job has reported success for 90 days. The test restores last night's backup to a spare server."
    tables: {"restore test, database server": {set: [["backup job report", "success, 90 nights", "something was written"]]}}
  - caption: "The files restore and the checksums match the backup's own record."
    tables: {"restore test, database server": {set: [["files restored, checksums", "match", "complete and unchanged"]]}}
    mark: {"restore test, database server": {"files restored, checksums": ok}}
  - caption: "The database won't start: the backup copied its files while it was running, so they are inconsistent. The fix is a database-aware dump or a pause before the copy."
    tables: {"restore test, database server": {set: [["database starts", "fails", "running-database copy unusable"]]}}
    mark: {"restore test, database server": {"database starts": bad}}
  - caption: "The restore took 31 hours, against an RTO of 24. The data was safe, but the plan wasn't."
    tables: {"restore test, database server": {set: [["time to restore", "31 h (RTO 24 h)", "RTO not met"]]}}
    mark: {"restore test, database server": {"time to restore": warn}}
  - caption: "Both findings go to the system's owner with a date to fix and re-test. A test that finds problems has done its job."
```

## Recovery during an incident: a clean point, checked first

During a ransomware incident or an intrusion, restoring is not only "put back the latest copy". Three questions come first, and `soc-reading-incident-response` placed them in the Recover Function:

1. **Is the way in closed?** Restoring onto a system the attacker can still reach just gives them a second go. Eradication comes first, or the restore goes to a new, clean system.
2. **Which restore point is clean?** Attackers are often inside for days or weeks before they act. The latest backup may already contain their foothold: a scheduled task, a new account, a changed program. The incident's timeline says when the intrusion began, and the restore point is chosen from before that, then brought forward with clean data where possible.
3. **Is the backup itself intact?** CSF 2.0 has an outcome for exactly this, RC.RP-03 in its Recover Function: the integrity of backups and other restoration assets is verified before they are used. That means checking the copy's checksums and scanning it for the attacker's known indicators before trusting it.

After the restore, the system's integrity is verified again and the service is watched for signs that the attacker is back, as `soc-incident-eradicate-recover` does for its server.

> **Think about it:** your restore point is from before the intrusion, so the last two weeks of legitimate work are missing. Who decides whether to bring that data forward from later, possibly tainted, backups, and what would you check before you did?

## Summary

- An organization doesn't need backups; it needs restores. A job that reports success says only that something was written.
- The recovery point objective sets how often you back up, and the recovery time objective sets how fast the restore must be. Only a timed restore shows whether the second is met.
- Full, incremental and differential backups trade the size of each copy against what a restore needs intact.
- A snapshot on the same storage undoes a bad update, but it shares the fate of the system it protects.
- The 3-2-1 rule asks for three copies, on two kinds of storage, with one off-site. Ransomware adds a question: can the attacker's account reach the copy?
- An offline or immutable copy survives a stolen administrator account, and a mounted backup share doesn't.
- A restore test proves that the data is readable, complete, back in time, and restorable by someone else.
- During an incident, close the way in, choose a restore point from before the intrusion, and verify the backup's integrity before using it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Restore | Putting backed-up data back | The problem: the copy you need is the one you can restore |
| Recovery Point Objective (RPO) | The point in time data must be recovered to: how much recent work may be lost | How much loss, and how long: RPO and RTO |
| Recovery Time Objective (RTO) | How long the system may be down before it works again | How much loss, and how long: RPO and RTO |
| Maximum Tolerable Downtime (MTD) | How long the business process can stop before the damage is unacceptable | How much loss, and how long: RPO and RTO |
| Incremental backup | A copy of what changed since the last backup of any kind | Full, incremental, differential, and why a snapshot is not a backup |
| Differential backup | A copy of what changed since the last full backup | Full, incremental, differential, and why a snapshot is not a backup |
| Snapshot | A frozen view of a volume at one moment, often on the same storage | Full, incremental, differential, and why a snapshot is not a backup |
| 3-2-1 rule | Three copies, two kinds of storage, one copy off-site | 3-2-1, and a copy ransomware can't reach |
| Offline copy | A copy not reachable from the network at all | 3-2-1, and a copy ransomware can't reach |
| Immutable copy | A copy that no account can change or delete until its retention date | 3-2-1, and a copy ransomware can't reach |
| Restore test | Restoring on purpose to check readability, completeness and time | Restore tests: the only proof |
| Restore point | A moment the data can be put back to | How much loss, and how long: RPO and RTO |

## Check your understanding

1. A system owner says "we back up every night, so we can be back within a day". Which of their two claims does a nightly schedule support, and which needs a test to know?
2. A virtual machine platform keeps hourly snapshots on the same storage array. Against which losses does that protect, and against which does it not?
3. Which single change would most reduce what a stolen domain administrator account can do to your backups, and why?
4. A restore test shows the files come back but the application doesn't start. What does that tell you about how the backup was made?
5. During an intrusion that began 10 days ago, how do you pick the restore point, and what do you check on that copy before you use it?

## Where you'll see this

- `soc-incident-eradicate-recover`: a service brought back after an intrusion, and its integrity checked before it is declared recovered.
- `soc-incident-lessons`: a post-incident report, where a missing or untested backup is the kind of finding that becomes an action.
- `soc-reading-incident-response`: the Recover Function and its categories.

## Reference

- [Wikipedia, Ransomware, History](https://en.wikipedia.org/wiki/Ransomware#History): the AIDS Trojan (Joseph Popp, 1989), its key recoverable from the code; public-key data kidnapping introduced by Adam L. Young and Moti Yung in 1996 (A. Young and M. Yung, "Cryptovirology: extortion-based security threats and countermeasures", IEEE Symposium on Security and Privacy, 1996, pp. 129 to 140) (Introduction)
- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0 (February 2024)](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): PR.DS-11 (backups created, protected, maintained and tested); the Recover Function, RC.RP and RC.CO, including RC.RP-03, the integrity of backups verified before restoration (Appendix A)
- [NIST SP 800-34 Rev. 1, Contingency Planning Guide for Federal Information Systems](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-34r1.pdf): MTD, RTO and RPO (§3.2.1 and the glossary), "Unlike RTO, RPO is not considered as part of MTD"
- [CIS Controls, Control 11: Data Recovery](https://www.cisecurity.org/controls/data-recovery): the control's overview
- [CIS Controls Assessment Specification, Control 11](https://cas.docs.cisecurity.org/en/latest/source/Controls11/): Safeguards 11.1 to 11.5 in full: 11.3 protect recovery data, 11.4 an isolated instance, 11.5 test recovery quarterly
- [CISA #StopRansomware Guide](https://www.cisa.gov/stopransomware/ransomware-guide): offline, encrypted backups; ransomware that seeks out reachable backups; testing their availability and integrity
- [CISA, Back Up Business Data](https://www.cisa.gov/back-business-data): the 3-2-1 rule
- [restic documentation, Working with repositories](https://restic.readthedocs.io/en/stable/045_working_with_repos.html): what `restic check` verifies, and `--read-data`
