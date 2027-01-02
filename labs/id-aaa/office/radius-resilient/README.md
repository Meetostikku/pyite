# Two RADIUS servers, signed requests and RadSec

## Introduction

**Where the series left off.** `aaa-primer` tells where Authentication, Authorization and Accounting
(AAA) servers and the Remote Authentication Dial-In User Service (RADIUS) came from. In
`aaa-office-radius-directory`, radius1 began reading people and groups from the office directory on
ldap1, and r1's logins and sw1's desk ports began asking radius1.

**The problem: one server, and an open path.** A chain is as strong as its weakest link, and now one
server decides every login. RADIUS lets a device resend a request and then try an alternate server, but
its Request for Comments (RFC) leaves the details of retry and fallback to each implementation ([RFC 2865
§2](https://www.rfc-editor.org/rfc/rfc2865.html#section-2)). The path is weak too. RADIUS protects its
packets with Message Digest 5 (MD5) and a shared secret, and in 2024 the BlastRADIUS attack showed that
someone on the path can turn a reject into a forged accept without learning the secret
([blastradius.fail](https://www.blastradius.fail/)).

**Where the fixes came from.** The quick fix is an attribute RADIUS already had, Message-Authenticator,
required on every packet. The lasting one is RadSec, RADIUS carried inside Transport Layer Security
(TLS). It began as a product feature: it was first implemented as "RADSec" by Open Systems Consultants in
their Radiator server ([RFC 6614 §8](https://www.rfc-editor.org/rfc/rfc6614.html#section-8)). Today the
worldwide eduroam roaming network uses it to protect RADIUS as it crosses from one organization's
network to another's
([RFC 6614 §1](https://www.rfc-editor.org/rfc/rfc6614.html#section-1)).

**Where this lab fits.** This is the second lab of the `aaa-office` series, and it builds Parts 3 and 4
of `aaa-primer`. Next, `aaa-office-tacacs` brings dev1 into the same directory with the Terminal Access Controller
Access-Control System Plus (TACACS+).

## Before you start

- `aaa-office-radius-directory`: radius1 reads ldap1 with the Lightweight Directory Access Protocol
  (LDAP), as LDAP over TLS (LDAPS), the directory's groups decide r1's privilege level and the desk
  Virtual LAN (VLAN), and r1's Secure Shell (SSH) logins go to radius1. This lab starts there.
- `aaa-primer`, Parts 3 and 4: what a failover costs a login, the BlastRADIUS attack, Message-Authenticator
  and RadSec. This lab builds them.

**Lab credentials** (lab-only test values): alice `Alice-2026`, bob `Bob-2026`, carol `Carol-2026`;
radius2's service account `cn=radius,ou=services,dc=harbor,dc=test` with `Radius-2026`. The shared secrets
`r1-lab-secret` and `sw1-lab-secret` are in the servers' `clients.conf`.

## Scenario

Every router login and every desk in the office now depends on one Remote Authentication Dial-In User
Service (RADIUS) server, radius1. Today you give it a twin, radius2, that reads the same directory, and let
r1 fail over to it. Then you close the hole BlastRADIUS showed: both servers refuse requests that aren't
signed. Next, sw1's RADIUS leaves the plain network and travels inside Transport Layer Security (TLS), as
RadSec. Last, you stop the directory itself and see what both servers answer, and why that answer keeps even
r1's emergency account out.

| Node | Address | Role today |
|---|---|---|
| radius1 | 10.60.0.11 | FreeRADIUS 3.2.7, connected to ldap1 in the last lab |
| radius2 | 10.60.0.12 | FreeRADIUS 3.2.7: knows r1 and sw1 as clients, no users and no directory yet |
| ldap1 | 10.60.0.10 | OpenLDAP, the office directory, and the lab's Certificate Authority (CA) |
| r1 | 10.60.0.1 | the router; pam_radius asks radius1 only |
| sw1 | 10.60.1.2 | the desk switch; hostapd sends pc1's 802.1X logins to radius1 |
| noc1 | 10.60.0.20 | the network team's machine, with `try-login` |

## Concepts for this lab

### Failover is the client's job

A RADIUS server doesn't know another server exists. The client, the Network Access Server (NAS), holds
the list. On r1, pam_radius reads `/etc/pam_radius_auth.conf`, one line per server: address, shared
secret, timeout in seconds. It tries the servers in the order of the file. It moves to the next one only
when a server doesn't answer within its timeout. The first answer, accept or reject, ends the attempt
(pam_radius, `pam_radius_auth.conf`).

So a silent server costs every login that asks it the full timeout. RADIUS itself leaves the timeout and
the retries to the client (RFC 2865 §2, a Request for Comments). Short timeouts fail over fast; too short,
and a server that is merely busy gets skipped.

That burden on the client is a deliberate trade. RFC 2865's section "Why UDP?" explains why RADIUS runs over
the User Datagram Protocol (UDP) and not the Transmission Control Protocol (TCP):

- The client must keep a copy of each request anyway, to send it to a second server.
- A person waits seconds, not minutes, so reliable delivery two minutes later "is not useful".
- The fastest way in for the user is to move on to an alternate server.

The RFC accepts one penalty, that RADIUS manages its own retransmission timers ([RFC 2865
§2.4](https://www.rfc-editor.org/rfc/rfc2865.html#section-2.4)). pam_radius's timeout is that timer.

### What protects a RADIUS packet over UDP

RADIUS uses UDP ports 1812 and 1813. Its only protection is the shared secret, used with Message Digest 5
(MD5) in two places (RFC 2865 §3, §5.2):

| Field | Protects |
|---|---|
| User-Password | hidden: the password XORed with an MD5 of the secret and the request's random authenticator |
| Response Authenticator | an MD5 over the reply and the secret, so the client can tell the reply is from the server |

Everything else, such as the user name and the reply attributes, travels in the clear. The Response
Authenticator is the weak spot. BlastRADIUS (CVE-2024-3596 in the Common Vulnerabilities and Exposures
list) showed that someone on the path can use an MD5 collision to turn an Access-Reject into an
Access-Accept that the client believes, without learning the secret (blastradius.fail).

**Message-Authenticator**, attribute 80, is a Hash-based Message Authentication Code (HMAC) with MD5 over
the whole packet, keyed with the secret (RFC 3579 §3.2). An attacker can't compute it, and the collision
trick doesn't survive it. There are two places to stop the attack:

| Who checks | Setting | Stops |
|---|---|---|
| the server | `require_message_authenticator` per client (FreeRADIUS) | the modified request: one without a valid Message-Authenticator is dropped, so the attacker's Proxy-State never gets an answer |
| the server, for a client that can't sign | `limit_proxy_state` (FreeRADIUS) | a request that carries Proxy-State but no Message-Authenticator |
| the client | `require_message_authenticator` in the client (pam_radius has one) | a reply without a valid Message-Authenticator |

This lab turns on the first one on both servers.

Why wasn't Message-Authenticator always there? It was added in June 2000 for requests without a
User-Password: a request with one proves which device sent it through the way the secret hides the password,
while a challenge-handshake or Extensible Authentication Protocol (EAP) request has none, so the new
attribute signs those ([RFC 2869 §7.1](https://www.rfc-editor.org/rfc/rfc2869.html#section-7.1)). It became
mandatory only with EAP. A plain password login, such as r1's, was never required to carry one, and logins
without EAP are the ones BlastRADIUS attacks (blastradius.fail).

<details class="deeper"><summary>Going deeper: what the attack needs from the path</summary>

The attack needs two things from the path: it adds an attribute to the client's request, carrying the
bytes the collision needs, and then rewrites the server's reply. The researchers used Proxy-State, the
attribute a server copies unchanged into its reply (RFC 2865 §5.33), in both colliding packets
(blastradius.fail). That is why the settings above look at Proxy-State and at Message-Authenticator.

</details>

<details class="deeper"><summary>Going deeper: why the client's check stays off here</summary>

FreeRADIUS has the server settings per client, and upgrading alone doesn't turn them on (FreeRADIUS
security advisories). r1's pam_radius option stays off, so r1 itself doesn't check replies: in this
office the defense is the servers refusing to answer a modified request.

</details>

### RadSec: RADIUS inside TLS

RadSec (RADIUS over TLS, RFC 6614) carries the whole RADIUS packet inside a TLS connection, over the
Transmission Control Protocol (TCP) on port 2083 (RFC 6614 §2.1). The user name, the attributes and the
answer are all encrypted. Both ends prove who they are with certificates (RFC 6614 §2.3). The old MD5
steps still run inside, with the secret fixed to the word `radsec`, because TLS now does the protecting
(RFC 6614 §2.3).

RadSec was built for roaming. RFC 6614 names its most important use: RADIUS crossing administrative domains
and "potentially hostile networks", as in the worldwide eduroam network. Peers known only by network address
and shared secret push deployments there toward chains of proxies, which may learn private data as they
forward ([RFC 6614 §1](https://www.rfc-editor.org/rfc/rfc6614.html#section-1)).

Keeping the MD5 steps inside TLS let implementations change almost nothing in how they handle packets; RFC
9765's author, who took part in that choice, now calls it "likely wrong", since the MD5 adds no security
over TLS ([RFC 9765 §1](https://www.rfc-editor.org/rfc/rfc9765.html#section-1)).

## Part 1 — A second server from the same directory

### The idea

A copy of radius1's users would drift: someone would forget to remove a person from one of them. radius2
keeps no users either. It gets the same ldap module and the same group policy as radius1, so both read
the one directory and give the same answer to the same question. radius2 already lists r1 and sw1 in its
`clients.conf`, with the same shared secrets.

```show
title: "Two servers, one directory"
text: "Step through what each server answers once both read ldap1."
simplifies: "The answers are what the lab's Task 1 check requires of radius2, and what radius1 gave in aaa-office-radius-directory."
scene:
  type: table
  from: "aaa-office-radius-resilient Task 1 check; aaa-office-radius-directory trial on radius1"
tables:
  answers:
    columns: [login, radius1, radius2]
    rows: []
simulate:
  - caption: "As the lab starts, radius2 has no users and no directory: it refuses everyone."
    tables: {answers: {set: [[alice, "Accept, level 15", Reject]]}}
    mark: {answers: {alice: warn}}
  - caption: "After Task 1, radius2 binds as alice and finds netadmins, as radius1 does."
    tables: {answers: {set: [[alice, "Accept, level 15", "Accept, level 15"]]}}
    mark: {answers: {alice: ok}}
  - caption: "bob is in netviewers on both."
    tables: {answers: {set: [[bob, "Accept, level 1", "Accept, level 1"]]}}
    mark: {answers: {bob: ok}}
  - caption: "carol is in neither device group, so both reject her on r1."
    tables: {answers: {set: [[carol, Reject, Reject]]}}
    mark: {answers: {carol: info}}
  - caption: "Outcome: either server can answer every login. A change in ldap1 reaches both at the next login."
```

**Predict.** You move bob out of netviewers on ldap1. Do you have to change anything on radius2?

**Task 1.** On radius2, write the same ldap module, `Auth-Type LDAP` and group policy as radius1 got in
`aaa-office-radius-directory`, Tasks 1 and 2:

```bash on:radius2
R=/etc/freeradius/3.0
cat > $R/mods-available/ldap <<'CONF'
ldap {
	server = 'ldaps://ldap1'
	identity = 'cn=radius,ou=services,dc=harbor,dc=test'
	password = 'Radius-2026'
	base_dn = 'dc=harbor,dc=test'
	user {
		base_dn = "ou=people,${..base_dn}"
		filter = "(uid=%{%{Stripped-User-Name}:-%{User-Name}})"
	}
	group {
		base_dn = "ou=groups,${..base_dn}"
		filter = '(objectClass=groupOfNames)'
		name_attribute = cn
		membership_filter = "(member=%{control:LDAP-UserDn})"
		cacheable_name = no
		cacheable_dn = no
	}
	options {
		chase_referrals = no
		res_timeout = 5
		srv_timelimit = 3
		net_timeout = 2
	}
	tls {
		ca_file = ${certdir}/lab/ca.crt
		require_cert = 'demand'
	}
	pool {
		start = 1
		min = 1
		max = ${thread[pool].max_servers}
		spare = 2
		uses = 0
		retry_delay = 5
		lifetime = 0
		idle_timeout = 60
	}
}
CONF
ln -sf ../mods-available/ldap $R/mods-enabled/ldap
for s in default inner-tunnel; do
  f=$R/sites-available/$s
  grep -q '^[[:space:]]*&Auth-Type := ldap' $f || sed -i -E 's/^(\s*)-ldap$/\1ldap\n\1if ((ok || updated) \&\& User-Password \&\& !control:Auth-Type) {\n\1\tupdate control {\n\1\t\t\&Auth-Type := ldap\n\1\t}\n\1}/' $f
  sed -i -E '/^\s*#\s*Auth-Type LDAP \{/,/^\s*#\s*\}/ s/^(\s*)#/\1/' $f
done
cat > $R/policy.d/harbor <<'CONF'
harbor_device_role {
	if (LDAP-Group == "netadmins") {
		update reply {
			&Management-Privilege-Level := 15
		}
	}
	elsif (LDAP-Group == "netviewers") {
		update reply {
			&Management-Privilege-Level := 1
		}
	}
	else {
		reject
	}
}
harbor_desk_vlan {
	if (LDAP-Group == "contractors") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "30"
		}
	}
	elsif (LDAP-Group == "staff") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "10"
		}
	}
	else {
		reject
	}
}
CONF
grep -q harbor_device_role $R/sites-available/default || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tif (!\&EAP-Message) {\n\t\tharbor_device_role\n\t}/' $R/sites-available/default
grep -q harbor_desk_vlan $R/sites-available/inner-tunnel || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tharbor_desk_vlan/' $R/sites-available/inner-tunnel
systemctl restart freeradius
```

`aaa-office-radius-directory` explains each line. Then test it on radius2 itself:

```bash on:radius2
radtest alice Alice-2026 127.0.0.1 0 testing123
radtest bob Bob-2026 127.0.0.1 0 testing123
radtest carol Carol-2026 127.0.0.1 0 testing123
```

### What happened

radius2 gives the answers radius1 gave in the last lab. alice's, from a capture of this lab:

```text
Received Access-Accept Id 48 from 127.0.0.1:1812 to 127.0.0.1:48509 length 44
	Message-Authenticator = 0x66a7762ef7485bef6e8ed9ea7130dee8
	Management-Privilege-Level = 15
```

Look for `= 1` for bob and an Access-Reject for carol. Each reply carries a `Message-Authenticator`:
radius2 signs what it sends, as radius1 does.

So no to the prediction: both servers ask ldap1 at every login, so the change reaches both.

```quiz
question: "radius1 kept a users file of its own and radius2 read the directory. What goes wrong when someone leaves?"
choices:
  - text: "They are removed from the directory but can still log in whenever r1 asks radius1"
    correct: true
    why: "Two lists drift apart; the directory change reaches only the server that reads it."
  - text: "Nothing: r1 always asks both servers and takes the stricter answer"
    why: "r1 takes the first answer it gets, from the first server that answers."
  - text: "radius2 copies radius1's users file at every login"
    why: "RADIUS servers don't share users with each other; that is why both read one directory."
```

## Part 2 — r1 fails over

### The idea

r1 lists radius1 first and radius2 second, each with a 3-second timeout. While radius1 answers, nothing
changes. When radius1 is silent, r1 sends the request, waits 3 seconds, and only then asks radius2.

```show
title: "radius1 is stopped: alice logs in to r1"
text: "Step through one login while radius1's FreeRADIUS is stopped."
simplifies: "One try per server; the SSH exchange from noc1 and radius2's directory lookups are left out. 3 s is the timeout in r1's file, not a measurement."
simulate:
  - caption: "pam_radius sends alice's Access-Request to the first server in its file, radius1. FreeRADIUS there is stopped."
    send:
      - {path: [r1, sw2, radius1], label: "Access-Request: alice", drop: "no answer"}
    ports: {radius1:eth1: {text: stopped, tone: bad}}
  - caption: "No answer. r1 waits the 3-second timeout from its file before it gives up on radius1."
    ports: {r1:eth2: {text: "waiting 3 s", tone: warn}}
  - caption: "pam_radius sends the same login to the next server in its file."
    send:
      - {path: [r1, sw2, radius2], label: "Access-Request: alice"}
  - caption: "radius2 reads the same directory, so it gives the answer radius1 would have."
    send:
      - {path: [radius2, sw2, r1], label: "Access-Accept, level 15", color: "#2b8a3e"}
    ports: {r1:eth2: {text: "alice: 15", tone: ok}}
  - caption: "Outcome: alice is in. The timeout alone adds 3 seconds; the whole login took 8 to 10 seconds in the lab's captures. An Access-Reject from radius2 would have ended the attempt the same way."
```

**Predict.** With radius1 stopped, how much longer than usual does alice's login take? And if radius1
answers with an Access-Reject, does r1 still ask radius2?

**Task 2.** On r1, list both servers, in order:

```bash on:r1
printf '10.60.0.11 r1-lab-secret 3\n10.60.0.12 r1-lab-secret 3\n' > /etc/pam_radius_auth.conf
chmod 600 /etc/pam_radius_auth.conf
cat /etc/pam_radius_auth.conf
```

- Each line is address, shared secret and timeout in seconds; the order of the lines is the order r1
  asks.
- `r1-lab-secret` is the secret both servers' `clients.conf` have for r1 (10.60.0.1).

**Explore in the Runs tab.** After Task 2, each run logs alice in to r1 from noc1 and prints how long the
login took. Run once with the lever **radius1's FreeRADIUS** on **up**, and pin it. Switch to **stopped**
and run again. Compare the two `login took … ms` lines: the difference is r1's wait for radius1. Set the
lever back to **up** before you go on, because Tasks 3 and 4 need radius1.

### What happened

r1's file now lists both servers, in order:

```text
10.60.0.11 r1-lab-secret 3
10.60.0.12 r1-lab-secret 3
```

Both runs should end with `alice on r1: logged in, privilege 15`. In this lab's captures (Dec 25), logins
with both servers up took 370 to 937 ms; with radius1 stopped, 8078 to 10364 ms.

<details class="deeper"><summary>Going deeper: one slow login on the wire</summary>

A packet trace on r1 (UDP 1812, any interface) during one such login, 8190 ms long, shows one try at
each server:

```text
06:06:05.277132 eth2  Out IP 10.60.0.1.56742 > 10.60.0.11.1812: RADIUS, Access-Request (1), id: 0x49 length: 105
06:06:08.294928 eth2  Out IP 10.60.0.1.56742 > 10.60.0.12.1812: RADIUS, Access-Request (1), id: 0x8d length: 105
06:06:08.331155 eth2  In  IP 10.60.0.12.1812 > 10.60.0.1.56742: RADIUS, Access-Accept (2), id: 0x8d length: 44
```

The 3 seconds between the first two lines are r1's timeout; radius2 answered 36 ms later. The rest of the
wait isn't on port 1812: r1 also sends accounting for each SSH session to UDP 1813, which this trace
leaves out.

</details>

For the second half of the prediction: no. A reject is an answer, so pam_radius
stops there. Failover covers a server that is down, not a server that says no.

You can see which server answered on r1's path to the servers: open **Capture** on `r1 eth2` with the
**RADIUS** preset while you run. With radius1 stopped, an Access-Request to 10.60.0.11 gets no reply, and
the next one goes to 10.60.0.12.

```quiz
question: "radius1 is stopped. Ten people log in to r1 in the next minute. What does each of them see?"
choices:
  - text: "Each waits several seconds longer, because r1 tries radius1 first on every login"
    correct: true
    why: "Nothing in r1's file changes, so each login tries radius1 first; the Runs tab shows the wait on every run while radius1 is stopped."
  - text: "Only the first waits; r1 then asks radius2 first"
    why: "The order is the order of the file. Skipping a dead server needs a client that tracks server state, for example with Status-Server (RFC 5997)."
  - text: "They are refused until radius1 is back"
    why: "radius2 answers, and its answer counts the same as radius1's."
```

## Part 3 — Every request signed

### The idea

Each server's `clients.conf` has `require_message_authenticator = no` for r1 and sw1, left over from a
switch that couldn't sign its requests. Setting it to `yes` makes FreeRADIUS discard any request from that
client without a Message-Authenticator. The real clients already sign: pam_radius 3.0.0 adds the attribute
to its requests (pam_radius source), and an 802.1X request carries Extensible Authentication Protocol (EAP) messages, which RFC 3579 already
requires to be signed (RFC 3579 §3.2). The lab's `radius-probe` on sw1 sends one Access-Request with sw1's
secret, signed or, with `--no-ma`, unsigned, the way an old client or a forger would.

```show
title: "RADIUS requests arriving at radius1"
text: "Live. Run the radius-probe lines on sw1 and watch which requests get an answer."
live:
  link: radius1:eth1
  filter: RADIUS
  match: Access
```

**Predict.** After the change, what does `radius-probe` print for the unsigned request: an Access-Reject,
or nothing at all?

**Task 3.** On radius1, require a Message-Authenticator from r1 and sw1, and restart:

```bash on:radius1
R=/etc/freeradius/3.0
sed -i -E 's/^(\s*)require_message_authenticator = no$/\1require_message_authenticator = yes/' $R/clients.conf
grep -n require_message_authenticator $R/clients.conf
systemctl restart freeradius
```

Do the same on radius2:

```bash on:radius2
R=/etc/freeradius/3.0
sed -i -E 's/^(\s*)require_message_authenticator = no$/\1require_message_authenticator = yes/' $R/clients.conf
grep -n require_message_authenticator $R/clients.conf
systemctl restart freeradius
```

Then, on sw1, send alice's login to each server without and with a signature:

```bash on:sw1
radius-probe 10.60.0.11 alice Alice-2026 --no-ma
radius-probe 10.60.0.11 alice Alice-2026
radius-probe 10.60.0.12 alice Alice-2026 --no-ma
radius-probe 10.60.0.12 alice Alice-2026
```

### What happened

The unsigned request gets nothing back. From a capture of this lab, against radius1:

```text
10.60.0.11: no answer in 3 s (request without Message-Authenticator)
```

The signed one should get `Access-Accept (request with Message-Authenticator)`; the check asks for both, on
each server.

That is the answer to the prediction: nothing at all. A reply would tell the sender something, and an
Access-Reject is the very packet BlastRADIUS starts from. In the live card, you should see the unsigned
request arrive at radius1 and nothing go back.

Log in to r1 from noc1 once more (`try-login alice Alice-2026 r1 "show running-config"`): it still works,
because pam_radius signs. On the reply side, the servers sign theirs too, as the `Message-Authenticator`
line in Part 1's Accept shows. pam_radius has its own `require_message_authenticator` option to refuse
replies without one (pam_radius source); the lab leaves it off.

```show
title: "What happened: unsigned requests get no answer"
text: "Step through Task 3's probes from sw1, then r1's login, after both servers require a Message-Authenticator."
simulate:
  - caption: "Task 3 sets require_message_authenticator = yes for r1 and sw1 in clients.conf on radius1 and radius2, and restarts both."
    ports: {radius1:eth1: {text: signed only, tone: info}, radius2:eth1: {text: signed only, tone: info}}
  - caption: "radius-probe --no-ma sends alice's Access-Request from sw1 with sw1's secret but no Message-Authenticator. radius1 discards it and sends nothing back; the probe prints no answer in 3 s."
    send: [{path: [sw1, r1, sw2, radius1], label: "Access-Request, no MA", color: "#c92a2a", drop: discarded}]
  - caption: "The same request, signed, is processed as before, and the check expects an Access-Accept."
    send: [{path: [sw1, r1, sw2, radius1], label: "Access-Request + MA"}, {path: [radius1, sw2, r1, sw1], label: Access-Accept, color: "#2b8a3e", at: 2.2}]
  - caption: "radius2 has the same rule: the unsigned probe gets nothing, the signed one an answer."
    send: [{path: [sw1, r1, sw2, radius2], label: "Access-Request, no MA", color: "#c92a2a", drop: discarded}, {path: [sw1, r1, sw2, radius2], label: "Access-Request + MA", at: 2.2}, {path: [radius2, sw2, r1, sw1], label: Access-Accept, color: "#2b8a3e", at: 4.4}]
  - caption: "alice logs in to r1 from noc1 again. pam_radius on r1 signs its request, so radius1 answers and the login still works."
    send: [{path: [noc1, sw2, r1], label: try-login alice}, {path: [r1, sw2, radius1], label: "Access-Request + MA", at: 1.6}, {path: [radius1, sw2, r1], label: Access-Accept, color: "#2b8a3e", at: 3.0}]
```

```quiz
question: "radius1 requires a Message-Authenticator from sw1. What can someone on the UDP path between sw1 and radius1 still do?"
choices:
  - text: "Read the user names and reply attributes"
    correct: true
    why: "Message-Authenticator signs the packet; it encrypts nothing. Hiding them takes RadSec."
  - text: "Forge an Access-Accept with an MD5 collision"
    why: "The collision needs the server to answer a request the attacker changed; radius1 drops any request from sw1 without a valid Message-Authenticator, so there is no reply to rewrite."
  - text: "Read the shared secret from the signature"
    why: "The secret is the HMAC's key and never travels in the packet."
```

## Part 4 — RadSec for sw1

### The idea

hostapd on sw1 sends RADIUS over UDP. Rather than change it, sw1 gets a small FreeRADIUS of its own on
127.0.0.1. hostapd asks it, with a local secret, and it forwards each request to radius1 over RadSec, or
to radius2 if radius1 fails. The UDP part never leaves sw1. On radius1 and radius2 you add a listener on
TCP 2083 that requires a client certificate, and a client entry for sw1 with `proto = tls`. The
certificates come from the office CA on ldap1: sw1's is a client certificate for `sw1.harbor.test`.

```show
title: "One desk login, through sw1's RadSec proxy"
text: "Step through how hostapd's request reaches radius1 after Task 4."
simplifies: "The TLS handshake is one step and the EAP round trips one message; radius2, the proxy's second home server, is left out."
scene:
  type: ladder
  from: "aaa-office-radius-resilient Task 4 solution and check (FreeRADIUS 3.2, RFC 6614)"
  parties: [{hostapd: "sw1 hostapd"}, {proxy: "sw1 proxy :1812"}, {radius1: "radius1 :2083"}]
simulate:
  - caption: "The proxy opens TCP to radius1 port 2083 and starts TLS. radius1 shows its certificate; the proxy checks it is radius1.harbor.test."
    send: [{from: proxy, to: radius1, label: "TLS: certificates"}]
  - caption: "The proxy shows sw1's client certificate. radius1 requires one from the office CA, and finds sw1 in its radsec clients."
    send: [{from: radius1, to: proxy, label: "TLS established"}]
    mark: {radius1: "client sw1 (tls)"}
  - caption: "hostapd sends its Access-Request over UDP to 127.0.0.1, signed with the local secret."
    send: [{from: hostapd, to: proxy, label: "Access-Request (UDP, local)"}]
  - caption: "The proxy forwards it inside the TLS connection, secret radsec. Nobody on the wire can read or change it."
    send: [{from: proxy, to: radius1, label: "Access-Request (in TLS)"}]
  - caption: "radius1 answers through the same connection, and the proxy passes the answer back to hostapd."
    send: [{from: radius1, to: proxy, label: "Access-Accept (in TLS)"}, {from: proxy, to: hostapd, label: "Access-Accept (UDP, local)"}]
  - caption: "Outcome: between sw1 and the server room, sw1's RADIUS is TLS on TCP 2083 only."
    mark: {hostapd: {text: "via 127.0.0.1", tone: ok}}
```

**Predict.** Someone on the sw1–r1 cable captures sw1's RADIUS after this task. Which port do they see,
and can they read carol's user name?

**Task 4.** On radius1, add the RadSec listener and its one client, sw1:

```bash on:radius1
R=/etc/freeradius/3.0
cat > $R/sites-available/radsec <<'CONF'
listen {
	ipaddr = *
	port = 2083
	type = auth
	proto = tcp
	virtual_server = default
	clients = radsec
	limit {
		max_connections = 16
		lifetime = 0
		idle_timeout = 600
	}
	tls {
		private_key_file = ${certdir}/lab/server.key
		certificate_file = ${certdir}/lab/server.crt
		ca_file = ${certdir}/lab/ca.crt
		tls_min_version = "1.2"
		tls_max_version = "1.3"
		require_client_cert = yes
	}
}
clients radsec {
	client sw1 {
		ipaddr = 10.60.1.2
		proto = tls
		secret = radsec
		shortname = sw1-radsec
	}
}
CONF
ln -sf ../sites-available/radsec $R/sites-enabled/radsec
systemctl restart freeradius
```

- `proto = tcp` with a `tls` section makes the listener RadSec; `virtual_server = default` sends what
  arrives to the same policy as UDP requests.
- `clients = radsec`: only the clients in that list may use this listener, and `proto = tls` there means
  sw1 may come in only over TLS.
- `require_client_cert = yes`: no certificate from the office CA, no connection.

Do the same on radius2: paste the block above into radius2's terminal. Each server uses its own
`server.crt`, for `radius1.harbor.test` or `radius2.harbor.test`.

Then on sw1, fetch sw1's certificate, start the local proxy and point hostapd at it:

```bash on:sw1
R=/etc/raddb
install -d -m 750 $R/certs/lab
for i in $(seq 30); do
  curl -fs -o $R/certs/lab/ca.crt http://ldap1:8001/sw1/ca.crt && \
  curl -fs -o $R/certs/lab/sw1.crt http://ldap1:8001/sw1/sw1.harbor.test.crt && \
  curl -fs -o $R/certs/lab/sw1.key http://ldap1:8001/sw1/sw1.harbor.test.key && break
  sleep 1
done
chown -R root:radius $R/certs/lab; chmod 640 $R/certs/lab/sw1.key
rm -f $R/sites-enabled/* $R/mods-enabled/eap
cat > $R/clients.conf <<'CONF'
client hostapd {
	ipaddr = 127.0.0.1
	secret = sw1-local-secret
	require_message_authenticator = yes
}
CONF
cat > $R/proxy.conf <<'CONF'
proxy server {
	default_fallback = no
}
home_server radius1 {
	ipaddr = 10.60.0.11
	port = 2083
	type = auth
	proto = tcp
	secret = radsec
	status_check = none
	tls {
		private_key_file = ${certdir}/lab/sw1.key
		certificate_file = ${certdir}/lab/sw1.crt
		ca_file = ${certdir}/lab/ca.crt
		check_cert_cn = radius1.harbor.test
	}
}
home_server radius2 {
	ipaddr = 10.60.0.12
	port = 2083
	type = auth
	proto = tcp
	secret = radsec
	status_check = none
	tls {
		private_key_file = ${certdir}/lab/sw1.key
		certificate_file = ${certdir}/lab/sw1.crt
		ca_file = ${certdir}/lab/ca.crt
		check_cert_cn = radius2.harbor.test
	}
}
home_server_pool radsec {
	type = fail-over
	home_server = radius1
	home_server = radius2
}
realm radsec {
	auth_pool = radsec
}
CONF
cat > $R/sites-enabled/radsec-proxy <<'CONF'
server radsec-proxy {
	listen {
		ipaddr = 127.0.0.1
		port = 1812
		type = auth
	}
	authorize {
		update control {
			&Proxy-To-Realm := radsec
		}
	}
	authenticate {
	}
}
CONF
mkdir -p /var/log/radius; chown radius:radius /var/log/radius
pkill radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done; radiusd -l /var/log/radius/radius.log
sed -i -e 's/^auth_server_addr=10.60.0.11$/auth_server_addr=127.0.0.1/' -e 's/^auth_server_shared_secret=sw1-lab-secret$/auth_server_shared_secret=sw1-local-secret/' \
  -e '/^# second server/,/^auth_server_shared_secret=/d' /etc/hostapd/sw1.conf
pkill hostapd_cli; pkill hostapd; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd -dd /etc/hostapd/sw1.conf > /var/log/hostapd.log 2>&1 &
sleep 1; hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh
```

The `for` loop waits, for up to 10 seconds, until the old `radiusd` has exited, so the new one does not start while the old one still holds its port or socket.

- `home_server`: a server this proxy forwards to. `proto = tcp` with a `tls` section is RadSec;
  `check_cert_cn` makes sure the far end is the server it claims to be.
- `home_server_pool … type = fail-over`: radius1 first, radius2 only if radius1 fails.
- `realm radsec` and `Proxy-To-Realm := radsec`: every request that reaches the proxy goes to that pool.
- The `sed` line points hostapd at 127.0.0.1 with the local secret, and hostapd restarts with its
  port script, as sw1's start-up does.

Check it from sw1, through the proxy, and look at sw1's connections:

```bash on:sw1
echo "User-Name=alice,User-Password=Alice-2026,Message-Authenticator=0x00" | radclient -t 5 127.0.0.1 auth sw1-local-secret
ss -tn state established "( dport = :2083 )"
```

- `radclient` sends one request built from the attribute list on its input; `Message-Authenticator=0x00`
  asks it to compute and add the signature.
- `ss -tn state established "( dport = :2083 )"`: sw1's open TCP connections to a port 2083.

### What happened

`radclient` should print an Access-Accept: hostapd's path, through the proxy, works. hostapd now asks
the proxy:

```text
auth_server_addr=127.0.0.1
auth_server_port=1812
auth_server_shared_secret=sw1-local-secret
```

radius1's log shows the TLS connection arrive on 2083 and the login come in through it, from the client
entry `sw1-radsec`:

```text
Thu Dec 24 10:52:01 2026 : Info:  ... adding new socket auth from client (10.60.1.2, 57577) -> (*, 2083, virtual-server=default)
Thu Dec 24 10:52:01 2026 : Auth: (1) Login OK: [alice] (from client sw1-radsec port 0)
Thu Dec 24 10:52:31 2026 : Info:  ... shutting down socket auth from client (10.60.1.2, 57577) -> (*, 2083, virtual-server=default)
```

In that capture the connection closed 30 seconds after the login, so run `ss` right after `radclient`: it
should list a connection from sw1 to `10.60.0.11:2083`, the TLS session that carries it. To see it on the wire, open
**Capture** on `sw1 eth1`: after this task sw1's RADIUS is TCP port 2083 and TLS application data, with
no RADIUS on UDP 1812. That answers the prediction: port 2083, and the user name is inside TLS.

For a desk login, run `wpa_cli -i eth1 reauthenticate` on pc1. The EAP exchange still ends at radius1,
only now through the proxy.

```quiz
question: "Why does radius1 require a certificate from sw1, when a shared secret worked before?"
choices:
  - text: "TLS needs each side to prove who it is, and RFC 6614 makes certificates the required way"
    correct: true
    why: "The secret is fixed to radsec under TLS, so it proves nothing; the client certificate from the office CA does."
  - text: "Because the secret radsec is too short"
    why: "radsec is the same for every RadSec client; it was never meant to be secret (RFC 6614 §2.3)."
  - text: "The certificate encrypts the user's password"
    why: "TLS encrypts the whole connection; the certificate authenticates the switch."
```

## Part 5 — When the directory is down

### The idea

Two RADIUS servers protect the office from losing one of them. They don't protect it from losing what
both read: ldap1. Here is what radius1 answers while ldap1's `slapd` is stopped, from this lab's capture
(radius1 with radclient, the command explained below):

```text
(0) -: Expected Access-Accept got Access-Reject
Sent Access-Request Id 160 from 0.0.0.0:54230 to 127.0.0.1:1812 length 63
Received Access-Reject Id 160 from 127.0.0.1:1812 to 127.0.0.1:54230 length 38
1120 ms
```

<details class="deeper"><summary>Going deeper: radius1's log for that reject</summary>

```text
Error: rlm_ldap (ldap): Bind with cn=radius,ou=services,dc=harbor,dc=test to ldaps://ldap1:636 failed: Can't contact LDAP server
Error: rlm_ldap (ldap): Failed to reconnect (0), no free connections are available
Auth: (0) Invalid user (ldap: Failed performing search: Can't contact LDAP server): [alice] (from client localhost port 0)
Auth: (0) Login incorrect (ldap: Failed performing search: Can't contact LDAP server): [alice] (from client localhost port 0)
```

</details>

The `ldap` module returns `fail`, `authorize` stops, and radius1 sends an Access-Reject, about a second
later. radius2 reads the same directory and answers the same. For r1, an Access-Reject means
`default=die`: refused, stop. So r1's emergency account, which `pam_unix` checks only after silence, never
gets a turn. In the same capture, from noc1:

```text
alice@r1: 2749 ms: alice@r1: Permission denied (password,keyboard-interactive).
emergency@r1: 2732 ms: emergency@r1: Permission denied (password,keyboard-interactive).
```

Nobody gets in, not even the account kept for the day the servers can't help.

<details class="deeper"><summary>Going deeper: two fixes, and the one this lab can build</summary>

There are two fixes, and a real office wants both:

- **A second directory server.** rlm_ldap's `server` may be given more than once; the stock
  `mods-available/ldap` shows two `server =` lines and says "See OpenLDAP documentation for the
  behavioral semantics of specifying more than one host". With a replica of the directory, losing ldap1
  stops nothing. This lab has one directory server, so it can't show that.
- **Silence instead of a wrong answer.** If the directory can't be read, the server should not answer at
  all. FreeRADIUS has a policy for exactly that, in `policy.d/control`: "If you want the server to pretend
  that it is dead, then use the "do_not_respond" policy." It sets `Response-Packet-Type := Do-Not-Respond`.
  Then r1 hears nothing from radius1, nothing from radius2, and does what it does when both are down: it
  falls through to its local account.

</details>

This Task builds the second fix, the stock `do_not_respond` policy.

<details class="deeper"><summary>Going deeper: why radius1 must be able to start without ldap1</summary>

One more setting matters on that day. In `aaa-office-radius-directory`, Task 1 set the ldap pool's
`start = 1`, and the stock comment says what that means: "If the server cannot create specified number of
connections during instantiation it will exit. Set to 0 to allow the server to start without the directory
being available." In this lab's capture, a restart of radius1 while ldap1 was down failed:

```text
rlm_ldap (ldap): Bind with cn=radius,ou=services,dc=harbor,dc=test to ldaps://ldap1:636 failed: Can't contact LDAP server
rlm_ldap (ldap): Opening connection failed (0)
rlm_ldap (ldap): Removing connection pool
/etc/freeradius/3.0/mods-enabled/ldap[1]: Instantiation failed for module "ldap"
```

A server that can't start can't answer once ldap1 is back either.

</details>

```show
title: "ldap1 is down: alice, then the emergency account, log in to r1"
text: "Step through what r1 hears before and after Task 5."
simplifies: "One try per server and per login; the SSH exchange from noc1 is left out. The times are from this lab's capture."
scene:
  type: ladder
  from: "aaa-office-radius-resilient capture, Dec 25, ldap1 slapd stopped"
  parties: [{r1: "r1 (pam_radius)"}, {radius1: "radius1"}, {radius2: "radius2"}, {ldap1: "ldap1"}]
simulate:
  - caption: "Before Task 5. r1 asks radius1 for alice; radius1 can't reach ldap1."
    send: [{from: r1, to: radius1, label: "Access-Request: alice"}, {from: radius1, to: ldap1, label: "search", drop: "can't contact"}]
    mark: {ldap1: {text: "slapd stopped", tone: bad}}
  - caption: "radius1 answers anyway: Access-Reject. For r1 that is default=die, so r1 never asks radius2 and never tries its local password."
    send: [{from: radius1, to: r1, label: "Access-Reject", color: "#c92a2a"}]
    mark: {r1: {text: "refused", tone: bad}}
  - caption: "The emergency account gets the same Access-Reject: nobody gets in."
    send: [{from: r1, to: radius1, label: "Access-Request: emergency"}, {from: radius1, to: r1, label: "Access-Reject", color: "#c92a2a"}]
  - caption: "After Task 5. The ldap module fails, and radius1 says nothing."
    send: [{from: r1, to: radius1, label: "Access-Request: emergency"}]
    mark: {radius1: {text: "says nothing", tone: bad}}
  - caption: "3 s later r1 asks radius2, which says nothing either."
    send: [{from: r1, to: radius2, label: "Access-Request: emergency", drop: "no answer"}]
  - caption: "No server answered: authinfo_unavail, so PAM goes on to pam_unix and r1's local emergency password."
    mark: {r1: {text: "emergency: local", tone: ok}}
  - caption: "Outcome: alice is still refused (r1 has no password for her), the emergency account gets in, and every login waits both timeouts."
```

**Predict.** After Task 5, ldap1 stops again. How long does the emergency login on r1 take now, compared
with the 2.7 seconds of the refusal above?

**Task 5.** On radius1 and on radius2, let the server start without the directory, and stay silent when
it can't read it:

```bash on:radius1
R=/etc/freeradius/3.0; f=$R/sites-available/default
sed -i 's/^\t\tstart = 1$/\t\tstart = 0/' $R/mods-available/ldap
grep -q do_not_respond $f || sed -i -E '0,/^(\s*)ldap$/ s/^(\s*)ldap$/\1ldap {\n\1\tfail = 1\n\1}\n\1if (fail) {\n\1\tdo_not_respond\n\1}/' $f
sed -n '/^authorize {/,/^}/p' $f | grep -v '^\s*#' | grep -v '^\s*$' | sed -n '/-sql/,/Auth-Type := ldap/p'
freeradius -XC | tail -1
systemctl restart freeradius
```

Run the same block on radius2: they are built alike, so a change on one belongs on the other.

- `start = 0`: the pool opens no connection at start, so FreeRADIUS starts even when ldap1 is down, and
  connects when the first request needs it.
- `ldap { fail = 1 }` calls the module as before, but changes what its `fail` code does. FreeRADIUS's
  configurable failover guide: "Normally, when a module fails, the entire section (`authorize`,
  `accounting`, etc.) stops being processed"; `fail = 1` gives the failure a priority instead, so
  `authorize` goes on to the next line (FreeRADIUS 3.2.7, `configurable_failover.rst`).
- `if (fail)` is true when the last module returned `fail`, and `do_not_respond` is the stock policy from
  `policy.d/control`.
- `0,/^(\s*)ldap$/` makes `sed` change only the first line that is just `ldap`, the one in `authorize`,
  not the one inside `Auth-Type LDAP`. `grep -q do_not_respond $f ||` skips the edit if it is already
  there, so the block can run twice.
- Only `default` changes, the server for router logins. Desk logins go through `inner-tunnel`, which still
  answers a reject while ldap1 is down: a desk stays closed, which is the safe side for a port.

Then try it. On ldap1, stop the directory; on radius1, ask once with radclient; on noc1, log in to r1;
then start the directory again:

```bash on:ldap1
systemctl stop slapd
```

```bash on:radius1
echo 'User-Name=alice,User-Password=Alice-2026' | radclient -r 1 -t 4 127.0.0.1 auth testing123
tail -n 4 /var/log/freeradius/radius.log
```

```bash on:noc1
try-login alice Alice-2026 r1 "show running-config"
try-login emergency Emergency-Glass-2026 r1 "show version"
```

```bash on:ldap1
systemctl start slapd
```

- `radclient` is FreeRADIUS's general RADIUS client: it reads attributes from its input, here
  `User-Name` and `User-Password`, sends one packet of the type `auth` (an Access-Request) to the server
  with the secret `testing123`, and prints the reply (radclient(1)). `-r 1` sends it once, with no
  retries; `-t 4` waits 4 seconds for an answer.
- `emergency` / `Emergency-Glass-2026` is r1's local break-glass account (a lab-only test value);
  `aaa-office-break-glass` builds the same idea on dev1.

### What happened

With ldap1 stopped, radclient on radius1 sends its request and gets nothing back; it gives up after its
4 seconds:

```text
Sent Access-Request Id 185 from 0.0.0.0:32879 to 127.0.0.1:1812 length 63
4123 ms
```

radius2 answered the same way: no reply.

<details class="deeper"><summary>Going deeper: radius1's log during the outage</summary>

radius1's log still records the decision, but nothing goes out on the wire:

```text
Error: rlm_ldap (ldap): Opening connection failed (0)
Error: rlm_ldap (ldap): Last connection attempt failed, waiting 5 seconds before retrying
Auth: (0) Rejected in post-auth: [alice] (from client localhost port 0)
Auth: (0) Login incorrect: [alice] (from client localhost port 0)
```

`waiting 5 seconds before retrying` is the pool's `retry_delay = 5`.

</details>

And from noc1:

```text
alice@r1: 17613 ms: alice@r1: Permission denied (password,keyboard-interactive).
emergency@r1: 7151 ms: FRRouting 10.4.1_git (r1) on Linux(6.8.0-163-generic).
```

That answers the prediction: the emergency account gets in, after about 7 seconds instead of a refusal in
2.7. alice waits longer and is still refused, because r1 has no local password for her. With `start = 0`,
a restart of radius1 during the outage now works too: `systemctl is-active freeradius` says `active` and
the log ends with `Ready to process requests`. When slapd is back, the next request from radius1 gets an
Access-Accept again.

```quiz
question: "ldap1 is down and both RADIUS servers send Access-Reject. Why can't r1's emergency account log in?"
choices:
  - text: "A reject is an answer: default=die ends the login before pam_unix is tried"
    correct: true
    why: "r1 falls through to its local password only on authinfo_unavail, when no server answers. The fix is a server that stays silent when it can't read the directory."
  - text: "pam_unix is not in r1's auth stack"
    why: "It is, right after pam_radius; it just isn't reached."
  - text: "The emergency account's password is in ldap1"
    why: "It is a local account on r1; ldap1 never sees it."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: lab choices that differ from a real office</summary>

- **sw1's proxy.** sw1 keeps hostapd on UDP and runs its own FreeRADIUS as the RadSec client, on
  127.0.0.1 only. The UDP hop never leaves the switch.
- **No Status-Server.** The proxy's home servers have `status_check = none`. Status-Server (RFC 5997)
  would let it probe a server it gave up on and go back to it when it answers again. The lab's capture
  tried it (`status_check = status-server`, `check_interval = 10`, `num_answers_to_alive = 3`) on sw1's
  FreeRADIUS 3.0.27 proxy: with radius1 stopped, the proxy moved to radius2 and logged `Marking home
  server 10.60.0.11 port 2083 as dead`, but more than two minutes after radius1 was back it still sent
  everything to radius2. radius1 does answer Status-Server (`status_server = yes` in its `radiusd.conf`),
  so the lab leaves the setting off rather than teach a recovery it can't show.
- **Certificates.** ldap1 runs the lab's CA and hands each server its key and certificate over a small
  web service on port 8001. That is lab plumbing, not a practice to copy: a real server makes its own key
  and sends only a signing request.
- **Watching for a silent server.** Stopping radius1 slows every login by r1's timeout. Watch for it in each server's
  `radius.log`: a gap in `Login OK` lines on radius1 while radius2's grow.

</details>

## Summary

- You built radius2 from the same directory and the same policy as radius1, so both give the same answer and
  neither holds anything the other lacks.
- Failover is the client's job. r1 waits its timeout for a silent radius1 on every login, then asks radius2;
  a reject is an answer and ends the attempt.
- Plain RADIUS hides only the password. BlastRADIUS showed that someone on the path can turn a reject into
  an accept the client believes, without the shared secret.
- Both servers now require a Message-Authenticator, and drop an unsigned request without any answer.
- RadSec carries sw1's RADIUS inside TLS on TCP port 2083. It encrypts the user names and attributes, and
  both ends prove who they are with certificates.
- Two RADIUS servers don't protect you from losing the directory behind them. By default both then answer
  with a reject, which shuts out even r1's emergency account.
- You made both servers stay silent when the directory can't be read, and able to start without it. The
  emergency account then got in, after about 7 seconds instead of a refusal in 2.7.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Failover | asking the next server in the list when one doesn't answer within its timeout | Failover is the client's job |
| Response Authenticator | an MD5 over the reply and the shared secret, which the client uses to check who sent the reply | What protects a RADIUS packet over UDP |
| BlastRADIUS | the attack that uses an MD5 collision to turn an Access-Reject into a believable Access-Accept | What protects a RADIUS packet over UDP |
| Message-Authenticator | attribute 80, a keyed hash over the whole packet, made with the shared secret | What protects a RADIUS packet over UDP |
| Proxy-State | an attribute a server copies unchanged into its reply, which the attack uses to carry its bytes | What protects a RADIUS packet over UDP |
| RadSec | RADIUS over TLS, on TCP port 2083 | RadSec: RADIUS inside TLS |
| RADIUS proxy | a server that forwards requests to another one; sw1 runs one so that hostapd's UDP never leaves the switch | Part 4 — RadSec for sw1 |
| Home server | a server that a proxy forwards to, here radius1 and then radius2 | Part 4 — RadSec for sw1 |
| Do-not-respond policy | FreeRADIUS's stock policy that makes a server send no reply, as if it were down | Part 5 — When the directory is down |

## Verify

```console
labctl check aaa-office-radius-resilient
```

## Security lens

- **The old exception.** A client left at `require_message_authenticator = no` is the one an attacker
  uses. On each server, `grep -n require_message_authenticator /etc/freeradius/3.0/clients.conf` should
  show `yes` for every client.
- **Forged replies.** RadSec removes the plain path for sw1. r1's requests are signed and the servers
  require that; a client that can should also refuse an unsigned reply (pam_radius's
  `require_message_authenticator`).
- **Who may speak RadSec.** Any certificate from the office CA can open a TLS connection; the `radsec`
  clients list and `check_cert_cn` decide which. Keep the CA's key off the network.


## Further consideration

1. pc1's `wired.conf` checks that the server's certificate is for `radius1.harbor.test` (`domain_match`).
   What happens to carol's desk login if sw1's proxy fails over to radius2, and how would you fix it?
2. r1 waits 3 seconds for a silent radius1. What would you lose by setting 1 second instead?

## Reference

- [RFC 2865: RADIUS](https://www.rfc-editor.org/rfc/rfc2865.html): §2 retries and alternate servers left to
  the client (Introduction), §2.4 "Why UDP?", §3 the Response Authenticator, §5.2 User-Password hiding
- [RFC 2869: RADIUS extensions](https://www.rfc-editor.org/rfc/rfc2869.html): June 2000; §7.1
  Message-Authenticator for requests without a User-Password
- [RFC 3579: RADIUS support for EAP](https://www.rfc-editor.org/rfc/rfc3579.html): §3.2 Message-Authenticator,
  attribute 80, HMAC-MD5 over the whole packet
- [RFC 5997: Status-Server in RADIUS](https://www.rfc-editor.org/rfc/rfc5997.html): probing a server a client
  stopped using
- [RFC 6614: TLS encryption for RADIUS](https://www.rfc-editor.org/rfc/rfc6614.html): §1 roaming, eduroam and
  proxy chains (Introduction), §2.1 TCP port 2083, §2.3 mutual authentication with certificates and the fixed secret
  `radsec`, §8 first implemented as "RADSec" by Open Systems Consultants in Radiator (Introduction)
- [RFC 9765: RADIUS/1.1](https://www.rfc-editor.org/rfc/rfc9765.html): §1 why RADIUS/TLS kept MD5, and why
  that was "likely wrong"
- [BlastRADIUS (blastradius.fail)](https://www.blastradius.fail/) and
  [CVE-2024-3596](https://www.cve.org/CVERecord?id=CVE-2024-3596): the forged Access-Accept and the
  Message-Authenticator and RadSec fixes
- [FreeRADIUS security advisories](https://www.freeradius.org/security/): BlastRADIUS and
  `require_message_authenticator`
- [pam_radius](https://github.com/FreeRADIUS/pam_radius): `pam_radius_auth.conf` (servers tried in order,
  timeout, the next server only when one doesn't respond); the 3.0.0 source (Message-Authenticator on
  requests, `require_message_authenticator` for replies)
- aaa-office lab files (PYITE, Dec 2026): radius1 and radius2's `clients.conf`, sw1's `hostapd` config and
  `radius-probe`, pc1's `wired.conf`, ldap1's CA, and each Task's check
