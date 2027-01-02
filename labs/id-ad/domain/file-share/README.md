# A file server in the domain

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD), Samba's among it, and
explains in its Part 7 how a member file server fits in a domain: it runs Samba's `smbd` and `winbindd`,
never the domain controller's own service. In this lab Harbor gets that file server.

**The problem it solves.** Harbor keeps its project files on a shared drive that anyone on the network can open. The office wants one
file server, `fs1`, that knows the domain's users, lets the `staff` group into the projects folder and
nobody else, and lets alice in with the Kerberos ticket she already has, with no extra password.

A file server also has to be sure that what arrives is what was sent. Server Message Block (SMB), the
file-sharing protocol `fs1` speaks, can sign every message for that, and Part 3 shows what changes when
`fs1` requires it.

**Where this lab fits.** This is the sixth lab of the `ad-domain` series, in the module "Active Directory on
Samba", after `ad-domain-second-dc`, whose two domain controllers `fs1` uses. Next, `ad-domain-secure-defaults`
applies the rest of the baseline from `ad-reading-secure-defaults` to the whole domain.

## Before you start

- `ad-primer`, Part 7 (how Samba fits): a member file server runs `smbd` and `winbindd`, never the domain
  controller's `samba` service, and gets Linux IDs for domain users from an ID-mapping back end. Today you
  build that member.
- `ad-reading-secure-defaults`, Part 2 (Server Message Block (SMB) signing): what signing protects, and why a member file server
  doesn't require it until told to. Today you count the signed messages and see the difference.
- `ad-domain-second-dc`: the domain now has two Domain Controllers (DCs), `dc1` and `dc2`, and erin, the
  user you created on `dc2`.

## Scenario

Today you join `fs1` to the domain as a Samba member, map domain users and groups to Linux IDs, share
`/srv/projects` to `staff`, reach it from `ws1` as alice and as dave, then make `fs1` require SMB signing on
every message. Last, the directory hands out the Linux IDs, so alice has one User Identifier (UID) on `fs1`
and on `srv1`.

| Node | Address | Role today |
|---|---|---|
| `fs1` | `10.40.0.22` | the file server: Samba `smbd` and `winbindd`, a member of `ad.harbor.test` |
| `dc1`, `dc2` | `10.40.0.11`, `10.40.0.12` | the two DCs: Kerberos, the directory, and the Domain Name System (DNS) |
| `ws1` | `10.40.0.31` | the admin workstation, with `kinit` and `smbclient` |
| `srv1` | `10.40.0.21` | the Linux member server, joined through the System Security Services Daemon (SSSD) in `ad-domain-join-linux` |
| `ns1`, `sw1` | | the outside name server, and the office switch |

**Lab credentials** (lab-local test values): the domain `administrator` `Harbor-Admin-2026`; alice
`Alice-2026` (in `staff`); dave `Dave-2026` (in `contractors`, not in `staff`).

> **What's real here.** Samba 4.22.11 from Debian 13's own packages (`samba`, `winbind`, `smbclient`),
> configured as on any Debian member server. Windows clients aren't run in PYITE; `smbclient` on `ws1`
> plays the office's desktop.

## Concepts for this lab

### A member server, not a DC

A Samba member provides no domain services. `smbd` serves the shares, and `winbindd` talks to the DCs:
it checks sign-ins and turns domain users and groups into users and groups Linux can see. The Samba wiki
says not to start the `samba` service, the DC's, on a member (Samba wiki, Setting up Samba as a Domain
Member). The wiki also advises against serving files from a DC when there are several DCs, which is why
the office has `fs1`.

<details class="deeper"><summary>Going deeper: security = ads</summary>

`security = ads` in `smb.conf` makes Samba act as a domain member in an Active Directory realm (smb.conf(5)). `net ads join` then creates `fs1`'s computer account in the domain and gives
`fs1` a machine password, kept in Samba's `secrets.tdb` (net(8), smb.conf(5) `kerberos method`).

</details>

### From a SID to a Linux user ID

Every domain user and group has a security identifier (SID): the domain's SID plus a Relative Identifier (RID).
Linux needs a User Identifier (UID) and a Group Identifier (GID). The `rid` back end computes them, with no database
(idmap_rid(8)):

    ID = RID - BASE_RID + LOW_RANGE_ID

With `idmap config HARBOR : range = 10000-999999` and no base RID, a user with RID 1107 gets UID 11107. The
Samba wiki suggests 3000-7999 for the default domain `*` (built-in groups, other domains) and 10000-999999
for the domain itself, so neither overlaps local users. The `rid` back end can't be the default; `*` uses
`tdb`, which stores the IDs it hands out (idmap_rid(8)).

Every member with the same `[global]` section computes the same IDs (Samba wiki).

### Who may open a share

Two checks stand between alice and a file. Samba checks the share first: `valid users = @HARBOR\staff`
lets in members of that group, and nobody else; a name starting with `@` is a group (smb.conf(5)
`valid users`, `invalid users`). Then Linux checks the folder's own permissions, as the Linux user
winbind mapped her to. Kerberos proves who alice is; it doesn't decide what she may open.

### SMB signing in SMB2 and SMB3

A signed message carries a signature made from the session key, so a changed message no longer matches it
(Microsoft Learn, Overview of SMB signing). For SMB2 and later, signing is only required or not required:
smb.conf(5) says that "for the SMB2 protocol, by design, signing cannot be disabled", and
`server signing = mandatory` "will still require SMB2 clients to use signing".

A session is signed if either end requires it (Microsoft Learn). A Samba member's default doesn't require
it; an Active Directory (AD) DC's does (smb.conf(5) `server signing`).

Why the difference? Microsoft's page gives both halves. Windows DCs require signing from everyone connecting
to them, typically for the sysvol and netlogon shares, where clients fetch Group Policy and logon scripts;
on the client side, Universal Naming Convention (UNC) hardening goes further for those two shares and also
requires Kerberos.

For other file servers, the page warns that non-Microsoft servers may not work with signing required, so you
might need to turn the requirement off ([Microsoft Learn, Overview of SMB
signing](https://learn.microsoft.com/en-us/windows-server/storage/file-server/smb-signing-overview)).

## Part 1 — fs1 joins the domain

### The idea

`fs1` has Samba installed with the package's sample `smb.conf`, and knows nothing about the domain. You
write a member's `smb.conf`, join the domain with `net ads join`, tell Linux to ask winbind for users and
groups, and start the two services. Then a domain user is a Linux user on `fs1`.

```show
title: "fs1 joins, and meets alice"
text: "Step through fs1 joining the domain, then winbind turning alice's SID into Linux IDs."
simplifies: "The groups= list of id is cut to the groups this lab uses; net ads info prints more lines."
scene:
  type: terminal
  host: "root@fs1"
  prompt: "#"
  from: "ad-domain-file-share, Samba 4.22.11 on fs1: net ads testjoin, net ads info, getent, id"
simulate:
  - caption: "After net ads join, testjoin checks that fs1's computer account works."
    run:
      cmd: "net ads testjoin"
      out: |
        Join is OK
      hl: {"Join is OK": ok}
  - caption: "net ads info asks a DC about the domain: dc1 answered, for LDAP and as the KDC."
    run:
      cmd: "net ads info"
      out: |
        LDAP server: 10.40.0.11
        LDAP server name: dc1.ad.harbor.test
        Workgroup: HARBOR
        Realm: AD.HARBOR.TEST
        KDC server: 10.40.0.11
      hl: {"Realm: AD.HARBOR.TEST": info}
  - caption: "With winbind in nsswitch.conf, getent finds a domain user: HARBOR\\alice, UID 11107, home and shell from the templates."
    run:
      cmd: "getent passwd 'HARBOR\\alice'"
      out: |
        HARBOR\alice:*:11107:10513::/home/alice:/bin/bash
      hl: {"11107": ok}
  - caption: "11107 is 10000 plus alice's RID, 1107. Domain Users is RID 513, so GID 10513. BUILTIN\\users came from the * range, 3000 and up."
    run:
      cmd: "id 'HARBOR\\alice'"
      out: |
        uid=11107(HARBOR\alice) gid=10513(HARBOR\domain users)
        groups=...,11103(HARBOR\staff),3001(BUILTIN\users)
      hl: {"11103(HARBOR\\staff)": ok, "3001(BUILTIN\\users)": info}
  - caption: "Outcome: alice is a Linux user on fs1 without an entry in /etc/passwd. Her staff group is a Linux group too."
```

**Predict.** `srv1` showed alice as UID 1944801107 in `ad-domain-join-linux`. Will `fs1` give her the
same number?

**Task 1.** On `fs1`, write the member's `smb.conf`:

```bash on:fs1
cat > /etc/samba/smb.conf <<'CONF'
[global]
    workgroup = HARBOR
    realm = AD.HARBOR.TEST
    security = ads
    interfaces = lo eth1
    bind interfaces only = yes
    kerberos method = secrets and keytab
    idmap config * : backend = tdb
    idmap config * : range = 3000-7999
    idmap config HARBOR : backend = rid
    idmap config HARBOR : range = 10000-999999
    template shell = /bin/bash
    template homedir = /home/%U
CONF
```

| Line | Means (smb.conf(5) unless noted) |
|---|---|
| `workgroup = HARBOR` | the domain's short (NetBIOS) name, which `ad-domain-provision` chose |
| `realm = AD.HARBOR.TEST` | the Kerberos realm, the Active Directory domain's name in capitals |
| `security = ads` | act as a member of an Active Directory domain |
| `interfaces`, `bind interfaces only` | serve SMB on the office network `eth1` (and loopback) only |
| `kerberos method = secrets and keytab` | check Kerberos tickets with the machine password in `secrets.tdb` first, then the system keytab |
| `idmap config * ...` | built-in groups and anything outside the `HARBOR` domain: `tdb`, IDs 3000-7999 |
| `idmap config HARBOR ...` | the domain's users and groups: `rid`, IDs 10000-999999 (idmap_rid(8)) |
| `template shell`, `template homedir` | the shell and home winbind gives domain users; the defaults are `/bin/false` and `/home/%D/%U` |

Then join, as the domain administrator (password `Harbor-Admin-2026`), let Linux ask winbind, and start
the services:

```bash on:fs1
net ads join -U administrator
sed -i -E '/^(passwd|group):/ s/$/ winbind/' /etc/nsswitch.conf
grep -E '^(passwd|group):' /etc/nsswitch.conf
systemctl enable --now winbind smbd
```

- `net ads join -U administrator` joins the Active Directory domain named in `smb.conf`, prompting for
  the password; it creates `fs1`'s computer account (net(8)).
- The `sed` line adds `winbind` to the end of the `passwd` and `group` lines, after `files`. The Samba
  wiki says to keep `files` first, and not to add `winbind` to `shadow`.
- `enable --now` starts the services and keeps them on at boot. `samba`, the DC service, stays off.

Now read what the member knows. winbind may need a few seconds after it starts:

```bash on:fs1
net ads testjoin
net ads info
wbinfo -u
getent passwd 'HARBOR\alice'
id 'HARBOR\alice'
```

- `testjoin` checks that the join is still valid (net(8)).
- `wbinfo -u` lists the domain's users through winbind (wbinfo(1)).
- `getent passwd` asks the Name Service Switch, so it shows what any Linux program would see. The single
  quotes keep the shell from eating the backslash.

### What happened

`testjoin` said `Join is OK`, and `net ads info` named `dc1` as the Lightweight Directory Access Protocol (LDAP) server and the Key Distribution Center (KDC) (the terminal
card shows both). `wbinfo -u`:

```text
HARBOR\carol
HARBOR\bob
HARBOR\guest
HARBOR\administrator
HARBOR\erin
HARBOR\krbtgt
HARBOR\alice
HARBOR\dave
```

<details class="deeper"><summary>Going deeper: reading the output</summary>

erin is there: she was created on `dc2`, and `fs1` asked `dc1`. `getent` and `id` gave alice UID 11107
and the groups in the card. On `srv1`, SSSD computed 1944801107 for the same alice: each member computes
its IDs its own way, and only members with the same settings agree. That matters if one folder is ever
reached by both, for example over the Network File System; for SMB shares on `fs1`, only `fs1`'s numbers
count.

</details>

```quiz
question: "A new user, frank, gets RID 1110 in the domain. What UID will fs1 give HARBOR\\frank?"
choices:
  - text: "11110: the rid back end adds the RID to the start of HARBOR's range, 10000"
    correct: true
    why: "idmap_rid(8): ID = RID - BASE_RID + LOW_RANGE_ID, with no base RID set."
  - text: "The next free number after the last user winbind saw"
    why: "That is how tdb hands out IDs, for the * range. rid computes the number, with no database."
  - text: "It can't be known until frank signs in to fs1"
    why: "The ID depends only on the RID and the range, so every member with the same smb.conf computes it in advance."
```

## Part 2 — The projects share, for staff only

### The idea

A share is a folder that `smbd` offers by name. You create `/srv/projects`, give it to the domain group
`HARBOR\staff`, and add a `[projects]` section with `valid users = @HARBOR\staff`. From `ws1`, alice
uses the Kerberos ticket from `kinit`: `smbclient` asks the KDC for a ticket to `cifs/fs1.ad.harbor.test`,
the file server's service principal, and presents it to `fs1`.

```show
title: "alice and dave open //fs1/projects"
text: "Step through alice's ticket reaching fs1, the share check, and dave being turned away."
simplifies: "SMB negotiate and session setup are drawn as one message each; the KDC is whichever DC DNS gave first."
scene:
  type: ladder
  from: "ad-domain-file-share on ws1: kinit, smbclient --use-kerberos=required, klist"
  parties: [{ws1: "ws1 (smbclient)"}, {kdc: "KDC (dc1 or dc2)"}, {fs1: "fs1 (smbd)"}]
simulate:
  - caption: "alice has a TGT from kinit. smbclient asks the KDC for a service ticket to fs1's file service."
    send: [{from: ws1, to: kdc, label: "TGS-REQ cifs/fs1.ad.harbor.test"}, {from: kdc, to: ws1, label: "TGS-REP: service ticket"}]
  - caption: "smbclient and fs1 agree on a dialect, then alice's session setup carries the ticket. fs1 opens it with its own key: this is alice."
    send: [{from: ws1, to: fs1, label: "NEGOTIATE (SMB3_11)"}, {from: ws1, to: fs1, label: "SESSION_SETUP + Kerberos ticket"}]
    mark: {fs1: "HARBOR\\alice"}
  - caption: "Tree connect to projects: alice is in HARBOR\\staff, so valid users lets her in, and ls lists plan.txt."
    send: [{from: ws1, to: fs1, label: "TREE_CONNECT projects"}, {from: fs1, to: ws1, label: "ok: plan.txt"}]
    mark: {ws1: "plan.txt"}
  - caption: "dave signs in the same way, with his own ticket. His session is set up: he is dave."
    send: [{from: ws1, to: fs1, label: "SESSION_SETUP + dave's ticket"}]
  - caption: "But dave isn't in staff: the tree connect to projects is refused."
    send: [{from: fs1, to: ws1, label: "NT_STATUS_ACCESS_DENIED",
            pdu: {proto: SMB2, command: TREE_CONNECT, share: projects, status: NT_STATUS_ACCESS_DENIED}, tag: [status]}]
    mark: {ws1: "tree connect failed"}
  - caption: "Outcome: Kerberos proved who each of them was; valid users decided who may open the share."
```

**Predict.** dave's ticket is valid and his password is right. At which step will `fs1` refuse him?

**Task 2.** On `fs1`, make the folder and a file in it, give them to the `staff` group, and share it:

```bash on:fs1
mkdir -p /srv/projects
echo "Harbor office project plan" > /srv/projects/plan.txt
chgrp -R 'HARBOR\staff' /srv/projects
chmod 2770 /srv/projects
chmod 0660 /srv/projects/plan.txt
cat >> /etc/samba/smb.conf <<'CONF'

[projects]
    path = /srv/projects
    valid users = @HARBOR\staff
    read only = no
CONF
systemctl restart smbd
ls -l /srv/projects
testparm -s 2>/dev/null | sed -n '/\[projects\]/,$p'
```

- `chgrp -R 'HARBOR\staff'` works because winbind made `staff` a Linux group on `fs1`.
- `2770`: the owner and the group may read, write and enter the folder, others nothing; the leading `2`
  (the set-group-ID bit) makes files created in the folder take its group (inode(7)).
- `path` is the folder the share offers; `valid users = @HARBOR\staff` admits the group's members only;
  `read only = no` lets them write, since the default is `yes` (smb.conf(5)).
- `testparm -s` reads `smb.conf`, checks it, and prints it as Samba understands it (testparm(1)).

On `ws1`, get alice a ticket and list the share, then do the same as dave:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice
kinit alice
smbclient --use-kerberos=required //fs1.ad.harbor.test/projects -c ls
klist
export KRB5CCNAME=FILE:/tmp/dave
kinit dave
smbclient --use-kerberos=required //fs1.ad.harbor.test/projects -c ls
```

- `KRB5CCNAME` gives each user a separate credential cache, so both can be tried from one shell.
- `--use-kerberos=required` makes `smbclient` use the ticket in the cache and nothing else. It needs the
  server's DNS name, not an Internet Protocol (IP) address (smbclient(1)).
- `-c ls` runs one command and exits.

### What happened

```text
Can't load /etc/samba/smb.conf - run testparm to debug it
  .                                   D        0  Thu Dec 24 03:56:02 2026
  ..                                  D        0  Thu Dec 24 03:56:02 2026
  plan.txt                            N       27  Thu Dec 24 03:56:02 2026
```

`ws1` has no `smb.conf` of its own; `smbclient` says so and carries on, as the listing shows. alice's
`klist` now holds two tickets:

```text
Valid starting     Expires            Service principal
12/24/26 03:56:03  12/24/26 13:56:03  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
	renew until 12/25/26 03:56:03
12/24/26 03:56:03  12/24/26 13:56:03  cifs/fs1.ad.harbor.test@AD.HARBOR.TEST
	renew until 12/25/26 03:56:03
```

`cifs/fs1.ad.harbor.test` is the service ticket `smbclient` asked for: no password went to `fs1`. dave:

```text
tree connect failed: NT_STATUS_ACCESS_DENIED
```

dave got as far as the tree connect, the request to open the share itself. On `fs1`, the folder is
owned by `HARBOR\staff` with group read and write:

```text
-rw-rw---- 1 root HARBOR\staff 27 Dec 24 03:56 plan.txt
```

```quiz
question: "Someone removes the valid users line, and restarts smbd. Can dave now read plan.txt?"
choices:
  - text: "He can open the share, but not read plan.txt: Linux still says only root and the staff group may read it"
    correct: true
    why: "Without valid users anyone may connect (smb.conf(5)); the file's own permissions, -rw-rw---- for HARBOR\\staff, still keep dave out."
  - text: "Yes: the share no longer checks anything"
    why: "Samba still opens files as the Linux user dave maps to, and the file permissions apply."
  - text: "No: his ticket is refused"
    why: "His ticket was never the problem; it proves he is dave."
```

## Part 3 — Require signing on fs1

### The idea

On its defaults, `fs1` doesn't require signing. You count how many SMB2 messages of alice's session are
signed, set `server signing = mandatory`, and count again. `smbclient -d 10`, debug level 10, the most
detailed (smbclient(1)), logs one `signed SMB2 message` line for each message it signs.

<details class="deeper"><summary>Going deeper: how SMB signing changed with the dialects</summary>

Signing has changed with the dialects, the versions of the SMB protocol: SMB1 signed with Message Digest 5
(MD5), SMB 2.02 with HMAC-SHA-256, and SMB 3.0 with a cipher-based message authentication code built on the
Advanced Encryption Standard ([Microsoft Learn, Overview of SMB
signing](https://learn.microsoft.com/en-us/windows-server/storage/file-server/smb-signing-overview)).

</details>

```show
title: "server signing on a Samba member, for SMB2 and SMB3"
text: "Step through the values of server signing and what each means once SMB2 or later is negotiated."
simplifies: "SMB1 is left out: Samba's default minimum protocol is already SMB2."
scene:
  type: table
  from: "smb.conf(5), Samba 4.22: server signing; Microsoft Learn, Overview of SMB signing"
tables:
  "server signing":
    columns: [value, on a member, for SMB2 and SMB3]
    rows:
      - [default, the default, "not required; on a DC, required"]
      - [auto, offered, not required]
      - [disabled, treated as auto, "can't be turned off for SMB2"]
      - [mandatory, required, "every message must be signed"]
simulate:
  - caption: "fs1 starts on default. On a member that means not required; only a DC requires it by default."
    mark: {"server signing": {default: warn}}
  - caption: "disabled can't switch SMB2 signing off: smb.conf(5) says it is treated as auto."
    mark: {"server signing": {disabled: info}}
  - caption: "mandatory is the one that changes anything: fs1 requires signing on every SMB2 and SMB3 message."
    mark: {"server signing": {mandatory: ok}}
  - caption: "Outcome: for SMB2 and SMB3 the question is not on or off, but required or not. One end requiring it is enough."
```

**Predict.** With signing not required, will none of alice's messages be signed, or some?

**Task 3.** On `ws1`, with alice's ticket, count the signed messages of one `ls`:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice
smbclient -d 10 --use-kerberos=required //fs1.ad.harbor.test/projects -c ls 2>&1 | grep -c "signed SMB2 message"
```

On `fs1`, read the current setting, require signing, and restart `smbd`:

```bash on:fs1
testparm -sv 2>/dev/null | grep -i "server signing"
sed -i '/^\[global\]/a \    server signing = mandatory' /etc/samba/smb.conf
systemctl restart smbd
grep -n signing /etc/samba/smb.conf
testparm -s 2>/dev/null | grep -i signing
```

- `testparm -s` prints the settings without waiting for a keypress; `-v` adds every setting left at its
  default (testparm(1)).
- The `sed` line adds `server signing = mandatory` right after `[global]`.

Back on `ws1`, count again:

```bash on:ws1
smbclient -d 10 --use-kerberos=required //fs1.ad.harbor.test/projects -c ls 2>&1 | grep -c "signed SMB2 message"
```

### What happened

Before, the default:

```text
	server signing = default
```

and the count was `2`. Even with signing not required, two messages of the session were signed:
Microsoft notes that signing is also used as part of SMB 3.1.1's pre-authentication integrity (Overview
of SMB signing). The lab's check reads those two as the session setup. After the change:

```text
2:    server signing = mandatory
	server signing = required
```

<details class="deeper"><summary>Going deeper: mandatory and required</summary>

`testparm` prints `mandatory` back as `required`, and the count rose to `12`: every message of the
session, from the session setup through the tree connect and the listing, was signed. In this lab's
tests, `smbclient --client-protection=off`, a client asking for no protection, still listed the share.

</details>

<details class="deeper"><summary>On Windows</summary>

On Windows, signing is set by Group Policy, **Microsoft network server: Digitally sign communications
(always)**, and Windows 11 24H2 Pro, Enterprise and Education already require it on both ends by default
(Microsoft Learn, Control SMB signing behavior).

</details>

```quiz
question: "fs1 is back on server signing = default, and a Windows 11 24H2 Pro laptop opens the share. Is its session signed?"
choices:
  - text: "Yes: that Windows client requires signing itself, and one end requiring it is enough"
    correct: true
    why: "Microsoft lists Windows 11 24H2 Pro as requiring outbound and inbound signing, and a session is signed when either end requires it."
  - text: "No: the server decides, and fs1 doesn't require it"
    why: "Either end can require signing; the client's requirement is enough."
  - text: "Only the first two messages, as with smbclient"
    why: "smbclient on ws1 doesn't require signing by default; this Windows client does."
```

## Part 4 — Compare the runs, and name the protocol

### The idea

<details class="deeper"><summary>Going deeper: the Runs tab and a hand count</summary>

You counted by hand once each way. The Runs tab does the same measurement on demand, so you can pin one
run with signing required, switch the server back to its default, and see the two results side by side.
Each run also prints the SMB dialect the session used, which is Task 4's answer.

</details>

```show
title: "Two pinned runs: signing mandatory and default"
text: "Step through the two runs of the Runs tab, one with each value of the signing lever."
simplifies: "Each run is one ls of the projects share as alice; the run prints three lines."
scene:
  type: table
  from: "ad-domain-file-share Runs tab, test run: smbclient -d 10 on ws1, signing lever on fs1"
tables:
  "runs":
    columns: [server signing, dialect, listing, signed messages]
    rows: []
simulate:
  - caption: "Run 1, after Task 3, pinned: fs1 requires signing. alice sees plan.txt; 12 messages are signed."
    tables: {"runs": {set: [[mandatory, SMB3_11, plan.txt seen, "12"]]}}
    mark: {"runs": {mandatory: ok}}
  - caption: "The lever sets server signing back to the default and restarts smbd. Run 2: the same listing, the same dialect, 2 signed messages."
    tables: {"runs": {set: [[default, SMB3_11, plan.txt seen, "2"]]}}
    mark: {"runs": {default: warn}}
  - caption: "Outcome: the user sees no difference at all. Only the count shows that, on the default, nearly all of the session went unsigned."
```

**Explore in the Runs tab.** The Runs tab has one lever, **server signing on fs1** (Mandatory,
Default). Each run, on `ws1`, gets alice a ticket and lists the projects share once with `smbclient -d 10`,
then prints `dialect:`, `listing:` and `signed messages:`.

1. With the lever on **Mandatory**, where Task 3 left `fs1`, press **Run**, then **Pin** the result.
2. Set the lever to **Default**. It removes the `server signing = mandatory` line and restarts `smbd`.
3. Press **Run** again and compare.

In a test run of this lab, the two runs were:

```text
dialect: SMB3_11
listing: plan.txt seen
signed messages: 12
```

```text
dialect: SMB3_11
listing: plan.txt seen
signed messages: 2
```

<details class="deeper"><summary>Going deeper: why policy must require it</summary>

Nothing alice can see changed: same dialect, same file. That is why signing has to be required by
policy; nobody notices it missing. **Press Reset when you are done**: it puts `server signing = mandatory`
back, and Task 3's check needs it.

</details>

**Task 4.** On `ws1`, save one whole debug session to a file, and find the dialect alice's session
negotiated in it. The check reads the same file:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice
mkdir -p /root/answers
smbclient -d 10 --use-kerberos=required //fs1.ad.harbor.test/projects -c ls > /root/answers/smb-session.log 2>&1
grep "negotiated dialect" /root/answers/smb-session.log
```

- Only debug level 10 prints the dialect line; at the default level `smbclient` doesn't show it.
- `> FILE 2>&1` keeps both of `smbclient`'s output streams, the listing and the debug lines, in the file.
- The check looks in the file for the listing of `plan.txt` and a dialect that starts with `SMB3`.

### What happened

```text
 negotiated dialect[SMB3_11] against server[fs1.ad.harbor.test]
```

<details class="deeper"><summary>Going deeper: SMB 3.1.1</summary>

`SMB3_11` is SMB 3.1.1, which smb.conf(5) calls the Windows 10 SMB3 version; Samba's default `server max
protocol` is `SMB3`, which selects `SMB3_11` (smb.conf(5)). With `sign_algo_id=1` in the signing lines,
the session was signed with the algorithm that Microsoft SMB Protocol Versions 2 and 3 (MS-SMB2), the
protocol's specification, numbers 1, a code built on the Advanced Encryption Standard (AES): AES Cipher-based Message
Authentication Code (AES-CMAC) (Microsoft,
MS-SMB2 SMB2_SIGNING_CAPABILITIES).

</details>

```quiz
question: "The pinned runs show 12 signed messages with mandatory and 2 with the default. What did the 10 unsigned messages on the default expose?"
choices:
  - text: "They could have been changed on the way without either end noticing, including the listing alice was shown"
    correct: true
    why: "Only a signature lets the receiver detect a changed message (Microsoft Learn, Overview of SMB signing)."
  - text: "alice's password"
    why: "Kerberos sent no password to fs1; signing protects messages, not the sign-in secret."
  - text: "Nothing: the session setup was signed, so the session is safe"
    why: "Signing the setup proves who set up the session, not that later messages weren't changed."
```

## Part 5 — One UID for alice on every member

### The idea

Part 1 left alice with two numbers: 11107 on `fs1`, computed by the `rid` back end, and 1944801107 on
`srv1`, computed by SSSD from her SID. Each is right for its own machine, and wrong together: a folder
shared between the two over the Network File System (NFS), or a backup restored from one onto the other,
would belong to a stranger.

The fix is to keep the numbers in the directory itself. The domain was provisioned with `--use-rfc2307`, so
its schema has the attributes Request for Comments (RFC) 2307 defines for Unix accounts: `uidNumber` and
`gidNumber` (RFC 2307; Samba wiki, Setting up RFC2307 in AD). Then every member reads the same numbers,
instead of computing its own:

| Member | Reads them with |
|---|---|
| `srv1`, SSSD | `ldap_id_mapping = false`: take `uidNumber` and `gidNumber` from the directory (sssd-ad(5)) |
| `fs1`, winbind | `idmap config HARBOR : backend = ad` with `schema_mode = rfc2307` (idmap_ad(8)) |

Two costs come with it. Every user and group a member must see needs a number; one without stays
invisible there (idmap_ad(8)), so the administrator hands out the numbers. And files on disk keep the old
numbers: they must be given to their owners again.

```show
title: "alice's UID, before and after the directory holds it"
text: "Step through alice getting one UID: the attributes on dc1, then SSSD on srv1, then winbind on fs1."
simplifies: "Only alice and staff are shown; every user and group the members must see gets a number the same way."
scene:
  type: table
  from: "ad-domain-file-share, Samba 4.22.11 and sssd-ad 2.10.1: id on srv1, getent on fs1"
tables:
  "alice and staff":
    columns: [where, alice UID, staff GID]
    rows:
      - [directory, "(none)", "(none)"]
      - [srv1, "1944801107", "computed"]
      - [fs1, "11107", "computed"]
simulate:
  - caption: "Before: no numbers in the directory. SSSD and the rid back end each compute their own, from the SID."
    mark: {"alice and staff": {srv1: warn, fs1: warn}}
  - caption: "samba-tool user addunixattrs and group addunixattrs on dc1: alice gets uidNumber 10101, staff gidNumber 10001, Domain Users 10000."
    tables: {"alice and staff": {set: [[directory, "10101", "10001"]]}}
    mark: {"alice and staff": {directory: ok}}
  - caption: "srv1: ldap_id_mapping = false. SSSD's cache is removed, since it can't change an ID it holds, and SSSD reads the numbers."
    tables: {"alice and staff": {set: [[srv1, "10101", "10001"]]}}
    mark: {"alice and staff": {srv1: ok}}
  - caption: "fs1: the ad back end with schema_mode = rfc2307 for HARBOR. winbind reads the same numbers."
    tables: {"alice and staff": {set: [[fs1, "10101", "10001"]]}}
    mark: {"alice and staff": {fs1: ok}}
  - caption: "Outcome: one UID for alice everywhere. Folders made under the old numbers are given to their owners again."
```

**Predict.** After you switch `srv1`, what happens to alice's home folder, made under 1944801107?

**Task 5.** On `dc1`, give every group and user of the office a number. Domain Users, every user's
primary group, gets one too: the `ad` back end can't map a user whose primary group has no number
(idmap_ad(8)):

```bash on:dc1
for g in "Domain Users:10000" staff:10001 ops:10002 helpdesk:10003 contractors:10004; do
  samba-tool group addunixattrs "${g%:*}" "${g##*:}"
done
for u in alice:10101 bob:10102 carol:10103 dave:10104 erin:10105 grace:10106; do
  samba-tool user addunixattrs "${u%:*}" "${u##*:}" --gid-number=10000
done
samba-tool user show alice --attributes=uidNumber,gidNumber
```

- `group addunixattrs GROUP GID` sets `gidNumber`; `user addunixattrs USER UID --gid-number=GID` sets
  `uidNumber` and the primary group's `gidNumber` (samba-tool(8)).
- `"${g%:*}"` and `"${g##*:}"` split each `name:number` pair at the colon; the quotes keep
  `Domain Users` one word.

On `srv1`, turn ID mapping off. SSSD can't change an ID it already holds, so its cache goes too
(sssd-ldap(5), the section on ID mapping); then give the home folders back to their owners:

```bash on:srv1
sed -i 's/^ldap_id_mapping = true$/ldap_id_mapping = false/' /etc/sssd/sssd.conf
systemctl stop sssd
rm -f /var/lib/sss/db/* /var/lib/sss/mc/*
systemctl start sssd
id alice@ad.harbor.test
ls -ln /home
for h in /home/*@ad.harbor.test; do chown -R "${h#/home/}:" "$h"; done
ls -l /home
```

- `/var/lib/sss/db` holds SSSD's cache; `/var/lib/sss/mc` the fast in-memory copy the NSS client reads
  (sssd(8)).
- `ls -ln` prints numbers, not names: the folder still has the old UID, which no one has now.
- `chown -R "USER:" DIR` gives the folder and everything in it to the user and the user's primary group
  (chown(1)). `"${h#/home/}"` is the folder's name without `/home/`, which is the user's name.

### What happened

On `dc1`, one line per group and user, then alice:

```text
Modified Group 'Domain Users' successfully
Modified Group 'staff' successfully
…
Modified User 'alice' successfully
…
Modified User 'grace' successfully
dn: CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
uidNumber: 10101
gidNumber: 10000
```

On `srv1`, before and after the switch:

```text
uid=905201107(alice@ad.harbor.test) gid=905200513(domain users@ad.harbor.test) groups=905200513(domain users@ad.harbor.test),905201111(projects-rw@ad.harbor.test),905201103(staff@ad.harbor.test)
ldap_id_mapping = false
uid=10101(alice@ad.harbor.test) gid=10000(domain users@ad.harbor.test) groups=10000(domain users@ad.harbor.test),10001(staff@ad.harbor.test)
total 4
drwx------ 2 905201107 905200513 4096 Dec 25 22:47 alice@ad.harbor.test
total 4
drwx------ 2 alice@ad.harbor.test domain users@ad.harbor.test 4096 Dec 25 22:47 alice@ad.harbor.test
```

The computed number is different in this run, 905201107, because SSSD computes it from the domain's SID, and
each run of the lab provisions a new domain (sssd-ldap(5), the section on ID mapping). After the switch
alice is 10101, staff 10001. `projects-rw` is gone from her list: it has no `gidNumber`, so SSSD, now
reading numbers instead of computing them, can't give it one.

Her folder showed the old numbers, owned by nobody, until `chown` gave it back.

**Task 6.** On `fs1`, switch the `HARBOR` range to the `ad` back end, flush the caches, and give the
projects folder to `staff` again, whose number changed:

```bash on:fs1
sed -i 's/^\([[:space:]]*idmap config HARBOR : backend =\) rid$/\1 ad\n    idmap config HARBOR : schema_mode = rfc2307/' /etc/samba/smb.conf
testparm -s 2>/dev/null | grep idmap
net cache flush
systemctl restart winbind
getent passwd 'HARBOR\alice'
ls -ln /srv/projects
chgrp -R 'HARBOR\staff' /srv/projects
systemctl restart smbd
ls -ln /srv/projects
```

- `backend = ad` reads the numbers from the directory; `schema_mode = rfc2307` says they are in the RFC
  2307 attributes (idmap_ad(8)). The range, 10000-999999, stays: the numbers must fall inside it.
- `net cache flush` empties `net`'s and winbind's cache of IDs (net(8)); the restart starts winbind with
  the new back end.
- `chgrp -R` gives the folder and its files to the group by name, so they get staff's new number.

Then, on `ws1`, list the share as alice, as in Task 2:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice
kinit alice
smbclient --use-kerberos=required //fs1.ad.harbor.test/projects -c ls
```

### What happened

On `fs1`, the old `idmap` lines, what `testparm` reads after the change, alice, and the folder before
and after `chgrp`:

```text
9:    idmap config * : backend = tdb
10:    idmap config * : range = 3000-7999
11:    idmap config HARBOR : backend = rid
12:    idmap config HARBOR : range = 10000-999999
	idmap config harbor : range = 10000-999999
	idmap config harbor : schema_mode = rfc2307
	idmap config harbor : backend = ad
	idmap config * : range = 3000-7999
	idmap config * : backend = tdb
HARBOR\alice:*:10101:10000:Alice Harbor:/home/alice:/bin/bash
total 4
-rw-rw---- 1 0 11103 27 Dec 25 23:06 plan.txt
total 4
-rw-rw---- 1 0 10001 27 Dec 25 23:06 plan.txt
```

`testparm` writes the domain's name in lower case. alice is 10101 on `fs1` too, the same as on `srv1`.
`plan.txt` kept the group number the `rid` back end gave staff, 11103, until `chgrp` gave it staff's new
one, 10001. Then alice lists the share from `ws1` as before:

```text
  .                                   D        0  Fri Dec 25 23:06:09 2026
  ..                                  D        0  Fri Dec 25 23:06:09 2026
  plan.txt                            N       27  Fri Dec 25 23:06:09 2026

		120791536 blocks of size 1024. 58284740 blocks available
```

And `getent passwd 'HARBOR\henry'`, for a name with no number, prints nothing and exits with 2, "not
found" (getent(1)).

```quiz
question: "A new hire, henry, gets an account but no uidNumber. What does fs1 show for HARBOR\\henry, now that HARBOR uses the ad back end?"
choices:
  - text: "Nothing: getent finds no such user, because the ad back end maps only accounts that have a number"
    correct: true
    why: "idmap_ad(8) reads the numbers from the directory and computes none; the administrator hands them out."
  - text: "A number computed from his RID, as before"
    why: "That is the rid back end, which HARBOR no longer uses."
  - text: "A number from the * range, 3000-7999"
    why: "The * range is for domains no other idmap line covers; HARBOR has its own line."
```

## Summary

- A member file server provides no domain services. It serves shares, and winbind makes the domain's users
  and groups visible to Linux.
- You joined the server to the domain and let Linux ask winbind, so that a domain user became a Linux user
  there.
- Two checks stand between a user and a file: Samba's list of who may open the share, and the folder's own
  permissions. dave's ticket was valid, and he was still refused at the share.
- An SMB session is signed if either end requires it. A member's default doesn't require it, so you turned
  the requirement on, and every message of alice's session was then signed.
- Nothing a user sees changes when signing is off, which is why it has to be required by policy.
- Each member can compute Linux IDs its own way, and then the numbers disagree. You stored one number per
  user in the directory, and both Linux members now read the same one.
- Files on disk keep the old numbers after such a change, so they must be given to their owners again.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Domain member | a server that belongs to the domain and uses its services, but provides none | A member server, not a DC |
| winbind | the Samba service that talks to the DCs and gives Linux the domain's users and groups | A member server, not a DC |
| ID-mapping back end | the method that turns a SID into a Linux ID | From a SID to a Linux user ID |
| Valid users | the share setting that lets in only the users and groups it lists | Who may open a share |
| SMB signing | a signature on each message, made from the session key, that shows a change | SMB signing in SMB2 and SMB3 |
| Tree connect | the client's request to open the share itself | Part 2 — The projects share, for staff only |
| Dialect | the version of the SMB protocol that a session uses | Part 4 — Compare the runs, and name the protocol |
| Unix attributes (RFC 2307) | the user and group numbers stored in the directory for every member to read | Part 5 — One UID for alice on every member |

## Verify

```console
labctl check ad-domain-file-share
```

## Security lens

- **Require signing on every file server.** Threat: someone on the path changes SMB messages, or relays
  a sign-in to another server. Defense: `server signing = mandatory` on members; DCs require it by
  default (smb.conf(5); Microsoft Learn, Overview of SMB signing).
- **Kerberos, by name.** Reach shares by the server's DNS name. With an IP address or an alias, Windows
  falls back to NT LAN Manager (NTLM) authentication and a weaker session key (Microsoft Learn, Overview of SMB signing).
- **Two locks on a share.** `valid users` and the folder's own permissions both keep dave out. Keep both,
  so a mistake in one isn't an open door.
- **A member is not a DC.** `fs1` holds no domain passwords, only its own machine password. Keeping file
  serving off the DCs, as the Samba wiki advises, keeps the most valuable machines' attack surface small.
- **IDs that agree.** Use the same `[global]` idmap settings on every Samba member, or one user can own
  files under different numbers on different servers (Samba wiki, Setting up Samba as a Domain Member).

## Further consideration

1. Signing proves a message wasn't changed, but anyone on the path can still read it. smb.conf(5) has
   `server smb encrypt`. What would requiring it change for the projects share, and for older clients?
2. Part 5 gave every user a number by hand. What would you add to the office's account process, so a
   new hire's account never reaches the members without one?
3. `valid users` names a group. When a new contractor must see one folder only, would you add a share, a
   group, or both? Where would you record who owns that decision?
4. The check in Task 3 counts signed messages from the client's debug log. What would you look at on
   `fs1` itself to confirm that sessions are signed?

## Reference

- [Samba wiki: Setting up Samba as a Domain Member](https://wiki.samba.org/index.php/Setting_up_Samba_as_a_Domain_Member):
  `smbd` and `winbindd`, never `samba`, on a member; idmap ranges 3000-7999 and 10000-999999; `rid` and
  the templates; `net ads join`; `nsswitch.conf`; `getent`
- [Samba wiki: Setting up Samba as an Active Directory Domain Controller](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller):
  don't serve files from a DC when there are several
- [smb.conf(5), Samba 4.22](https://www.samba.org/samba/docs/4.22/man-html/smb.conf.5.html): `security =
  ads`, `workgroup`, `realm`, `kerberos method`, `template shell`, `template homedir`, `interfaces`,
  `bind interfaces only`, `path`, `valid users`, `read only`, `server signing`, `server max protocol`,
  `server smb encrypt`
- [idmap_ad(8)](https://www.samba.org/samba/docs/4.22/man-html/idmap_ad.8.html): `schema_mode = rfc2307`,
  accounts without numbers aren't mapped, the primary group
- [sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html) and
  [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html): `ldap_id_mapping`;
  the cache must be removed when IDs change
- [Samba wiki: Setting up RFC2307 in AD](https://wiki.samba.org/index.php/Setting_up_RFC2307_in_AD):
  `uidNumber`, `gidNumber`, Domain Users
- [RFC 2307: An Approach for Using LDAP as a Network Information Service](https://www.rfc-editor.org/rfc/rfc2307.html):
  `posixAccount`, `uidNumber`, `gidNumber`
- [chown(1)](https://manpages.debian.org/trixie/coreutils/chown.1.en.html): `USER:` sets the login group
- [idmap_rid(8)](https://www.samba.org/samba/docs/4.22/man-html/idmap_rid.8.html): the mapping formula,
  ranges, not the default back end
- [net(8)](https://www.samba.org/samba/docs/4.22/man-html/net.8.html): `ads join`, `ads testjoin`
- [wbinfo(1)](https://www.samba.org/samba/docs/4.22/man-html/wbinfo.1.html): `-u`
- [smbclient(1)](https://www.samba.org/samba/docs/4.22/man-html/smbclient.1.html): `--use-kerberos`,
  `-d`, `-c`, `--client-protection`
- [testparm(1)](https://www.samba.org/samba/docs/4.22/man-html/testparm.1.html): `-s`, `-v`
- [inode(7), Debian 13](https://manpages.debian.org/trixie/manpages/inode.7.en.html): the set-group-ID
  bit on a directory
- [Microsoft Learn: Overview of SMB signing](https://learn.microsoft.com/en-us/windows-server/storage/file-server/smb-signing-overview):
  what signing protects, signed if either end requires it, pre-authentication integrity, Kerberos and
  names rather than IP addresses
- [Microsoft Learn: Control SMB signing behavior](https://learn.microsoft.com/en-us/windows-server/storage/file-server/smb-signing):
  Windows 11 24H2 and Windows Server 2025 defaults
- [MS-SMB2: SMB2_SIGNING_CAPABILITIES](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-smb2/cb9b5d66-b6be-4d18-aa66-8784a871cc10):
  signing algorithm IDs
