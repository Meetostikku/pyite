# A Linux server in the domain

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD) and, in its Part 7, how
Linux machines become members of a domain. In this lab the first one does: `srv1`, Harbor's application
server, joins the domain, and the domain's people sign in to it.

**The problem it solves.** A Linux server has its own list of users, and the domain's people aren't on it.
Copying every account onto every server by hand is the work a domain exists to remove. Two things fix it.
Joining makes the server an account in the domain, a computer with its own password, and gives it a
keytab that holds the account's keys (adcli(8)). Then the System Security Services Daemon (SSSD) makes
the domain's users and groups into Linux users and groups, and checks their sign-ins with Kerberos, as it did
for a plain directory in `ldap-directory-sssd`.

**Where this lab fits.** This is the fourth lab of the `ad-domain` series, in the module "Active Directory on
Samba", after `ad-domain-users-ous`, whose users and groups it uses. Next, `ad-domain-second-dc` keeps `srv1`
working while the first domain controller (DC) is stopped, and `ad-domain-gpo` later moves its rule of who may log in into the
domain's Group Policy.

## Before you start

- `ad-domain-users-ous`: the users alice, bob, carol and dave, and the groups `staff`, `ops`, `helpdesk`
  and `contractors`, all in `OU=Staff`. dave is the one person not in `staff`. This lab starts with all
  of it in place.
- `ldap-directory-sssd`: the System Security Services Daemon (SSSD), which made directory users into
  Linux users there. Today it does the same with the domain, through its Active Directory (AD) provider.
- `krb-tickets-ssh`: a host principal and its keytab, and `gssapi-with-mic`, the way Secure Shell (SSH)
  accepts a Kerberos ticket. Today the domain makes srv1's principal for you.
- `ad-primer`, Part 7 ("Linux members through SSSD"), and `ad-reading-dns`, Part 4: how a member writes
  its own address record with a signed update.

## Scenario

Harbor's application server, `srv1`, runs Debian and knows nothing about the domain: `id alice` finds no
such user. Today you join it to `ad.harbor.test` with `adcli`, which gives `srv1` a computer account and a
keytab. Then SSSD's AD provider makes the domain's users and groups visible on `srv1`, and alice signs in
from `ws1` with her Kerberos ticket and no password.

Then only the group `staff` may log in: alice can, dave can't. Last, each user gets a home folder at the
first login, and the group `ops` gets `sudo`.

| Node | Role today |
|---|---|
| `srv1` | the Linux server that joins: `adcli`, SSSD and OpenSSH's `sshd` |
| `dc1` | the Domain Controller (DC): the Lightweight Directory Access Protocol (LDAP) directory, the Key Distribution Center (KDC) and the Domain Name System (DNS) for `ad.harbor.test` |
| `ws1` | alice's and dave's workstation for the test: `kinit` and `ssh` |
| `dc2`, `fs1` | a second DC and a file server, in the next labs |
| `ns1`, `sw1` | the outside name server and the office switch |

**Lab credentials** (lab-local test values): Administrator `Harbor-Admin-2026`; alice `Alice-2026`,
bob `Bob-2026`, dave `Dave-2026`.

`srv1` already uses `dc1` and `dc2` as its name servers, and its `/etc/krb5.conf` names the realm
`AD.HARBOR.TEST` and finds the KDCs through DNS (`dns_lookup_kdc = true`). Nothing else is set up.

> **What's real here.** adcli 0.9.2 and sssd-ad 2.10.1 from Debian 13's packages, against Samba 4.22.11
> as the DC. Windows clients aren't run in PYITE; a Windows computer joins with the same kind of computer
> account, made by Windows' own tools.

## Concepts for this lab

### What joining makes

A computer in an AD domain is an account, like a person: a computer object with a password, here
`CN=SRV1,CN=Computers,DC=ad,DC=harbor,DC=test` with the login name `SRV1$`. `adcli join` "creates a
computer account in the domain for the local machine, and sets up a keytab for the machine", by default
`/etc/krb5.keytab` (adcli(8)). The account carries **service principal names** (SPNs) such as
`host/srv1.ad.harbor.test`, and the keytab holds the account's keys. The keytab is srv1's password on disk.

<details class="deeper"><summary>Going deeper: adcli and SSSD</summary>

`adcli join` doesn't set up sign-in: "It does not configure an authentication service (such as sssd)"
(adcli(8)). That is the second half of today. On Windows, `Add-Computer` (or the System settings) makes
the same kind of account; its `-OUPath` picks the organizational unit (OU) (Microsoft Learn, Add-Computer).

</details>

### SSSD's AD provider

SSSD's **AD provider** reads the domain's users over LDAP and checks their sign-ins with Kerberos. These are
the lines you write today.

<details class="deeper"><summary>Going deeper: the AD provider</summary>

With `id_provider = ad`, SSSD uses its LDAP identity provider and its Kerberos authentication provider,
with defaults tuned for AD (sssd-ad(5)): the same two halves as `ldap-directory-sssd` and the
`id-kerberos` module, in one. The lines you write today:

</details>

| Line | Means (sssd-ad(5), sssd.conf(5)) |
|---|---|
| `services = nss, pam` | answer the Name Service Switch (NSS), for `id` and `getent`, and Pluggable Authentication Modules (PAM), for logins |
| `id_provider = ad`, `access_provider = ad` | users and groups from AD; the AD provider also decides who may log in |
| `ad_domain = ad.harbor.test`, `krb5_realm = AD.HARBOR.TEST` | the domain, in lower case as sssd-ad(5) asks, and its realm |
| `ldap_id_mapping = true` | compute each user's and group's Linux ID from its security identifier (SID) |
| `use_fully_qualified_names = true` | a domain user's name is `alice@ad.harbor.test`, never just `alice` |
| `fallback_homedir = /home/%u@%d`, `default_shell = /bin/bash` | a home directory and shell for users whose entry has none; `%u` login name, `%d` domain |
| `ad_gpo_access_control = permissive` | see below |
| `dyndns_update = true`, `dyndns_iface = eth1`, `dyndns_refresh_interval = 60` | write srv1's own address record in the domain's DNS, signed with Kerberos as `ad-reading-dns` Part 4 describes, from `eth1`'s address, and refresh it every 60 seconds |

`sssd.conf` must be a regular file owned by root and readable and writable only by root (sssd.conf(5)):
mode 600.

### ID mapping: a Linux ID from a SID

Linux needs a User Identifier (UID) and a Group Identifier (GID); AD has SIDs. With **ID mapping**, SSSD
computes one from the other (sssd-ad(5), section "ID mapping"):

1. It splits the range of IDs into **slices**, 10,000 of 200,000 IDs each by default.
2. It picks a slice for the domain from a hash of the domain's SID.
3. It adds the relative identifier (RID) of the user or group.

Every member with the same settings computes the same IDs, and `uidNumber` in AD is ignored (same section).

On `srv1`, alice's UID is `1944801107`: the domain's slice starts at `1944800000`, and her RID is `1107`,
the end of her SID in `ad-domain-users-ous`. Domain Users, RID 513, is GID `1944800513`.

The problem this solves: AD accounts don't have to carry Unix IDs. The man page says ID mapping lets SSSD
act as an AD client "without requiring administrators to extend user attributes" with Portable Operating
System Interface (POSIX) user and group IDs.

The cost is that the IDs come from the settings: changing the ID-mapping options "will cause user and group
IDs to change", and SSSD's database must then be removed ([sssd-ad(5), ID
mapping](https://manpages.debian.org/trixie/sssd-ad.5.en.html)).

### From a Kerberos principal to a login name

alice's ticket says `alice@AD.HARBOR.TEST`; her Linux name on `srv1` is `alice@ad.harbor.test`. When `sshd`
asks whether that principal may log in as that user, the Kerberos library must map one to the other. By
default it may just strip the realm, which gives `alice`, a user that doesn't exist on `srv1`. SSSD's
**localauth plugin** answers instead, from what SSSD read in AD (sssd_krb5_localauth_plugin(8)).

SSSD writes the plugin's settings into its own snippet directory; `krb5.conf` must include that directory
for the plugin to be used. Here, that is the line `includedir /var/lib/sss/pubconf/krb5.include.d/` at the
top of `/etc/krb5.conf` (krb5.conf(5), `includedir`).

### Who may log in: GPOs, and the simple provider

With `access_provider = ad`, SSSD checks that the account hasn't expired, and also applies the domain's
Group Policy Objects (GPOs) that say who may log on to this host; that GPO check is controlled by
`ad_gpo_access_control` (sssd-ad(5)):

| Value | Means (sssd-ad(5)) |
|---|---|
| `enforcing` (the default) | GPO rules are evaluated and enforced |
| `permissive` | GPO rules are evaluated but **not enforced**: SSSD writes a syslog message when a user would have been denied |
| `disabled` | GPO rules are neither evaluated nor enforced |

<details class="deeper"><summary>Going deeper: what permissive means</summary>

**This lab sets `permissive`.** In plain terms: whatever the domain's Group Policy says about logging on
to `srv1`, SSSD lets the user in anyway, and only writes to the log that it would have refused. In this
module's trial, `enforcing` stopped with "Unable to retrieve policy data" when SSSD read the domain's
policy files, so the lab doesn't depend on them. Its own access rule comes in Task 4, from the **simple**
provider, `access_provider = simple`, which allows or denies by user and group lists (sssd-simple(5)).

The man page itself explains what permissive is for: switching to enforcing can deny users "that were
previously allowed logon access", so permissive lets an administrator read the would-be refusals in the
system log first (sssd-ad(5)).
`ad_gpo_access_control` has an effect only while `access_provider = ad` (sssd-ad(5)), so after Task 4
GPOs play no part at all. On a real network, leave it at `enforcing`, or decide on purpose and write why.

</details>

## Part 1 — srv1 joins the domain

### The idea

`srv1` finds a DC the way every member does, through the Service records (SRV) of `ad-domain-dns`. `adcli info`
shows what it found, without changing anything. `adcli join`, signed in as Administrator, then creates
srv1's computer account on `dc1` and writes its keys on `srv1`. `adcli testjoin` proves the keys work:
it signs in to the domain as the machine, with the keytab alone.

```show
title: "What adcli join makes, on srv1 and on dc1"
text: "Step through srv1's state and its computer account as adcli finds the domain and joins."
simplifies: "The keytab's principals are shortened to two, and the SPNs to one; the Task shows them all."
scene:
  type: table
  from: "ad-domain-join-linux: adcli info, testjoin, klist -k on srv1; samba-tool computer show on dc1"
tables:
  "srv1":
    columns: [piece, state]
    rows:
      - ["id alice@ad.harbor.test", "no such user"]
      - [/etc/krb5.keytab, none]
  "dc1: CN=SRV1,CN=Computers":
    columns: [attribute, value]
    rows: []
simulate:
  - caption: "Before: srv1 finds dc1 in DNS, but has no account in the domain and no keys. Domain users don't exist on it."
    mark: {"srv1": {"id alice@ad.harbor.test": bad}}
  - caption: "adcli info asks the domain about itself: one DC so far, dc1, writable, and the KDC."
    tables: {"srv1": {set: [["adcli info", "one DC: dc1.ad.harbor.test"]]}}
  - caption: "adcli join, as Administrator: dc1 now has a computer object for srv1, with its DNS name and SPNs."
    tables: {"dc1: CN=SRV1,CN=Computers": {set: [[dNSHostName, srv1.ad.harbor.test], [servicePrincipalName, "host/srv1.ad.harbor.test"], [operatingSystem, unknown-linux-gnu]]}}
    mark: {"dc1: CN=SRV1,CN=Computers": {servicePrincipalName: ok}}
  - caption: "On srv1, the keys of SRV1$ and of its host principals go into the keytab, key version 2."
    tables: {"srv1": {set: [[/etc/krb5.keytab, "SRV1$, host/srv1 (kvno 2)"]]}}
    mark: {"srv1": {/etc/krb5.keytab: ok}}
  - caption: "Outcome: srv1 can prove who it is to the domain. Its users still don't exist on it: that is Part 2."
```

**Predict.** `adcli join` makes a computer account. In which container will it appear, given that you
don't name one?

**Task 1.** On `srv1`, see what is missing, and what the domain looks like from here:

```bash on:srv1
id alice@ad.harbor.test
host -t SRV _ldap._tcp.ad.harbor.test
adcli info ad.harbor.test
```

Then join, test the join, and read the keytab:

```bash on:srv1
adcli join --domain=ad.harbor.test -U administrator
adcli testjoin --domain=ad.harbor.test
klist -k /etc/krb5.keytab
```

- `adcli info DOMAIN`: show what adcli discovers about the domain; it changes nothing (adcli(8)).
- `adcli join --domain=ad.harbor.test`: create the computer account and the keytab. `-U administrator`
  signs in as that account to do it; adcli asks for its password, `Harbor-Admin-2026`. The lab's solution
  script uses `--stdin-password` to read it from a pipe instead (adcli(8)).
- `adcli testjoin`: sign in with the keytab's machine credentials, to check the join (adcli(8)).
- `klist -k FILE`: list the principals in a keytab rather than a ticket cache.

Then, on `dc1`, read the computer account:

```bash on:dc1
samba-tool computer show SRV1 --attributes=dNSHostName,servicePrincipalName,operatingSystem,distinguishedName
```

To see the lookups and the join's requests to `dc1`, open the viewer's timelines (DNS, LDAP and Kerberos).

### What happened

Before the join:

```text
id: ‘alice@ad.harbor.test’: no such user
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
```

```text
[domain]
domain-name = ad.harbor.test
domain-short = HARBOR
domain-forest = ad.harbor.test
domain-controller = dc1.ad.harbor.test
domain-controller-site = Default-First-Site-Name
domain-controller-flags = pdc gc ldap ds kdc timeserv closest writable good-timeserv full-secret
domain-controller-usable = yes
domain-controllers = dc1.ad.harbor.test
[computer]
computer-site = Default-First-Site-Name
```

<details class="deeper"><summary>Going deeper: what adcli info read</summary>

DNS already gives `srv1` one DC, `dc1`, on LDAP port 389. adcli asked it about the domain: its short
name `HARBOR`, one DC so far, and what `dc1` does, the KDC and a writable directory among them. After
the join (`klist -k` trimmed to its first entries):

</details>

```text
Sucessfully validated join to domain ad.harbor.test
Keytab name: FILE:/etc/krb5.keytab
KVNO Principal
---- --------------------------------------------------------------------------
   2 SRV1$@AD.HARBOR.TEST
   2 SRV1$@AD.HARBOR.TEST
   2 SRV1$@AD.HARBOR.TEST
   2 host/SRV1@AD.HARBOR.TEST
   2 host/SRV1@AD.HARBOR.TEST
   2 host/SRV1@AD.HARBOR.TEST
   2 host/srv1.ad.harbor.test@AD.HARBOR.TEST
   2 host/srv1.ad.harbor.test@AD.HARBOR.TEST
   2 host/srv1.ad.harbor.test@AD.HARBOR.TEST
…
```

<details class="deeper"><summary>Going deeper: the keytab's principals</summary>

`testjoin` signed in as the machine (the spelling of "Sucessfully" is adcli's own). Each principal has
three entries, all key version 2; `klist -k -e` would add each key's encryption type. `SRV1$` is the
account's own name; `host/srv1.ad.harbor.test` is the one `ws1` will ask a ticket for in Part 3. On `dc1`:

</details>

```text
dn: CN=SRV1,CN=Computers,DC=ad,DC=harbor,DC=test
operatingSystem: unknown-linux-gnu
dNSHostName: srv1.ad.harbor.test
servicePrincipalName: host/SRV1
servicePrincipalName: host/srv1.ad.harbor.test
servicePrincipalName: RestrictedKrbHost/SRV1
servicePrincipalName: RestrictedKrbHost/srv1.ad.harbor.test
distinguishedName: CN=SRV1,CN=Computers,DC=ad,DC=harbor,DC=test
```

With no OU given, the account went to `CN=Computers`, adcli's "default location" (adcli(8), `--domain-ou`).

```quiz
question: "Someone copies srv1's /etc/krb5.keytab. What can they do with it?"
choices:
  - text: "Sign in to the domain as SRV1$, and open tickets meant for host/srv1"
    correct: true
    why: "The keytab holds the keys made from the computer account's password; testjoin itself signs in with nothing else. Keep it readable by root only."
  - text: "Nothing, because the keys are only valid on srv1's IP address"
    why: "Kerberos keys aren't tied to an address; whoever holds them is srv1, as far as the KDC knows."
  - text: "Read every user's password from it"
    why: "It holds srv1's own keys, not users'. That is still enough to pose as srv1."
```

## Part 2 — SSSD brings the domain's users to srv1

### The idea

A joined `srv1` still can't answer `id alice@ad.harbor.test`: nothing on it asks the domain. You write
`sssd.conf` with the AD provider and start SSSD. SSSD signs in to `dc1` with srv1's keytab, reads alice
and her groups from `dc1` over LDAP, and computes her Linux IDs from her SID. Along the way it also registers
`srv1`'s own address in the domain's DNS, the signed update of `ad-reading-dns`, Part 4.

```show
title: "alice on srv1, through SSSD"
text: "Step through what srv1 shows about alice once SSSD's AD provider runs."
simplifies: "id's one output line is wrapped in two; only id, getent and one DNS lookup are shown."
scene:
  type: terminal
  host: "root@srv1"
  prompt: "#"
  from: "ad-domain-join-linux, srv1, sssd-ad 2.10.1 on Debian 13, Samba 4.22.11 on dc1"
simulate:
  - caption: "id asks NSS, and NSS asks SSSD. alice exists now, by her full name, with her groups from AD."
    run:
      cmd: "id alice@ad.harbor.test"
      out: |
        uid=1944801107(alice@ad.harbor.test) gid=1944800513(domain users@ad.harbor.test)
        groups=1944800513(domain users@ad.harbor.test),1944801103(staff@ad.harbor.test)
      hl: {"staff@ad.harbor.test": ok}
  - caption: "1944801107 is stored nowhere: it is the domain's slice, 1944800000, plus alice's RID, 1107."
    run: {hl: {"uid=1944801107": info}}
  - caption: "Domain Users has RID 513 in every domain, so its GID ends in 513."
    run: {hl: {"gid=1944800513": info}}
  - caption: "getent gives the whole passwd line. AD has no Unix home or shell for alice, so SSSD filled them in from fallback_homedir and default_shell."
    run:
      cmd: "getent passwd alice@ad.harbor.test"
      out: |
        alice@ad.harbor.test:*:1944801107:1944800513:Alice Harbor:/home/alice@ad.harbor.test:/bin/bash
      hl: {"/home/alice@ad.harbor.test": ok}
  - caption: "SSSD also wrote srv1's A record in the domain's DNS, with a GSS-TSIG signed update. dc1 now answers for srv1."
    run:
      cmd: "host srv1.ad.harbor.test 10.40.0.11"
      out: |
        srv1.ad.harbor.test has address 10.40.0.21
      hl: {"10.40.0.21": ok}
```

**Predict.** alice's SID ends in 1107. Will her UID on `srv1` be 1107, or a larger number, and would
another member with the same `sssd.conf` give her the same one?

**Task 2.** On `srv1`, write the SSSD configuration, keep it for root alone, let Kerberos use SSSD's
localauth plugin, and start SSSD:

```bash on:srv1
cat > /etc/sssd/sssd.conf <<'CONF'
[sssd]
domains = ad.harbor.test
services = nss, pam

[domain/ad.harbor.test]
id_provider = ad
access_provider = ad
ad_domain = ad.harbor.test
krb5_realm = AD.HARBOR.TEST
ldap_id_mapping = true
use_fully_qualified_names = true
fallback_homedir = /home/%u@%d
default_shell = /bin/bash
ad_gpo_access_control = permissive
dyndns_update = true
dyndns_iface = eth1
dyndns_refresh_interval = 60
CONF
chmod 600 /etc/sssd/sssd.conf
sed -i '1i includedir /var/lib/sss/pubconf/krb5.include.d/' /etc/krb5.conf
systemctl enable --now sssd
systemctl restart sssd
```

- `[sssd]` lists the domains SSSD serves and the services it answers; `[domain/ad.harbor.test]` is
  that domain's settings, line by line in the Concepts table (sssd.conf(5), sssd-ad(5)).
- `chmod 600`: owner read and write only, as sssd.conf(5) requires.
- `sed -i '1i …'` inserts the `includedir` line at the top of `/etc/krb5.conf`, so the Kerberos library
  reads SSSD's snippet, which turns on the localauth plugin (sssd_krb5_localauth_plugin(8)). Part 3 needs it.
- `systemctl enable --now` starts SSSD now and at every boot; the `restart` makes sure it reads the new file.

SSSD needs a few seconds to go online. Then read alice back:

```bash on:srv1
cat /etc/sssd/sssd.conf
sssctl domain-status ad.harbor.test
id alice@ad.harbor.test
getent passwd alice@ad.harbor.test
host srv1.ad.harbor.test 10.40.0.11
```

- `id` reads through NSS, which asks SSSD; `getent passwd` prints the whole passwd entry.
- `host srv1.ad.harbor.test 10.40.0.11` asks `dc1` directly. SSSD sends the update after it goes online;
  in this module's trial, the first one arrived about 150 to 190 seconds after SSSD started, so if `dc1`
  has no answer yet, wait and ask again.

### What happened

`sssctl domain-status` printed:

```text
InfoPipe operation failed. Check that SSSD is running and the InfoPipe responder is enabled. Make sure 'ifp' is listed in the 'services' option in sssd.conf.Unable to get online status
```

`sssctl` asks SSSD through its InfoPipe responder, `ifp`, and this `sssd.conf` starts only `nss` and
`pam` (sssd.conf(5), `services`). The message says so itself; SSSD is running. The rest is the terminal
in the card above:

```text
uid=1944801107(alice@ad.harbor.test) gid=1944800513(domain users@ad.harbor.test) groups=1944800513(domain users@ad.harbor.test),1944801103(staff@ad.harbor.test)
alice@ad.harbor.test:*:1944801107:1944800513:Alice Harbor:/home/alice@ad.harbor.test:/bin/bash
Using domain server:
Name: 10.40.0.11
Address: 10.40.0.11#53
Aliases: 

srv1.ad.harbor.test has address 10.40.0.21
```

Groups come with their full names too, `staff@ad.harbor.test`, so a rule on `srv1` names the domain's
`staff`, never a local group of the same name. The `*` in the password field: the password stays in AD.

```quiz
question: "A second Linux server joins with the same sssd.conf. What UID will alice have there?"
choices:
  - text: "1944801107, the same: the slice comes from a hash of the domain's SID, and the RID is alice's"
    correct: true
    why: "sssd-ad(5) picks the slice from the domain SID's hash, so members with the same settings agree, and files on shared storage keep their owner."
  - text: "Whatever number is free on that server"
    why: "That is how local users get UIDs. With ID mapping, the number is computed from the SID."
  - text: "1107, the RID alone"
    why: "The RID is added to the start of the domain's slice, well above local UIDs."
```

## Part 3 — alice signs in with her ticket

### The idea

alice has a ticket-granting ticket (TGT) on `ws1`. When she connects, `ssh` asks `dc1`'s KDC for a ticket
for `host/srv1.ad.harbor.test`, and shows it to `srv1` inside `gssapi-with-mic` (`krb-tickets-ssh`). `sshd`
opens it with the key in srv1's keytab, from Part 1. Then the localauth plugin maps `alice@AD.HARBOR.TEST`
to `alice@ad.harbor.test`, SSSD's PAM part decides she may log in, and she is in. Only `sshd`'s setting for
the Generic Security Service Application Program Interface (GSSAPI) is missing: it is off by default
(sshd_config(5)).

```show
title: "ssh from ws1 to srv1 with alice's ticket"
text: "Step through alice's sign-in: the service ticket from dc1, then the sign-in on srv1."
simplifies: "Pre-authentication and the SSH key exchange are left out; gssapi-with-mic's four message types are drawn as one exchange."
scene:
  type: ladder
  from: "ad-domain-join-linux: ssh -v and klist on ws1; RFC 4462 §3; sssd-ad 2.10.1 on srv1"
  parties: [{ws1: "ws1 (alice)"}, {dc1: "dc1 (KDC)"}, {srv1: "srv1 (sshd, SSSD)"}]
simulate:
  - caption: "kinit alice: her TGT for krbtgt/AD.HARBOR.TEST, from dc1's KDC."
    send: [{from: ws1, to: dc1, label: "AS-REQ alice"}, {from: dc1, to: ws1, label: "AS-REP: TGT"}]
  - caption: "srv1 offers gssapi-with-mic among its methods. ssh asks the KDC for a ticket to srv1's host principal."
    send: [{from: ws1, to: dc1, label: "TGS-REQ host/srv1.ad.harbor.test"},
           {from: dc1, to: ws1, label: "TGS-REP",
            pdu: {proto: "Kerberos TGS-REP", ticket: "host/srv1.ad.harbor.test@AD.HARBOR.TEST", "sealed with": "srv1's key, kvno 2"}, tag: [ticket]}]
  - caption: "ssh sends the ticket in a GSS-API token, then a MIC that ties it to this SSH session."
    send: [{from: ws1, to: srv1, label: "GSSAPI token (AP-REQ) + MIC"}]
  - caption: "sshd opens the ticket with the key in /etc/krb5.keytab. The localauth plugin maps alice@AD.HARBOR.TEST to the login alice@ad.harbor.test."
    mark: {srv1: "kuserok: alice"}
  - caption: "PAM asks SSSD whether alice may log in. With access_provider = ad and GPOs permissive, nothing refuses her."
    send: [{from: srv1, to: ws1, label: "authenticated (gssapi-with-mic)"}]
    mark: {ws1: "uid=1944801107"}
  - caption: "Outcome: no password at srv1. Her name on srv1 carries the domain, so the SSH user name does too."
```

**Predict.** alice's SSH user name on `srv1` is `alice@ad.harbor.test`, and the host is
`srv1.ad.harbor.test`. How do you write that in one `ssh` command, with two `@` signs?

**Task 3.** On `srv1`, turn on GSSAPI sign-in in `sshd`, in a file of its own:

```bash on:srv1
printf 'GSSAPIAuthentication yes\n' > /etc/ssh/sshd_config.d/gssapi.conf
systemctl restart ssh
```

- `GSSAPIAuthentication yes`: allow user sign-in with GSSAPI; the default is no (sshd_config(5)).
  Debian's `sshd_config` reads files from `/etc/ssh/sshd_config.d/`, so the change stays apart from
  Debian's own file.
- `ssh` is Debian's name for the `sshd` service.

Then, on `ws1`, get alice's TGT into a cache of its own, and sign in to `srv1` (`-n` stops `ssh` reading the rest of the block):

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/c-a
kinit alice
ssh -n -v -o GSSAPIAuthentication=yes alice@ad.harbor.test@srv1.ad.harbor.test "id; hostname" 2>&1 | grep -E "Authenticated|gssapi|uid=|srv1$"
klist
```

- `KRB5CCNAME=FILE:/tmp/c-a`: use this file as the ticket cache, so root's own cache on `ws1` stays
  as it is; `KRB5CCNAME` comes first when the library picks a cache (Massachusetts Institute of Technology (MIT) Kerberos docs, Credential cache).
- `kinit alice` asks for `Alice-2026`.
- `-o GSSAPIAuthentication=yes`: the client side of the same setting, off by default in `ssh` too
  (ssh_config(5)).
- `alice@ad.harbor.test@srv1.ad.harbor.test`: the user name `alice@ad.harbor.test`, then `@`, then the
  host `srv1.ad.harbor.test`; the lab's own check signs in this way. Use the full host name: it is what
  the service principal is built from (`krb-tickets-ssh`).
- `-v ... | grep` keeps only the lines that show the method used.
- Accept `srv1`'s host key when asked (`yes`).

The Kerberos timeline in the viewer shows the ticket-granting service (TGS) exchange for `host/srv1.ad.harbor.test`.

### What happened

```text
Password for alice@AD.HARBOR.TEST: 
Warning: Your password will expire in 41 days on Thu Feb  4 03:51:22 2027
debug1: Authentications that can continue: publickey,gssapi-keyex,gssapi-with-mic,password
debug1: Next authentication method: gssapi-with-mic
Authenticated to srv1.ad.harbor.test ([10.40.0.21]:22) using "gssapi-with-mic".
uid=1944801107(alice@ad.harbor.test) gid=1944800513(domain users@ad.harbor.test) groups=1944800513(domain users@ad.harbor.test),1944801103(staff@ad.harbor.test)
srv1
```

The expiry warning comes from the domain's maximum password age, 42 days, read in `ad-domain-users-ous`.
`srv1` offered `gssapi-with-mic`, `ssh` used it, and no password was asked. Then `klist`:

```text
Ticket cache: FILE:/tmp/c-a
Default principal: alice@AD.HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 03:53:21  12/24/26 13:53:21  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
	renew until 12/25/26 03:53:21
12/24/26 03:53:21  12/24/26 13:53:21  host/srv1.ad.harbor.test@
	renew until 12/25/26 03:53:21
	Ticket server: host/srv1.ad.harbor.test@AD.HARBOR.TEST
```

<details class="deeper"><summary>Going deeper: the two tickets</summary>

alice's TGT, and the service ticket `ssh` got for `srv1`. The cache lists it under the name `ssh` asked
for, which has no realm, and on the next line the server it was really issued for, in `AD.HARBOR.TEST`.

</details>

```quiz
question: "Without the includedir line in srv1's krb5.conf, what would go wrong when alice signs in?"
choices:
  - text: "The ticket is valid, but the Kerberos library could map alice@AD.HARBOR.TEST to the local name alice, which doesn't match alice@ad.harbor.test"
    correct: true
    why: "By default libkrb5 may just strip the realm (sssd_krb5_localauth_plugin(8)); the plugin maps the principal to SSSD's fully qualified name."
  - text: "dc1 would refuse to issue the ticket"
    why: "The KDC doesn't know srv1's krb5.conf; the ticket is issued either way."
  - text: "SSSD couldn't find alice"
    why: "id alice@ad.harbor.test worked in Part 2 without the plugin; it is the principal-to-name step that needs it."
```

## Part 4 — Only staff may log in

### The idea

Right now, with GPOs permissive, nothing on `srv1` chooses which domain users may log in, beyond the AD
provider's check that the account hasn't expired. Harbor wants `srv1` for staff only. The **simple**
access provider does it with a list: `simple_allow_groups = staff@ad.harbor.test`. Once an allow list is
given, everyone not on it is denied (sssd-simple(5)). dave, in `contractors` only, still gets a ticket
and `sshd` still accepts it; it is PAM's account step, asking SSSD, that says no.

```show
title: "Who gets in, after Task 4"
text: "Step through alice's and dave's sign-ins with the simple access provider."
simplifies: "Only the two checks srv1 makes are shown: the Kerberos part in sshd, and PAM's account part in SSSD."
scene:
  type: table
  from: "ad-domain-join-linux: ssh from ws1; journalctl -u ssh on srv1; sssd-simple(5)"
tables:
  "srv1, access_provider = simple":
    columns: [user, groups, "ticket (sshd)", "account (pam_sss)", result]
    rows:
      - [alice, "staff", "", "", ""]
      - [dave, "contractors", "", "", ""]
simulate:
  - caption: "The rule: simple_allow_groups = staff@ad.harbor.test. An allow list means everyone else is denied."
  - caption: "alice: her ticket is good, and she is in staff. She is in."
    tables: {"srv1, access_provider = simple": {set: [[alice, staff, accepted, allowed, "logged in"]]}}
    mark: {"srv1, access_provider = simple": {alice: ok}}
  - caption: "dave: sshd accepts his ticket and maps it to dave@ad.harbor.test (krb5_kuserok)."
    tables: {"srv1, access_provider = simple": {set: [[dave, contractors, accepted, "", ""]]}}
  - caption: "Then pam_sss asks SSSD's access provider. dave isn't in staff: Permission denied, and sshd closes the connection."
    tables: {"srv1, access_provider = simple": {set: [[dave, contractors, accepted, "denied (6)", "connection closed"]]}}
    mark: {"srv1, access_provider = simple": {dave: bad}}
  - caption: "Outcome: authentication says who you are; access control says whether you may log in here. They are separate steps."
```

**Predict.** dave has a valid ticket for `host/srv1`. Will `srv1` refuse him when it reads the ticket,
or later?

**Task 4.** On `srv1`, replace the AD access provider with the simple one, allowing `staff`, and restart
SSSD:

```bash on:srv1
sed -i 's/^access_provider = ad$/access_provider = simple\nsimple_allow_groups = staff@ad.harbor.test/' /etc/sssd/sssd.conf
systemctl restart sssd
grep -E "access_provider|simple_allow" /etc/sssd/sssd.conf
```

- `access_provider = simple`: decide logins from allow and deny lists (sssd-simple(5)).
- `simple_allow_groups = staff@ad.harbor.test`: the groups allowed, by their full names, since
  `use_fully_qualified_names` is on; only groups in this SSSD domain count (sssd-simple(5)).
- With `access_provider = simple`, `ad_gpo_access_control` no longer does anything (sssd-ad(5)).

Wait a few seconds for SSSD to go online again. Then, on `ws1`, try dave, with his own cache:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/c-d
kinit dave
ssh -n -o GSSAPIAuthentication=yes dave@ad.harbor.test@srv1.ad.harbor.test id 2>&1 | tail -2
```

`kinit dave` asks for `Dave-2026`. Repeat Task 3's `ssh` as alice: she still gets in. Then, on `srv1`,
read what `sshd` logged about dave:

```bash on:srv1
journalctl -u ssh --no-pager | grep -i dave | tail -3
```

### What happened

```text
access_provider = simple
simple_allow_groups = staff@ad.harbor.test
```

dave, on `ws1`:

```text
Password for dave@AD.HARBOR.TEST: 
Warning: Your password will expire in 41 days on Thu Feb  4 03:51:23 2027
Warning: Permanently added 'srv1.ad.harbor.test' (ED25519) to the list of known hosts.
Connection closed by 10.40.0.21 port 22
```

The capture run used a throwaway known-hosts file, hence the `Permanently added` line. dave got his
ticket; `srv1` just closed the connection. Its log says why:

```text
Dec 24 03:53:22 srv1 sshd-session[635]: Authorized to dave@ad.harbor.test, krb5 principal dave@AD.HARBOR.TEST (krb5_kuserok)
Dec 24 03:53:22 srv1 sshd-session[635]: pam_sss(sshd:account): Access denied for user dave@ad.harbor.test: 6 (Permission denied)
Dec 24 03:53:22 srv1 sshd-session[635]: fatal: Access denied for user dave@ad.harbor.test by PAM account configuration [preauth]
```

<details class="deeper"><summary>Going deeper: the two lines</summary>

The first line is the Kerberos step: the principal maps to `dave@ad.harbor.test`, so the ticket is fine.
The second is PAM's account step (`sshd:account`), where `pam_sss` asked SSSD and SSSD said no. The
client is told nothing more than that the connection closed: the reason stays in the server's log.

</details>

```quiz
question: "Harbor hires a new office worker and adds her to staff in AD. What must change on srv1 before she can log in?"
choices:
  - text: "Nothing: srv1 allows the group, and SSSD reads her membership from AD"
    correct: true
    why: "The allow list names a group, so access follows membership; SSSD resolves the user's groups before the check (sssd-simple(5))."
  - text: "Add her name to simple_allow_users"
    why: "That works, but it is the list you avoid: rules by group follow people's jobs without editing every server."
  - text: "Create a local account for her on srv1"
    why: "With SSSD, domain users need no local account; that is the point of the join."
```

## Part 5 — A home folder, and sudo for ops

### The idea

Two things every Linux member needs in its first week are a home folder for each user and admin rights for a
few.

**A home folder:** SSSD tells `sshd` that alice's home is `/home/alice@ad.harbor.test`
(`fallback_homedir = /home/%u@%d`), but nothing makes the folder. The PAM module `pam_mkhomedir` does: in
the session stack, it makes the user's home folder when a session begins, if the folder doesn't exist yet
(pam_mkhomedir(8)). This lab's image has it on for every node, in `/etc/pam.d/common-session`, which
`sshd`'s PAM stack includes.

**Admin rights:** `sudo` reads its rules from `/etc/sudoers` and the files in `/etc/sudoers.d`, and a rule
can name a group with `%` (sudoers(5)). The group's name is the one Linux sees, so with
`use_fully_qualified_names` it is `ops@ad.harbor.test`: the domain decides who is in `ops`, and `srv1`
decides what `ops` may do.

```show
title: "bob logs in to srv1, then runs sudo"
text: "Step through a domain user's first session on srv1: the home folder PAM makes, and the sudo rule that reaches him through his group."
simplifies: "The PAM stacks are shown as one step each; SSSD answers the group question from its cache once bob is known."
scene:
  type: ladder
  from: "ad-domain-join-linux, srv1: /etc/pam.d/common-session, /etc/sudoers.d/ops-admins, sudo -l -U"
  parties: [{ws1: "ws1 (ssh)"}, {sshd: "srv1: sshd and PAM"}, {sssd: "srv1: SSSD"}, {sudo: "srv1: sudo"}]
simulate:
  - caption: "A ticket sign-in to srv1: sshd accepts it, and PAM's account step asks SSSD whether the user may log in."
    send: [{from: ws1, to: sshd, label: "GSSAPI sign-in"}, {from: sshd, to: sssd, label: "may log in?"}]
  - caption: "PAM's session step runs pam_mkhomedir: the home folder SSSD names doesn't exist, so it is made from /etc/skel, owned by the user."
    mark: {sshd: {text: "home folder made", tone: ok}}
  - caption: "Later, bob runs sudo. sudo reads its rules: %ops@ad.harbor.test may run everything."
    send: [{from: ws1, to: sudo, label: "sudo -i"}]
  - caption: "sudo asks the system which groups bob is in; SSSD answers from the domain: staff and ops."
    send: [{from: sudo, to: sssd, label: "groups of bob@ad.harbor.test?"}, {from: sssd, to: sudo, label: "staff, ops"}]
    mark: {sudo: {text: "rule matches", tone: ok}}
  - caption: "Outcome: who is in ops is the domain's decision; what ops may do on srv1 is srv1's own file."
```

**Predict.** alice has signed in to `srv1` in Tasks 3 and 4. Does her home folder exist already?

**Task 5.** On `srv1`, look at the session stack and the home folders, then give `ops` its sudo rule.
`visudo -cf` checks the file before it goes in, so a typing error can't lock sudo for everyone:

```bash on:srv1
grep mkhomedir /etc/pam.d/common-session
ls -ld /home/*
printf '%s\n' '%ops@ad.harbor.test ALL=(ALL:ALL) ALL' > /tmp/ops-admins
visudo -cf /tmp/ops-admins
install -m 0440 /tmp/ops-admins /etc/sudoers.d/ops-admins
sudo -l -U bob@ad.harbor.test
sudo -l -U alice@ad.harbor.test
```

- `%ops@ad.harbor.test ALL=(ALL:ALL) ALL`: members of the group, on any host, as any user and group,
  may run any command (sudoers(5)). sudo asks for the user's own password, which SSSD checks with the KDC.
- `visudo -cf FILE` checks the syntax of one file and changes nothing (visudo(8)).
- `install -m 0440` copies it in place, readable by root and group root only, as sudo expects its files.
- `sudo -l -U USER` lists what another user may run; only root may ask about someone else (sudo(8)).

If `ls` showed no folder for alice, sign her in once from `ws1`, and look again:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice-t5
kinit alice
ssh -n -o GSSAPIAuthentication=yes alice@ad.harbor.test@srv1.ad.harbor.test 'pwd; ls -la'
```

### What happened

```text
session	optional			pam_mkhomedir.so 
drwx------ 2 alice@ad.harbor.test domain users@ad.harbor.test 4096 Dec 25 22:47 /home/alice@ad.harbor.test
/tmp/ops-admins: parsed OK
Matching Defaults entries for bob@ad.harbor.test on srv1:
    env_reset, mail_badpass, secure_path=/usr/local/sbin\:/usr/local/bin\:/usr/sbin\:/usr/bin\:/sbin\:/bin, use_pty

User bob@ad.harbor.test may run the following commands on srv1:
    (ALL : ALL) ALL
User alice@ad.harbor.test is not allowed to run sudo on srv1.
```

`pam_mkhomedir` is in the session stack, and alice's folder exists already: her first sign-in in Task 3 made
it, owned by her and her primary group, Domain Users, with mode `drwx------`, so only she can open it.

bob, in `ops`, may run any command as any user; alice, not in `ops`, may run none. Her own session lands in
the folder, with the files copied from `/etc/skel`:

```text
/home/alice@ad.harbor.test
total 20
drwx------ 2 alice@ad.harbor.test domain users@ad.harbor.test 4096 Dec 25 22:47 .
drwxr-xr-x 1 root                 root                        4096 Dec 25 22:47 ..
-rw-r--r-- 1 alice@ad.harbor.test domain users@ad.harbor.test  220 Dec 25 22:47 .bash_logout
-rw-r--r-- 1 alice@ad.harbor.test domain users@ad.harbor.test 3526 Dec 25 22:47 .bashrc
-rw-r--r-- 1 alice@ad.harbor.test domain users@ad.harbor.test  807 Dec 25 22:47 .profile
```

```quiz
question: "bob moves from ops to the help desk, and an administrator removes him from ops in the domain. What does srv1 need?"
choices:
  - text: "Nothing in sudoers: once SSSD sees the new membership, the %ops rule no longer matches bob"
    correct: true
    why: "The rule names the group, not bob; the groups come from SSSD (sudoers(5), sssd-ad(5)). SSSD may answer from its cache until the entry expires."
  - text: "Remove bob's line from /etc/sudoers.d"
    why: "There is no line for bob: the rule is for the group."
  - text: "Join srv1 to the domain again"
    why: "The join is about srv1's own account, not about bob's groups."
```

## Summary

- A computer in the domain is an account with a password. You joined the server, which made its computer
  account in the directory and wrote its keys to a keytab on disk.
- Joining doesn't set up sign-in. SSSD, with its AD provider, reads users and groups over LDAP and checks
  passwords with Kerberos.
- SSSD computes a Linux ID from a user's SID, so every member with the same settings gives the same user the
  same ID.
- alice signed in over SSH with a ticket and no password. The localauth plugin matched her Kerberos
  principal to her full domain user name.
- A valid ticket isn't permission to log in. dave's ticket was accepted, and the access check after it
  refused him because he isn't in the staff group.
- The domain decides who is in a group, and the server decides what that group may do there, as with the
  sudo rule for ops.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Computer account | the domain's account for a machine, with a password of its own | What joining makes |
| Service principal name (SPN) | the name under which a service on the machine is asked for in Kerberos | What joining makes |
| Keytab | the file that holds the computer account's keys; in effect, the server's password on disk | What joining makes |
| AD provider | the part of SSSD that uses AD for identity over LDAP and for sign-in with Kerberos | SSSD's AD provider |
| ID mapping | computing a Linux user or group ID from a SID | ID mapping: a Linux ID from a SID |
| Localauth plugin | SSSD's answer to which Linux user a Kerberos principal may log in as | From a Kerberos principal to a login name |
| Access provider | the part of SSSD that decides who may log in | Who may log in: GPOs, and the simple provider |
| Permissive mode | GPO rules are evaluated, and a refusal is only logged | Who may log in: GPOs, and the simple provider |

## Verify

```console
labctl check ad-domain-join-linux
```

## Security lens

- **The keytab is srv1's password.** Whoever reads `/etc/krb5.keytab` can sign in as `SRV1$` and accept
  tickets meant for `srv1`. Keep it readable by root only, as `krb-tickets-ssh` did. SSSD renews the
  machine account's password when it is older than 30 days by default (sssd-ad(5),
  `ad_maximum_machine_account_password_age`), so a copied keytab doesn't stay valid forever.
- **`sssd.conf` for root alone.** SSSD requires it (sssd.conf(5)); it decides who may log in.
- **GPO access control: know what permissive means.** **Threat:** a server where the domain's logon
  policy is silently not applied. **Defense:** leave `ad_gpo_access_control` at its default, `enforcing`,
  on real servers; use `permissive` only to read the log before switching, as sssd-ad(5) describes it.
- **Allow by group, deny by default.** An allow list denies everyone else (sssd-simple(5)). Name groups,
  not people. Note that the AD access provider's own checks, account expiry and GPOs, apply only while
  `access_provider = ad` (sssd-ad(5)); `ad_access_filter` is a way to keep them and still filter by group.
- **The join account.** Joining took Administrator's password. Better practice is an account with only
  the right to join computers, as the Delegation of Control Wizard's "Join a computer to a domain" task
  offers on Windows (Microsoft Learn, Delegation of Control).
- **Signed DNS updates.** srv1 wrote its own A record with a Kerberos-signed update (sssd-ad(5),
  `dyndns_update`); the domain refuses unsigned updates, as `ad-domain-dns` showed.

## Further consideration

1. `srv1` landed in `CN=Computers`, not in `OU=Servers` from `ad-domain-users-ous`. Which `adcli join`
   option would put it there, and what could you then delegate on that OU?
2. With `access_provider = simple`, the AD provider's account-expiry check no longer runs. How would you
   write the same staff-only rule with `access_provider = ad` and `ad_access_filter` instead?
3. dave was refused only after `sshd` accepted his ticket. What does that tell you about where to look
   first when a domain user says "the connection just closes"?
4. `ws1` has no SSSD. What would it take for alice to log in on `ws1` itself as a domain user?

## Reference

- [pam_mkhomedir(8)](https://manpages.debian.org/trixie/libpam-runtime/pam_mkhomedir.8.en.html):
  makes the home folder when the session begins
- [sudoers(5)](https://manpages.debian.org/trixie/sudo/sudoers.5.en.html): `%group`, `/etc/sudoers.d`,
  `(ALL:ALL)`
- [visudo(8)](https://manpages.debian.org/trixie/sudo/visudo.8.en.html): `-c`, `-f`
- [sudo(8)](https://manpages.debian.org/trixie/sudo/sudo.8.en.html): `-l`, `-U`

- [adcli(8)](https://manpages.debian.org/trixie/adcli.8.en.html): `info`, `join` (no
  authentication service configured), `testjoin`, `--domain`, `-U`, `--stdin-password`, `--domain-ou`,
  `--host-keytab`
- [sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad.5.en.html): the AD provider uses the
  LDAP and Kerberos providers, `ad_domain`, `ad_gpo_access_control` (enforcing, permissive, disabled;
  needs `access_provider = ad`), `ad_access_filter`, account-expiry check, ID MAPPING (slices, hash of
  the domain SID, `uidNumber` ignored), `dyndns_update`, `dyndns_iface`, `dyndns_refresh_interval`,
  `ad_maximum_machine_account_password_age`
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd.conf.5.en.html): file owned and
  readable only by root, `services`, `id_provider`, `access_provider`, `use_fully_qualified_names`,
  `fallback_homedir` and its `%u` `%d`, `default_shell`
- [sssd-simple(5)](https://manpages.debian.org/trixie/sssd-simple.5.en.html): allow lists
  deny everyone else, `simple_allow_groups`, nested groups resolved
- [sssd_krb5_localauth_plugin(8)](https://manpages.debian.org/trixie/sssd_krb5_localauth_plugin.8.en.html):
  principal-to-name mapping, enabled by including SSSD's snippet directory
- [krb5.conf(5)](https://manpages.debian.org/trixie/krb5.conf.5.en.html): `includedir`,
  `[plugins]` localauth
- [sshd_config(5)](https://manpages.debian.org/trixie/sshd_config.5.en.html):
  `GSSAPIAuthentication` (default no)
- [ssh_config(5)](https://manpages.debian.org/trixie/ssh_config.5.en.html):
  `GSSAPIAuthentication` (default no)
- [MIT Kerberos: Credential cache](https://web.mit.edu/kerberos/krb5-latest/doc/basic/ccache_def.html):
  `FILE:` caches and `KRB5CCNAME`
- [RFC 4462: GSS-API authentication for SSH](https://www.rfc-editor.org/rfc/rfc4462.html) — §3, `gssapi-with-mic`
- [Microsoft Learn: Add-Computer](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/add-computer):
  how Windows joins, `-OUPath`
- [Microsoft Learn: Delegation of Control in AD DS](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/delegation-control-wizard):
  "Join a computer to a domain" as a delegated task
