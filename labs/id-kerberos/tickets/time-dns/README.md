# Clocks and names

## Introduction

**What this lab is about.** `krb-primer` tells Kerberos's story, and its last two sections explain why
clocks and names have to match; `krb-tickets-ssh` and `krb-tickets-web` signed alice in to `srv1` and
`web1` with tickets. This lab shows what happens when the clock or the name is wrong, and fixes both.

**Why Kerberos cares about time and names.** Each time a client uses a ticket, it adds an authenticator
that holds its current time, and the receiver refuses one too far from its own clock (Request for
Comments (RFC) 4120 §3.2.3). RFC 4120 says loosely synchronized clocks are used "to reduce the
bookkeeping needs of application servers when they do replay detection" (§1.6). Names matter because the
client builds the service's principal from the host name; with `dns_canonicalize_hostname = true`, the
Massachusetts Institute of Technology (MIT)'s default, it looks that name up in the Domain Name System
(DNS) first (krb5.conf(5)).

**Where this lab fits.** This is the fourth of the seven `krb-tickets` labs in the Kerberos module,
`id-kerberos`, after `krb-tickets-web`. Next, `krb-tickets-keys` changes the keys behind the tickets.

## Before you start

- `krb-tickets-web`: alice's tickets on `ws1`, `host/srv1.harbor.test` in `srv1`'s keytab, Secure Shell (SSH)
  and the intranet signing her in with a ticket. This lab starts with all of that in place.
- The SSH lab before it: turning on Kerberos sign-in in the SSH server, and writing a principal's key into a
  keytab.
- `hostnet-config-time`: chrony as a client, `chronyc sources` and `chronyc tracking`, and what a stratum is.
- `krb-primer`: the authenticator, the Ticket-Granting Service (TGS) exchange, the client/server exchange
  (KRB_AP_REQ), and why clocks and names have to match.

## Scenario

Two kinds of Kerberos trouble have nothing to do with passwords or keys: a clock that is wrong, and a name that
isn't the one the server expects. Harbor has a little of both. `ws1`, alice's workstation, was set up without a
time source, and the office wants people to reach `srv1`'s shared files as `files.harbor.test`, a name that
`srv1` has no key for.

In this lab you watch the Key Distribution Center (KDC) refuse a clock that runs ten minutes ahead, find the
limit, give `ws1` a time source, and add the new name to the Domain Name System (DNS). Then you see which
service principal the client asks for, with and without DNS canonicalization, the step that turns the name
you type into the server's real name.

| Node | Role today |
|---|---|
| `kdc1` | the KDC for `HARBOR.TEST` at `10.30.0.11`, and its admin server |
| `ns1` | DNS for `harbor.test` (BIND), and the office's time server (chrony) at `10.30.0.2` |
| `kdc2` | a second KDC, idle until `krb-tickets-replica` |
| `kdc3` | the partner company's machine, idle until `krb-tickets-crossrealm` |
| `srv1` | the server alice signs in to with SSH, at `10.30.0.21` |
| `ws1` | alice's workstation at `10.30.0.31`, with no time source yet |

**Lab credentials** (lab-local test values): `alice` / `Alice-2026`, the administrator `alice/admin` /
`Admin-2026`.

> **What's real here.** The Massachusetts Institute of Technology (MIT) Kerberos, OpenSSH, BIND and chrony
> are Debian's own packages, configured as on any Debian server. One thing is not: every container shares
> one clock with the lab's virtual machine, so nobody here may set it. chronyd runs with `-x`: it measures
> and reports the offset but never adjusts the clock (chronyd(8)). A wrong clock is shown only with
> `faketime`, which fools one command and nothing else.

## Concepts for this lab

### Every request carries a time

A Kerberos ticket is not enough on its own: anyone who copied it off the wire could send it again.

So each time a client uses a ticket, it adds an **authenticator**, encrypted with the session key,
that holds the client's current time. The receiver checks that time against its own clock. Too far apart,
and it refuses with `KRB_AP_ERR_SKEW`, error 37, "Clock skew too great" (Request for Comments (RFC) 4120
§3.2.3, §7.5.9). The difference between two clocks is called **clock skew**. A receiver also remembers the
authenticators it has seen within that window, so the same one can't be used twice.

The RFC doesn't say in so many words why the designers chose timestamps over a challenge from the server. It
does say that loosely synchronized clocks are used "to reduce the bookkeeping needs of application servers
when they do replay detection" (RFC 4120 §1.6).

Each of the three exchanges below checks a time, and knowing which party checks it tells you whose clock is
wrong:

| Exchange | What carries the client's time | Who checks it |
|---|---|---|
| kinit, the Authentication Service (AS) exchange | the encrypted timestamp of pre-authentication, PA-ENC-TIMESTAMP (RFC 4120 §5.2.7.2) | the KDC |
| a service ticket, the TGS exchange | the authenticator next to the ticket-granting ticket (TGT) (RFC 4120 §3.3.1) | the KDC |
| sign-in to a service, KRB_AP_REQ | the authenticator next to the service ticket (RFC 4120 §3.2.3) | the service, here `sshd` on `srv1` |

### How far is too far: clockskew

MIT's limit is `clockskew` in `[libdefaults]` of `krb5.conf`: "the maximum allowable amount of clock skew in
seconds", default 300, five minutes (krb5.conf(5)). The same setting gives a ticket that has just expired a
few minutes of grace. Harbor's `krb5.conf` doesn't set it, so every host uses 300 seconds.

RFC 4120 §1.6 says the degree of looseness can be configured per server but is typically on the order of
five minutes, and doesn't say why. What the window costs is clear from §3.2.3: a server must remember every
authenticator it has seen within the allowable skew, so a wider window means a longer memory to keep.

### kdc_timesync: the library corrects for you

MIT's client library has a second setting, `kdc_timesync`, on (1) by default. With it on, the client "will
compute the difference between their time and the time returned by the KDC" and use it to correct for an
inaccurate clock when it asks for service tickets or signs in to services. The correction is used only inside
the Kerberos library; the system clock is not touched (krb5.conf(5)). The difference is stored in the ticket
cache, as "the time offset of the KDC relative to the client" (MIT, ccache file format).

RFC 4120 §3.1.5 describes the same technique, and says a client MUST use it rather than change the system
clock: the KDC's reply proves the KDC to the user, not to the machine. If the clock were adjusted, an
attacker colluding with a user logging in to a workstation could agree on a password, and the resulting reply
would validate even though it did not come from a KDC the workstation trusts.

The trade-off is that the correction lives in the client library, so it hides a drifting workstation clock
but does nothing for a server whose own clock has drifted. In this lab's runs, `kdc_timesync` covered `kinit`
itself too, so to see the error you turn it off first.

### faketime

`faketime` runs one command with a clock that it moves: the command "will be tricked into believing that the
current system time is the one specified" (faketime(1)). `faketime -f +10m kinit alice` runs `kinit` ten
minutes ahead; `-10m` runs it ten minutes behind. Every other program on the machine, and every other node,
keeps the real time.

### From the name you type to a service principal

`ssh srv1.harbor.test` doesn't tell the client which principal to ask for: the client builds it,
`host/` plus a host name, and asks the KDC for a ticket to that name. Turning the typed name into the
server's real name first is called **canonicalization**. MIT's documentation explains the use: service
administrators publish well-known host name aliases that they would prefer users
to type, such as "login" for a long server name, and that gives them flexibility in deploying services
([MIT, Principal names and DNS](https://web.mit.edu/kerberos/krb5-latest/doc/admin/princ_dns.html)).

With `dns_canonicalize_hostname = true`, MIT's default, the client looks the name up first. The forward
lookup follows a canonical name (CNAME) record to the real name, and with `rdns = true`, also the default, a
reverse lookup of the first address finds the name in its pointer (PTR) record. With
`dns_canonicalize_hostname = false`, the client uses the name as typed, in lower case (MIT, "Principal names
and DNS").

The security trade-off is why RFC 4120 §1.3 forbids using insecure DNS for this: an attacker who can forge
a DNS reply can steer the client into asking for a ticket to a different host's principal. Even without an
attacker, a reverse lookup that returns a different name makes the client ask for a different principal,
which is why MIT advises turning the rdns setting off on clients when forward and reverse DNS can't be made
to match.

Compare what the client asks the KDC for under each setting:

| You type | `dns_canonicalize_hostname` | DNS says | The client asks for |
|---|---|---|---|
| `srv1.harbor.test` | true (default) | A `10.30.0.21`, PTR `srv1.harbor.test` | `host/srv1.harbor.test` |
| `files.harbor.test` | true (default) | CNAME `srv1.harbor.test`, PTR `srv1.harbor.test` | `host/srv1.harbor.test` |
| `files.harbor.test` | false | not asked | `host/files.harbor.test` |

### Which key sshd accepts: GSSAPIStrictAcceptorCheck

On the server side, `sshd` decides which keys in its keytab it will accept. The acceptor in the setting's name
is the side that accepts the sign-in, here the SSH server. With `GSSAPIStrictAcceptorCheck
yes`, the default, "the client must authenticate against the host service on the current hostname"; with
`no`, it "may authenticate against any service key stored in the machine's default store" (sshd_config(5)).
`srv1` calls itself `srv1`, so a ticket for `host/files.harbor.test` needs the second setting. The
trade-off is that with the check off, the client may authenticate against any service key in the machine's
default keytab (sshd_config(5)), so only keep keys there that you want to open SSH.

## Part 1 — A clock that runs ahead

### The idea

With `kdc_timesync` off, `kinit` under `faketime -f +10m` sends a pre-authentication timestamp ten minutes
ahead of the KDC's clock, twice the 300 seconds allowed. The KDC checks it before it issues anything.

```show
title: "kinit alice, ten minutes ahead, kdc_timesync = 0"
text: "Step through an AS exchange whose pre-authentication timestamp is ten minutes in the future."
simplifies: "The KDC's first answer, which asks for pre-authentication, is drawn as one message."
scene:
  type: ladder
  from: "krb-tickets-time-dns, ws1 and kdc1: faketime -f +10m kinit alice, kdc_timesync = 0"
  parties: [{ws1: "kinit (ws1, +10m)"}, {kdc1: "KDC (kdc1)"}]
simulate:
  - caption: "kinit asks for alice's TGT. It offers 8 encryption types, aes256-cts-hmac-sha1-96 first."
    send: [{from: ws1, to: kdc1, label: "AS-REQ alice, krbtgt/HARBOR.TEST"}]
  - caption: "alice must pre-authenticate: the KDC answers NEEDED_PREAUTH, 'Additional pre-authentication required'."
    send: [{from: kdc1, to: ws1, label: "pre-authentication required"}]
  - caption: "alice types her password. kinit encrypts its idea of the time, ten minutes ahead, with her key: PA-ENC-TIMESTAMP."
    send: [{from: ws1, to: kdc1, label: "AS-REQ + PA-ENC-TIMESTAMP (+10m)",
            pdu: {proto: Kerberos AS-REQ, cname: alice, sname: "krbtgt/HARBOR.TEST", padata: "PA-ENC-TIMESTAMP, client's time +600 s"}, tag: [padata]}]
  - caption: "The KDC decrypts it, so the password was right, but the time is 600 s off, more than clockskew's 300 s. It logs PREAUTH_FAILED, Clock skew too great."
    send: [{from: kdc1, to: ws1, label: "KRB-ERROR 37, Clock skew too great"}]
    mark: {kdc1: "PREAUTH_FAILED"}
  - caption: "kinit prints the error. No ticket is issued, and nothing in the error says the password was wrong: it wasn't."
    mark: {ws1: "no ticket"}
```

**Predict.** Before you turn `kdc_timesync` off, will `faketime -f +10m kinit alice` get a ticket?

**Task 1.** On `ws1`, try a clock ten minutes ahead with the default settings first. Then turn `kdc_timesync`
off and try again:

```bash on:ws1
faketime -f +10m kinit -c FILE:/tmp/skew-cc alice; echo rc=$?
rm -f /tmp/skew-cc
sed -i 's/^\[libdefaults\]$/[libdefaults]\n    kdc_timesync = 0/' /etc/krb5.conf
faketime -f +10m kinit -c FILE:/tmp/skew-cc alice; echo rc=$?
rm -f /tmp/skew-cc
grep clockskew /etc/krb5.conf
```

- Each `kinit` asks for alice's password, `Alice-2026`. `-c FILE:/tmp/skew-cc` keeps these tries out of
  root's own ticket cache.
- The `sed` adds `kdc_timesync = 0` as the first line of `[libdefaults]`.
- The `grep` finds no `clockskew` on `ws1`, so its default, 300 seconds, applies (krb5.conf(5)).

### What happened

```text
Password for alice@HARBOR.TEST: 
rc=0
```

With the defaults, the clock ten minutes ahead didn't matter: `kdc_timesync` corrected for it. After the `sed`,
the same command failed:

```text
Password for alice@HARBOR.TEST: 
kinit: Clock skew too great while getting initial credentials
```

The KDC wrote down why. On `kdc1`, `journalctl -u krb5-kdc --no-pager | grep -i skew` shows it:

```text
Dec 24 01:15:24 kdc1 krb5kdc[434]: preauth (encrypted_timestamp) verify failure: Clock skew too great
Dec 24 01:15:24 kdc1 krb5kdc[434]: AS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: PREAUTH_FAILED: alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Clock skew too great
```

`encrypted_timestamp` is the pre-authentication that carried the wrong time. The log line also lists the 8
encryption types `ws1` offered, the two `DEPRECATED` ones included; the KDC picks from them.

The client can tell its own story too. With `KRB5_TRACE=/dev/stdout` in front of `faketime`, MIT's library
writes each step it takes to the screen (MIT, Troubleshooting, trace logging). The second `kinit` again,
trimmed (the number in brackets is the process, the next the time):

```text
[4731] 1798243263.150594: Resolving hostname kdc1.harbor.test
[4731] 1798243263.150595: Sending initial UDP request to dgram 10.30.0.11:88
[4731] 1798243263.150596: Received answer (233 bytes) from dgram 10.30.0.11:88
[4731] 1798243263.150598: Received error from KDC: -1765328359/Additional pre-authentication required
[4731] 1798243263.150602: Processing preauth types: PA-FX-FAST (136), PA-ETYPE-INFO2 (19), PA-ENC-TIMESTAMP (2), PA-FX-COOKIE (133)
[4731] 1798243263.150603: Selected etype info: etype aes256-cts, salt "HARBOR.TESTalice", params ""
[4731] 1798243263.150607: Encrypted timestamp (for 1798243263.150606): plain 301AA011180F32303236313232363030303130335AA1050203024C4E, ...
[4731] 1798243263.150610: Sending request (278 bytes) to HARBOR.TEST
[4731] 1798243263.150613: Received answer (149 bytes) from dgram 10.30.0.11:88
[4731] 1798243263.150615: Received error from KDC: -1765328347/Clock skew too great
[4731] 1798243263.150616: Retrying AS request with primary KDC
```

The first answer asked for pre-authentication and said how: the salt and the enctype for alice's key. The
timestamp went out encrypted with that key, and the KDC's answer to it was the skew error. With `kdc_timesync`
on, the first run's trace had the same steps up to the timestamp, and then `Decrypted AS reply`.

```quiz
question: "kinit says Clock skew too great. Who checked the time, and against what?"
choices:
  - text: "kinit on ws1, against chrony's offset"
    why: "kinit doesn't ask chrony, and chrony isn't even running on ws1 yet. The error came back from the KDC."
  - text: "The KDC on kdc1: the pre-authentication timestamp against its own clock, with 300 seconds allowed"
    correct: true
    why: "The KDC log says preauth (encrypted_timestamp) verify failure: Clock skew too great."
  - text: "srv1, when alice tried to sign in"
    why: "Nobody signed in to srv1: this was kinit, which talks to the KDC only."
```

### A ticket with the right time, then a wrong clock

`kdc_timesync` notes the offset once, at `kinit`. In a test run of this lab, alice got her TGT with the right
time, then ran `faketime -f +10m ssh srv1.harbor.test id`. The login was refused:

```text
alice@srv1.harbor.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
rc=255
```

alice had no ticket for `srv1` yet, so `ssh` first asked the KDC for one, with an authenticator ten minutes
ahead of what the offset in her cache allowed for. The KDC refused that TGS request:

```text
Dec 24 01:12:08 kdc1 krb5kdc[431]: TGS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: PROCESS_TGS: authtime 0,  alice@HARBOR.TEST for host/srv1.harbor.test@HARBOR.TEST, Clock skew too great
```

A client that already holds the service ticket meets the same check one step later, at `srv1`: the server
compares the authenticator's time with its own clock (RFC 4120 §3.2.3). In another test run alice got the
ticket first with `kvno host/srv1.harbor.test`, then ran the same `faketime -f +10m ssh`. It was refused
just the same, and plain `ssh` right after it signed her in. This time `kdc1` wasn't asked; `srv1`'s journal
has the two attempts:

```text
Dec 25 23:52:13 srv1 sshd-session[1745]: Connection closed by authenticating user alice 10.30.0.31 port 45778 [preauth]
Dec 25 23:52:13 srv1 sshd-session[1747]: Authorized to alice, krb5 principal alice@HARBOR.TEST (krb5_kuserok)
Dec 25 23:52:13 srv1 sshd-session[1747]: Accepted gssapi-with-mic for alice from 10.30.0.31 port 45792 ssh2: alice@HARBOR.TEST
```

`sshd` logs no reason for the first at its default log level: the server-side check leaves less evidence
than the KDC's. Every exchange checks the time.

**Explore in the Runs tab.** After Task 1, the viewer's Runs tab gets alice a TGT on `ws1` with its clock moved
by the **skew** lever (right, 4 minutes ahead, 6 minutes ahead, 10 minutes behind), then signs her in to `srv1`
with SSH under the same offset. The **timesync** lever turns `kdc_timesync` on or off in `ws1`'s `krb5.conf`.
Each run prints three lines: `offset:`, `kinit:` and `ssh:`. Pin a run, change one lever, run again, and
compare.

In a test run of this lab, with `kdc_timesync` on, all four offsets gave `kinit: ticket issued` and
`ssh: alice`. With it off, right and 4 minutes ahead still worked: 240 seconds is within the 300 allowed.
6 minutes ahead and 10 minutes behind failed:

```text
offset: +6m
kinit: kinit: Clock skew too great while getting initial credentials
ssh: alice@srv1.harbor.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
```

Too far behind fails just as too far ahead does: the limit is on the difference. With no TGT, `ssh` had no
ticket to offer, and fell back to methods it couldn't use in batch mode. The runs with `kdc_timesync` on
show why so many clients never see this error: the library hides an offset of minutes. It hides a problem as
well, which is why the next Part gives `ws1` a real time source. Press **Reset** to put the skew back to none.

## Part 2 — A time source for ws1

### The idea

`kdc_timesync` is a patch over a wrong clock, and it helps only the Kerberos library: log timestamps, file
times and every other program still see the wrong time. The fix is a time source. Every other Harbor machine
asks `ns1` with chrony; `ws1` doesn't yet. chrony's `server` line names a server to ask, and `iburst` starts with
a burst of 4 to 8 requests, so the first update comes sooner (chrony.conf(5)).

```show
title: "chronyc on ws1, before and after"
text: "Step through ws1 getting a time source: no daemon, then ns1 selected."
simplifies: "Only the lines that change are shown; chronyc prints more columns."
scene:
  type: table
  from: "krb-tickets-time-dns, chrony on ws1: chronyc -n sources and chronyc tracking"
tables:
  "ws1's time":
    columns: [what, value]
    rows: []
simulate:
  - caption: "chrony is installed but off on ws1. chronyc has nobody to ask: 506 Cannot talk to daemon."
    tables: {"ws1's time": {set: [["chronyc -n sources", "506 Cannot talk to daemon"], ["systemctl is-active chrony", "inactive"]]}}
    mark: {"ws1's time": {"chronyc -n sources": bad}}
  - caption: "chrony.conf now says server ns1.harbor.test iburst. chronyd starts and asks ns1, which serves its own clock at stratum 10."
    tables: {"ws1's time": {set: [["chronyc -n sources", "^* 10.30.0.2, stratum 10"]]}}
    mark: {"ws1's time": {"chronyc -n sources": ok}}
  - caption: "chronyc tracking: ws1 follows 0A1E0002, 10.30.0.2 written in hexadecimal, so ws1 is one step further away: stratum 11."
    tables: {"ws1's time": {set: [["Reference ID", "0A1E0002 (ns1.harbor.test)"], ["Stratum", "11"]]}}
  - caption: "Outcome: ws1 now measures its offset against the office's time server. Here, with -x, chronyd only reports it; on a real workstation, it would also steer the clock."
```

**Predict.** `ns1` serves time at stratum 10. What stratum will `ws1` report once it follows `ns1`?

**Task 2.** On `ws1`, look at chrony first, then point it at `ns1`, start it, and read what it reports:

```bash on:ws1
chronyc -n sources
systemctl is-active chrony
```

```bash on:ws1
printf 'server ns1.harbor.test iburst\ndriftfile /var/lib/chrony/chrony.drift\n' > /etc/chrony/chrony.conf
systemctl enable --now chrony
systemctl restart chrony
chronyc -n sources
chronyc tracking | head -6
```

- `printf … >` replaces Debian's default `chrony.conf`, which asks the public pool on the Internet.
- `systemctl restart` makes a chronyd that was already running read the new file.
- `-n` prints addresses, not names (chronyc(1)). If `^*` isn't there yet, wait a few seconds and ask again.

### What happened

Before:

```text
506 Cannot talk to daemon
inactive
```

After:

```text
MS Name/IP address         Stratum Poll Reach LastRx Last sample               
===============================================================================
^* 10.30.0.2                    10   6    17     1    -23us[  -51us] +/-   81us
Reference ID    : 0A1E0002 (ns1.harbor.test)
Stratum         : 11
Ref time (UTC)  : Thu Dec 24 01:15:15 2026
System time     : 0.000035294 seconds fast of NTP time
Last offset     : -0.000028364 seconds
```

`^` marks a server, `*` the source chrony selected (chronyc(1)). `Reach 17` is octal: the last four requests, the `iburst`
ones, were all answered. The Reference ID is `ns1`'s address, and `ws1` is stratum 11, one more than its source. The
offset is tens of microseconds: every container shares the virtual machine's clock, so here chrony can only
confirm it is right.

```quiz
question: "ws1's chrony follows ns1 now. Why does every host in a realm need a time source, and not just the KDC?"
choices:
  - text: "Because the KDC asks each client for its time"
    why: "The KDC never asks: it compares the times in the requests with its own clock."
  - text: "Because every receiver of an authenticator, the KDC and each service, compares the client's time with its own clock"
    correct: true
    why: "The KDC checks AS and TGS requests, and srv1 checks KRB_AP_REQ: each needs a clock close to the client's."
  - text: "Because tickets are encrypted with the time"
    why: "Tickets are encrypted with keys. The time is inside, and it is checked."
```

## Part 3 — A second name for srv1

### The idea

The office wants people to type `files.harbor.test`. A CNAME record on `ns1` makes it an alias for
`srv1.harbor.test`. With canonicalization on, MIT's default, `ws1` follows the CNAME and asks the KDC for
`host/srv1.harbor.test`, a principal `srv1` already has. Nothing changes on `srv1` or the KDC.

```show
title: "ssh alice@files.harbor.test, canonicalization on"
text: "Step through how the client turns files.harbor.test into a service principal."
simplifies: "The TGS exchange is drawn as one request and one reply; the SSH key exchange is left out."
scene:
  type: ladder
  from: "krb-tickets-time-dns, ws1, ns1, kdc1, srv1: ssh alice@files.harbor.test, defaults"
  parties: [{ws1: "ssh (ws1)"}, {ns1: "ns1 (DNS)"}, {kdc1: "KDC (kdc1)"}, {srv1: "sshd (srv1)"}]
simulate:
  - caption: "alice types files.harbor.test. The library looks it up: files is a CNAME for srv1.harbor.test, at 10.30.0.21."
    send: [{from: ws1, to: ns1, label: "files.harbor.test?"}, {from: ns1, to: ws1, label: "CNAME srv1.harbor.test, A 10.30.0.21"}]
  - caption: "rdns is on too: the reverse lookup of 10.30.0.21 gives srv1.harbor.test."
    send: [{from: ws1, to: ns1, label: "PTR 21.0.30.10?"}, {from: ns1, to: ws1, label: "srv1.harbor.test"}]
  - caption: "So the client asks for host/srv1.harbor.test, not host/files.harbor.test."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ host/srv1.harbor.test"}, {from: kdc1, to: ws1, label: "ticket for host/srv1"}]
  - caption: "sshd on srv1 has that key in its keytab, under its own name. alice is in."
    send: [{from: ws1, to: srv1, label: "gssapi-with-mic, ticket + authenticator"}, {from: srv1, to: ws1, label: "shell as alice"}]
    mark: {srv1: "accepted"}
```

**Predict.** After `ssh alice@files.harbor.test`, which service principal will `klist` show?

**Task 3.** On `ns1`, add the alias to the zone, raise the zone's serial, and restart BIND. Then, on `ws1`,
look the name up and sign in through it (`-n` stops `ssh` reading the rest of the block):

```bash on:ns1
grep -q '^files ' /etc/bind/db.harbor.test || printf 'files   IN CNAME srv1.harbor.test.\n' >> /etc/bind/db.harbor.test
sed -i 's/( 1 3600/( 2 3600/' /etc/bind/db.harbor.test
systemctl restart named
```

```bash on:ws1
host files.harbor.test
kinit alice
ssh -n -o GSSAPIAuthentication=yes -o StrictHostKeyChecking=accept-new alice@files.harbor.test id
klist
```

- The trailing dot in `srv1.harbor.test.` makes the name absolute; a name without one is read relative to the
  zone's origin, `harbor.test` (RFC 1035 §5.1).
- The serial is the first number in the brackets of the start of authority (SOA) record. Secondary servers
  compare it to decide whether to copy the zone again, so raise it with every change (RFC 1034 §4.3.5).
- `kinit` asks for `Alice-2026`. ssh asks nothing: the first time, it adds `files.harbor.test`'s host key to
  the known hosts and says so.

### What happened

```text
files.harbor.test is an alias for srv1.harbor.test.
srv1.harbor.test has address 10.30.0.21
```

…and the login, then the last lines of `klist`:

```text
uid=1000(alice) gid=1000(alice) groups=1000(alice)
12/24/26 01:15:17  12/24/26 11:15:17  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/25/26 01:15:17
12/24/26 01:15:17  12/24/26 11:15:17  host/srv1.harbor.test@HARBOR.TEST
	renew until 12/25/26 01:15:17
```

alice typed `files`, and the ticket is for `host/srv1.harbor.test`. The client trusted DNS to tell it who
`files` really is. That is convenient, and it is also a risk: whoever can change the answer chooses which
principal the client asks for. RFC 4120 §1.3 says clients MUST NOT use insecure DNS that way.

```quiz
question: "With canonicalization on, ssh alice@files.harbor.test got a ticket for host/srv1.harbor.test. What decided that name?"
choices:
  - text: "srv1, which told the client its principal"
    why: "The server never tells the client its name. The client builds the principal before it contacts the server."
  - text: "The KDC, which knows files is srv1"
    why: "The KDC knows principals, not DNS aliases. It issued what the client asked for."
  - text: "The client, from ns1's CNAME and PTR records"
    correct: true
    why: "Forward lookup followed the CNAME, the reverse lookup gave srv1.harbor.test, and the client asked for host/ plus that."
```

## Part 4 — The alias as a principal of its own

### The idea

Turn canonicalization off on `ws1`, and the client asks for `host/files.harbor.test`, exactly the name
alice typed, whatever DNS says. That principal doesn't exist yet, so the KDC has nothing to issue. MIT's
advice is to give the server a key for each name clients use (MIT, "Principal names and DNS"). Then
`srv1` must also accept a key that isn't named after itself: `GSSAPIStrictAcceptorCheck no`.

```show
title: "files.harbor.test with canonicalization off"
text: "Step through what the client asks for, and what srv1 needs, once DNS no longer picks the name."
simplifies: "Only the principal names are shown; kvno and encryption types are left out."
scene:
  type: table
  from: "krb-tickets-time-dns, MIT Kerberos and OpenSSH: ws1 with dns_canonicalize_hostname = false"
tables:
  "ssh alice@files.harbor.test":
    columns: [step, client asks for, KDC, srv1, result]
    rows: []
simulate:
  - caption: "Canonicalization off, no new principal: the client asks for host/files.harbor.test, and the KDC has no such principal. The run showed the same error for host/nope.harbor.test."
    tables: {"ssh alice@files.harbor.test": {set: [["no key yet", "host/files.harbor.test", "not found in Kerberos database", "-", refused]]}}
    mark: {"ssh alice@files.harbor.test": {"no key yet": bad}}
  - caption: "addprinc -randkey makes host/files.harbor.test, and ktadd writes its key into srv1's keytab. GSSAPIStrictAcceptorCheck no lets sshd use it."
    tables: {"ssh alice@files.harbor.test": {set: [["key added", "host/files.harbor.test", "ticket issued", "any key in /etc/krb5.keytab", signed in]]}}
    mark: {"ssh alice@files.harbor.test": {"key added": ok}}
  - caption: "Outcome: the principal comes from the name alice typed, not from DNS. A changed DNS record can no longer change who she gets a ticket for."
```

**Predict.** With `GSSAPIStrictAcceptorCheck` left at `yes`, would `sshd` on `srv1` accept a ticket for
`host/files.harbor.test`, even with the key in its keytab?

**Task 4.** On `srv1`, as `alice/admin`, make the principal for the alias with a random key and add it to
`srv1`'s keytab, then let `sshd` accept any key in it. On `ws1`, turn canonicalization off:

```bash on:srv1
kadmin -p alice/admin -q "addprinc -randkey host/files.harbor.test"
kadmin -p alice/admin -q "ktadd -k /etc/krb5.keytab host/files.harbor.test"
printf 'GSSAPIStrictAcceptorCheck no\n' >> /etc/ssh/sshd_config.d/kerberos.conf
systemctl restart ssh
```

```bash on:ws1
sed -i 's/^\[libdefaults\]$/[libdefaults]\n    dns_canonicalize_hostname = false/' /etc/krb5.conf
grep -n -A2 libdefaults /etc/krb5.conf
kdestroy
kinit alice
ssh -n -o GSSAPIAuthentication=yes alice@files.harbor.test id
klist
kvno host/nope.harbor.test
kvno host/files.harbor.test
```

- Each `kadmin` asks `Password for alice/admin@HARBOR.TEST:`; the password is `Admin-2026`.
- `-randkey`: nobody needs a password for a host principal; the key lives only in the keytab.
- `kerberos.conf` is the drop-in file from `krb-tickets-ssh`, which already turns on sign-in with the
  Generic Security Service API (GSS-API), the interface through which SSH carries Kerberos.
- `kvno` asks the KDC for a ticket to one principal and prints its key version number. `host/nope.harbor.test`
  is a name with no principal, to see the KDC's answer.

### What happened

```text
1:[libdefaults]
2-    dns_canonicalize_hostname = false
3-    kdc_timesync = 0
```

```text
uid=1000(alice) gid=1000(alice) groups=1000(alice)
12/24/26 01:15:17  12/24/26 11:15:17  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/25/26 01:15:17
12/24/26 01:15:17  12/24/26 11:15:17  host/files.harbor.test@HARBOR.TEST
	renew until 12/25/26 01:15:17
```

```text
kvno: Server host/nope.harbor.test@HARBOR.TEST not found in Kerberos database while getting credentials for host/nope.harbor.test@HARBOR.TEST
host/files.harbor.test@HARBOR.TEST: kvno = 2
```

Both settings sit at the top of `[libdefaults]`, Task 1's and this one. alice is in, and her ticket is for
`host/files.harbor.test` now: the client used the name as typed. `kvno = 2` because `ktadd` gave the new
principal a fresh key after `addprinc` made it with kvno 1, as in `krb-tickets-ssh`. A name the KDC doesn't
know gives `not found in Kerberos database`; its log calls it `LOOKING_UP_SERVER`. That is what a client
with canonicalization off sees for any alias that has no principal.

```quiz
question: "With dns_canonicalize_hostname = false, which name does the client put in the service principal?"
choices:
  - text: "The name DNS gives in the PTR record"
    why: "That is rdns, which does nothing while dns_canonicalize_hostname is false (krb5.conf(5))."
  - text: "The name alice typed, in lower case"
    correct: true
    why: "So host/files.harbor.test, and srv1 needs a key for it."
  - text: "srv1's own host name, from the server"
    why: "The client never asks the server. GSSAPIStrictAcceptorCheck is about which key the server accepts."
```

## Summary

- Every Kerberos exchange carries the client's time, and the receiver compares it with its own clock. More
  than the allowed skew, 300 seconds by default, is refused, whether the clock is ahead or behind.
- Who refused tells you which clocks to compare: the KDC checks the time at kinit and when it issues a
  service ticket, and the service checks it at sign-in.
- MIT's client library can correct for its offset from the KDC, and you had to turn that off to see the
  error. It hides a wrong workstation clock, and does nothing for a server's clock or for other programs.
- The real fix is a time source: you pointed ws1 at ns1, and chrony confirmed the source it had selected.
- The client builds the service principal from the name you type. With canonicalization on, DNS turns an
  alias into the server's real name, so the ticket for the files alias was for srv1's own principal.
- With canonicalization off, the client asks for the name as typed. You gave the alias a principal and a
  key of its own, and let the SSH server accept any key in its keytab.
- DNS that decides the principal is a risk: whoever can forge the answer chooses which principal the
  client asks for.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Authenticator | a record with the client's current time, encrypted with the session key and sent with a ticket | Every request carries a time |
| Clock skew | the difference between two hosts' clocks; past the limit the receiver refuses the request | Every request carries a time |
| Time correction (kdc_timesync) | the client library's own correction for its offset from the KDC; the system clock isn't touched | kdc_timesync: the library corrects for you |
| Canonicalization | turning the name a person types into the server's real name through DNS before building the principal | From the name you type to a service principal |
| Canonical name (CNAME) record | a DNS alias: it points one name at another, the real one | From the name you type to a service principal |
| Pointer (PTR) record | the reverse DNS record that gives the name of an address | From the name you type to a service principal |
| Strict acceptor check | the SSH server accepts only the host key of its current hostname, not every key in its keytab | Which key sshd accepts: GSSAPIStrictAcceptorCheck |
| Time source | the server a host's clock follows, so all programs see the right time and not only Kerberos | Part 2 — A time source for ws1 |

## Verify

```bash
labctl check krb-tickets-time-dns
```

## Security lens

- **Time is part of the proof.** The authenticator's time is what stops a copied ticket from being sent again.
  Give every host in a realm a time source, the KDC and every server included, and watch chrony's offset;
  don't raise `clockskew` to hide a bad clock.
- **kdc_timesync hides a wrong clock.** It keeps Kerberos working, and RFC 4120 §3.1.5 prefers it to changing
  the clock from a KDC reply. Logs and file times on that machine are still wrong.
- **DNS picks the principal.** With canonicalization on, the client asks for whatever name DNS gives it.
  RFC 4120 §1.3 says clients MUST NOT use insecure DNS to map one name to another for this. Keys for each
  alias, with `dns_canonicalize_hostname = false`, take DNS out of that decision.
- **Each alias is a key.** `GSSAPIStrictAcceptorCheck no` lets `sshd` accept every key in its keytab. Keep the
  keytab to the principals the host should answer for.

## Further consideration

1. `ws1` corrects its clock with chrony now, but here chronyd runs with `-x`. On a real workstation, what would
   chrony do with a clock ten minutes off, and why might it take a while?
2. `dns_canonicalize_hostname` has a third value, `fallback` (krb5.conf(5)). How would it behave for
   `files.harbor.test` before Task 4's key existed, and after?
3. If `files.harbor.test` later moves to a second server, what has to move with it under each approach:
   the CNAME with canonicalization on, and a principal of its own with it off?

## Reference

- [RFC 4120: The Kerberos Network Authentication Service (V5)](https://www.rfc-editor.org/rfc/rfc4120.html)
  (§1.3, §1.6, §3.1.5, §3.2.3, §3.3.1, §5.2.7.2, §7.5.9)
- [MIT Kerberos: krb5.conf (clockskew, kdc_timesync, dns_canonicalize_hostname, rdns)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html)
- [MIT Kerberos: Principal names and DNS](https://web.mit.edu/kerberos/krb5-latest/doc/admin/princ_dns.html)
- [MIT Kerberos: Credential cache file format](https://web.mit.edu/kerberos/krb5-latest/doc/formats/ccache_file_format.html)
- [MIT Kerberos: kadmin (add_principal, ktadd)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html)
- [MIT Kerberos: kinit](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kinit.html), [kvno](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kvno.html), [klist](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html)
- [faketime(1)](https://manpages.debian.org/trixie/faketime/faketime.1.en.html)
- [chronyd(8)](https://manpages.debian.org/trixie/chrony/chronyd.8.en.html), [chronyc(1)](https://manpages.debian.org/trixie/chrony/chronyc.1.en.html), [chrony.conf(5)](https://manpages.debian.org/trixie/chrony/chrony.conf.5.en.html)
- [sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html)
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html) (§4.3.5) and [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html) (§5.1): zone serials and master files
- [host(1)](https://manpages.debian.org/trixie/bind9-host/host.1.en.html)
