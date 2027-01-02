# SSE troubleshooting: five tickets at the point of presence

## Introduction

**What this lab is.** A security service edge (SSE) moves a company's web gateway, malware scanner and firewall
into the provider's points of presence (PoPs), and its private applications behind zero trust network access
(ZTNA). When a user reports a problem, the clues are no longer in a box at the branch: they are in the PoP's logs,
and in what each control decided. This lab is practice at reading them, one ticket at a time.

**Where it came from.** The series told the story of each part as it built it; `sse-primer` tells where SSE
itself came from. This lab adds none: it is about the finished service, a month into its life.

**Where this lab fits.** This is the last lesson of the module, after the nine `sse-pop` labs, from
`sse-pop-web-gateway` to `sse-pop-ztna-proxy`. It uses their network and their tools, and asks you to find and
fix what is wrong without turning any control off.

## Before you start

You should have done the whole `sse-pop` series. This lab is its network after the last lab, with every task
done except `sse-pop-protective-dns` (branch 2 asks `web`'s Domain Name System (DNS) server, and there is no
`pdns1`), and with five faults hidden in it. Branch 1 sends its traffic through its WireGuard tunnel to `pop2`, a
point of presence (PoP) that runs the security service edge (SSE): Squid as a web gateway, with Transport Layer
Security (TLS) inspection and a never-decrypt list, c-icap and ClamAV as its malware scanner (tested with the European Institute for Computer Antivirus Research (EICAR) test
file), and an nftables
firewall. Branch 2 still uses `pop1`. Head office's human resources (HR) application is reached from home through OpenZiti, a zero
trust network access (ZTNA) overlay. `sse-reading-web-gateway` and `sse-reading-ztna` help with the ideas.

## Scenario

The security service edge has been in service for a month. Five tickets came in this morning.

| Ticket | From | Says |
|---|---|---|
| 1 | finance, branch 1 | "The quarterly report on `files.example` won't open. The page talks about a certificate. Every other site works." |
| 2 | security team | "Someone at branch 1 opened `www.casino.example` at lunch. Gambling sites are supposed to be blocked." |
| 3 | everyone at branch 1 | "Since the weekend, every page is slow. Branch 2 says theirs are fine." |
| 4 | alice, working from home | "The HR app stopped working after IT rebuilt the head office connector on Friday." |
| 5 | security team | "Our weekly test: the EICAR test file downloaded at branch 1. It should have been blocked." |

| Node | What it is |
|---|---|
| `pc1` | a laptop at branch 1 (`10.1.0.10`); no proxy setting, its web traffic is intercepted at the PoP |
| `br1` | branch 1's router: tunnels to `pop1` and `pop2`, default route into the tunnel to `pop2`, `pop-watch` |
| `pop1`, `pop2` | the two PoPs: Squid, c-icap and ClamAV, WireGuard, nftables; `pop1` also runs the OpenZiti edge router |
| `web` | the Internet's web sites (`www.news.example`, `files.example`, `www.casino.example`, ...) and its DNS server |
| `zctl` | the OpenZiti controller |
| `zconn` | the ZTNA connector at head office, next to the HR app `app` (`10.0.1.10`) |
| `home` | alice's laptop at home, with the OpenZiti tunneler in proxy mode on port 8080 |
| `inet` | the Internet's routers; it is not where the faults are |

Fix each fault where it is, so the service does what the series built: inspect, scan and block, with no
control turned off to make a ticket go away.

## Concepts for this lab

### Which PoP, and what did it do?

Every ticket from branch 1 starts with the same question: which PoP handled the request, and what did it
decide? Squid answers both. Its replies carry a `Via:` header with the PoP's name, and its access log has one
line per request. The header is there because the Hypertext Transfer Protocol (HTTP) standard, Request for
Comments (RFC) 9110, requires it: every proxy must add its own entry, and the standard says the header is for "tracking message forwards, avoiding request loops, and identifying the protocol
capabilities of senders" ([RFC 9110 §7.6.3](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.6.3)). The series set a log format that adds the TLS server name the laptop asked for (the Server Name
Indication, SNI) and Squid's TLS decision:

| Field | Example | Says |
|---|---|---|
| source | `10.1.0.10` | who asked (a branch laptop, through the tunnel) |
| result/status | `TCP_MISS/200`, `TCP_DENIED/403` | what Squid did, and the status the laptop got |
| Uniform Resource Locator (URL) | `https://www.news.example/` | what was asked for |
| `sni=` | `www.bank.example` | the name in the TLS hello |
| `tls=` | `bump`, `splice`, `-` | decrypted and inspected, passed through unopened, or plain Hypertext Transfer Protocol (HTTP) |

### Two certificate checks, not one

When the PoP decrypts a site (bumps it), there are two TLS connections. TLS's own rules say so: a middlebox that
terminates TLS must behave as a compliant server to the client and as a compliant client to the server,
"including verifying the original server's certificate" ([RFC 8446 §9.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-9.3)).

The laptop checks the certificate the PoP
made for it, signed by the Harbor PoP Inspection certificate authority (CA). The PoP checks the site's own
certificate against the roots it trusts: the file named by `tls_outgoing_options cafile=` in Squid's
configuration, and the system's own trusted CAs unless `default-ca=off` (squid-cache.org,
`tls_outgoing_options`). If that check fails, the default is that "server certificate errors terminate the
transaction" (squid-cache.org, `sslproxy_cert_error`), so the page never reaches the laptop; you may see an error
page from the proxy instead (this lab's runs didn't capture one). So a "certificate" message on one site can come from either connection. The issuer the laptop
sees, and Squid's own log and error page, tell them apart.

### Category lists match exact text

A `dstdomain` list matches names, character by character: `.casino.example` matches every name under
`casino.example` (squid-cache.org, `acl`). The rule that uses the list, its place among the `http_access` rules,
and the list's own lines all decide whether a request is refused, so read all three.

### Where delay hides

A path through a PoP has several places a queue can sit: each router's interfaces, and the tunnel interfaces at
both ends. `tc qdisc show` lists the queueing disciplines on every interface of a node, including a WireGuard
interface, which is a network device like any other (`tc(8)`). The series put a delay on purpose: in
`sse-pop-two-pops`, branch 1's tunnel packets to `pop2` wait 20 milliseconds (ms) each way, to stand for
distance. Ping each hop from the branch to find where time is added, then read the queues on that node.

### Attributes and roles in OpenZiti

OpenZiti policies don't name identities one by one. An identity has attributes, and a policy lists roles: `#staff`
matches every identity with the attribute `staff` (openziti.io, policies). A Bind policy says who may host a
service, a Dial policy who may use it. When an identity with a matching Bind policy runs a tunneler in host mode,
the controller lists a terminator for the service. With no terminator, nobody can dial the service, however right
the Dial side is (openziti.io, services).

### Following a download to the scanner

Squid sends each download to the Internet Content Adaptation Protocol (ICAP) service named by an `icap_service`
line (Request for Comments (RFC) 3507): the line names the service's address and port, and what Squid does when
the service can't be used (squid-cache.org, `icap_service`). c-icap logs every request it gets in its access
log, so a download Squid logged with no `RESPMOD` line at the same time in c-icap's log was never scanned.

| Question | Where | Command |
|---|---|---|
| Which PoP answered? | `pc1` | `curl -s -D - -o /dev/null http://www.news.example/ \| grep Via` |
| Which certificate does the laptop see? | `pc1` | `openssl s_client -connect files.example:443 -servername files.example </dev/null \| grep issuer=` |
| What did Squid decide? | PoP | `tail /var/log/squid/access.log` |
| Which roots does Squid trust? | PoP | `grep tls_outgoing_options /etc/squid/conf.d/*.conf`, then the file it names |
| What do the category lists say? | PoP | `ls /etc/squid/categories`, `cat` each list |
| Where is time added? | `pc1`, `br1` | `ping` each hop; `traceroute -I -n 192.0.2.11` |
| Which queues does a node have? | any | `tc qdisc show` |
| Does the service have a terminator? | `zctl` | `ziti edge list terminators` |
| What attributes does an identity have? | `zctl` | `ziti edge list identities` |
| Which roles does a policy want? | `zctl` | `ziti edge list service-policies` |
| Did the scanner see the download? | PoP | `tail /var/log/c-icap/access.log` |
| Where does Squid send downloads? | PoP | `grep icap /etc/squid/conf.d/*.conf` |

## How to work a ticket

```mermaid
flowchart TD
  A["Reproduce it from<br/>the user's laptop"] --> B["Which PoP answered?<br/>(Via:, the tunnel in use)"]
  B --> C["What did that PoP decide?<br/>(access log: status, tls=)"]
  C -->|"decided wrong"| C1["its configuration:<br/>lists, roots, ICAP service"]
  C -->|"decided right, still wrong"| D["the path: delay, drops,<br/>queues on each hop"]
  A -->|"ZTNA"| E["controller: terminators,<br/>identities, policies"]
```

### What healthy output looks like

These are real outputs from one run of this lab on Dec 25, 2026, with every ticket's fix in place. Through `pop2`,
`pc1`'s plain web request carries `pop2`'s name:

```text
Via: 1.1 pop2 (squid/6.13)
```

`pc1` then asked for the news site over HTTP Secure (HTTPS), asked for the gambling site, and got `403`:

```text
403
```

A bumped site shows the PoP's CA to the laptop; a spliced one shows its own root. The first line is
`www.news.example` (bumped), the second `www.bank.example` (spliced):

```text
issuer=O=Harbor Freight Lines, CN=Harbor PoP Inspection CA
issuer=O=Example Trust Services, CN=Example Web Root CA
```

`pop2`'s access log for those requests, then the test file and the report from `files.example`: the news site
bumped, the gambling site denied, the bank spliced, the test file refused (`403`) and the report delivered:

```text
1798185097.700 10.1.0.10 NONE_NONE/000 CONNECT 192.0.2.11:443 sni=www.news.example tls=bump
1798185097.702 10.1.0.10 TCP_MISS/200 GET https://www.news.example/ sni=www.news.example tls=bump
1798185097.838 10.1.0.10 TCP_DENIED/403 GET http://www.casino.example/ sni=- tls=-
1798185109.501 10.1.0.10 NONE_NONE/000 CONNECT 192.0.2.11:443 sni=www.news.example tls=bump
1798185121.918 10.1.0.10 NONE_NONE/000 CONNECT 192.0.2.12:443 sni=www.bank.example tls=splice
1798185121.967 10.1.0.10 TCP_TUNNEL/200 CONNECT www.bank.example:443 sni=www.bank.example tls=splice
1798185133.958 10.1.0.10 TCP_MISS/403 GET http://files.example/eicar.com sni=- tls=-
1798185134.101 10.1.0.10 TCP_MISS/200 GET http://files.example/report.txt sni=- tls=-
```

The scanner logs a `RESPMOD` for each response it is sent: `204` when it changed nothing, `200` when it sent back
a changed response, here the block page for the test file:

```text
25/Dec/2026:07:51:37 +0000, 127.0.0.1 127.0.0.1 RESPMOD avscan?allow204=on&sizelimit=off&mode=simple 204
25/Dec/2026:07:52:13 +0000, 127.0.0.1 127.0.0.1 RESPMOD avscan?allow204=on&sizelimit=off&mode=simple 200
25/Dec/2026:07:52:14 +0000, 127.0.0.1 127.0.0.1 RESPMOD avscan?allow204=on&sizelimit=off&mode=simple 204
```

The distance on `inet`'s link to `pop2` (`tc qdisc show dev eth4` in `inet`'s Linux shell): a priority queue, with
a 20 ms delay on the band the tunnel's packets use:

```text
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 20ms seed 5179318761522049370
```

Through `pop2`, `pc1`'s pings take about 42 ms, and an HTTPS page about 0.19 seconds (`curl`'s connect, TLS and
total times):

```text
rtt min/avg/max/mdev = 41.415/42.089/43.097/0.726 ms
connect=0.084927 tls=0.140921 total=0.194580
```

On `zctl`, the HR service has a terminator on `pop1`, put there by the connector:

```text
╭───────────────────────┬─────────┬────────┬─────────┬───────────────────────┬──────────┬──────┬────────────┬──────────────╮
│ ID                    │ SERVICE │ ROUTER │ BINDING │ ADDRESS               │ IDENTITY │ COST │ PRECEDENCE │ DYNAMIC COST │
├───────────────────────┼─────────┼────────┼─────────┼───────────────────────┼──────────┼──────┼────────────┼──────────────┤
│ Du0Nzi5aykHnuuT674i0L │ hr-app  │ pop1   │ edge    │ Du0Nzi5aykHnuuT674i0L │          │    0 │ default    │            0 │
╰───────────────────────┴─────────┴────────┴─────────┴───────────────────────┴──────────┴──────┴────────────┴──────────────╯
results: 1-1 of 1
```

Change one thing at a time, then test again from the user's side.

## Part 1: Ticket 1, the report that won't open

Reproduce it from `pc1`, and look at both certificate checks.

```bash on:pc1
curl -s -m10 https://files.example/report.txt
openssl s_client -connect files.example:443 -servername files.example </dev/null 2>/dev/null | grep -E 'subject=|issuer='
```

```bash on:pop2
tail -5 /var/log/squid/access.log
grep tls_outgoing_options /etc/squid/conf.d/*.conf
```

```show
title: Two TLS connections for one bumped site
text: Step through a healthy bumped request, and the two places a certificate is checked.
simplifies: The tunnel from br1 to pop2 is drawn as one hop through inet.
simulate:
  - caption: pc1 opens TLS to files.example. pop2 intercepts it and answers with a certificate it signs with the Harbor PoP Inspection CA. pc1 checks it against its own trust store.
    send:
      - {path: [pc1, br1, inet, pop2], label: "TLS hello, SNI files.example", color: "#e8590c"}
    ports: {pop2:eth1: {text: "check 1: pc1 trusts the PoP CA", tone: info}}
  - caption: pop2 opens its own TLS connection to the site, and checks the site's certificate against the roots in its cafile.
    send:
      - {path: [pop2, inet, web], label: "TLS to files.example", color: "#1c7ed6"}
    ports: {web:eth1: {text: "check 2: pop2 trusts the site", tone: info}}
  - caption: Only if both checks pass does the page come back to pc1, decrypted and inspected on the way.
    send:
      - {path: [web, inet, pop2, inet, br1, pc1], label: "report.txt", color: "#c2255c"}
```

**Predict.** If the issuer `pc1` sees for `files.example` is the PoP's CA, which of the two checks has already
passed? Where would you look for the other one's result?

**Task 1.** Make the report on `files.example` open from `pc1` again, through the PoP and still inspected.

## Part 2: Ticket 2, a gambling site that loads

Reproduce it, and compare with the series' healthy refusal.

```bash on:pc1
curl -s -m10 -o /dev/null -w '%{http_code}\n' http://www.casino.example/
```

```bash on:pop2
grep casino /var/log/squid/access.log | tail -3
grep -h categories /etc/squid/conf.d/*.conf
ls /etc/squid/categories
```

```show
title: A category rule decides on the name
text: Step through a healthy request to a gambling site.
simplifies: Only the category step of Squid's access rules is shown.
simulate:
  - caption: pc1 asks for www.casino.example. The tunnel brings it to pop2, which intercepts it.
    send:
      - {path: [pc1, br1, inet, pop2], label: "GET www.casino.example", color: "#e8590c"}
  - caption: Squid compares the name with each line of the gambling list. A line that matches makes the deny rule apply, before any allow.
    ports: {pop2:eth1: {text: "dstdomain gambling?", tone: info}}
  - caption: Healthy, the laptop gets Squid's 403 page, and the log says TCP_DENIED.
    send:
      - {path: [pop2, inet, br1, pc1], label: "403", color: "#c2255c"}
```

**Predict.** Squid starts, reads its configuration without an error, and still lets the site through. Which
files and lines take part in that decision, and in what order would you read them?

**Task 2.** Make the gambling category blocked again for branch 1.

## Part 3: Ticket 3, everything is slow

Measure first, then find where the time goes. Compare a hop at a time.

```bash on:pc1
for i in 1 2 3; do curl -s -m10 -o /dev/null -w 'connect=%{time_connect} total=%{time_total}\n' https://www.news.example/; done
traceroute -I -n -w1 -q1 -m3 192.0.2.11
```

```bash on:br1
ping -c3 198.51.100.6
ping -c3 10.250.1.2
```

```bash on:pop2
tc qdisc show
```

```show
title: Where a delay can sit on branch 1's path
text: Step through the queues a packet from pc1 meets on its way through pop2, and the delay the series put there on purpose.
simplifies: The delay through inet and pop2 is the series' distance; real paths add their own.
simulate:
  - caption: br1 sends the packet into its tunnel. The tunnel's packets cross inet, which delays them 20 ms on its link to pop2.
    send:
      - {path: [pc1, br1, inet, pop2], label: "→ news", color: "#e8590c"}
    ports: {inet:eth4: {text: "netem 20ms (distance)", tone: info}}
  - caption: pop2 decrypts, inspects and fetches the page from the site, close by.
    send:
      - {path: [pop2, inet, web], label: "fetch", color: "#1c7ed6"}
  - caption: The reply goes back into the tunnel. pop2 delays the tunnel's packets 20 ms on eth1. Every other queue on the way should add next to nothing.
    send:
      - {path: [pop2, inet, br1, pc1], label: "page", color: "#c2255c"}
    ports: {pop2:eth1: {text: "netem 20ms (distance)", tone: info}}
```

**Predict.** A ping from `br1` to `pop2`'s public address crosses the same links as one to `pop2`'s end of the
tunnel. If one is much slower than the other, which interfaces does that leave?

**Task 3.** Make pages from branch 1 load in under half a second again, keeping the distance the series set.

## Part 4: Ticket 4, the HR app from home

Reproduce it on `home`, then ask the controller what it knows.

```bash on:home
curl -s -m5 http://127.0.0.1:8080/
journalctl -u ziti-proxy --no-pager | tail -5
```

```bash on:zctl
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y
ziti edge list terminators
ziti edge list identities
ziti edge list service-policies
```

```bash on:zconn
journalctl -u ziti-host --no-pager | tail -5
```

```show
title: Who may host, who may dial
text: Step through a healthy connection from alice's laptop to the HR app.
simplifies: The controller's policy checks are drawn as one step.
simulate:
  - caption: The connector at head office dials out to pop1's edge router. A Bind policy whose roles match its attributes lets it host hr-app, and the controller lists a terminator.
    send:
      - {path: [zconn, hq, inet, pop1], label: "host hr-app", color: "#2b8a3e"}
    ports: {pop1:eth1: {text: "terminator hr-app", tone: ok}}
  - caption: alice's laptop dials hr-app. A Dial policy whose roles match her attributes lets it, and pop1 joins her circuit to the terminator.
    send:
      - {path: [home, inet, pop1], label: "dial hr-app", color: "#e8590c"}
  - caption: The connector opens the connection to the app on its own LAN. Nothing dialed in to head office.
    send:
      - {path: [pop1, inet, hq, zconn], label: "circuit", color: "#e8590c"}
      - {path: [zconn, hq, app], label: "→ 10.0.1.10:80", color: "#e8590c"}
```

**Predict.** If `ziti edge list terminators` shows nothing, which side of the service is missing: the side that
dials or the side that hosts? Which two lists would you compare next?

**Task 4.** Make the HR app work from home again, without widening who may host or dial it.

## Part 5: Ticket 5, the test file that downloaded

Reproduce it, then follow the download to the scanner.

```bash on:pc1
curl -s -m10 -o /dev/null -w 'eicar=%{http_code}\n' http://files.example/eicar.com
```

```bash on:pop2
tail -3 /var/log/squid/access.log
tail -5 /var/log/c-icap/access.log
grep -h icap /etc/squid/conf.d/*.conf
ss -ltn
```

```show
title: A download goes to the scanner before the laptop
text: Step through a healthy download of the EICAR test file at the PoP.
simplifies: c-icap and ClamAV run on the PoP itself, so the ICAP request is drawn as a mark on pop2.
simulate:
  - caption: pc1 downloads eicar.com. pop2 intercepts the request and fetches the file.
    send:
      - {path: [pc1, br1, inet, pop2, inet, web], label: "GET eicar.com", color: "#e8590c"}
  - caption: Before passing the reply on, Squid sends it to the ICAP service in its icap_service line. c-icap scans it with ClamAV and logs a RESPMOD.
    ports: {pop2:eth1: {text: "RESPMOD → c-icap", tone: info}}
  - caption: The scanner finds the test signature, and the laptop gets c-icap's 403 page instead of the file.
    send:
      - {path: [pop2, inet, br1, pc1], label: "403 VIRUS FOUND", color: "#c2255c"}
```

**Predict.** The file arrived, and c-icap's access log has no `RESPMOD` for it. What does that tell you about
where the download went, and which setting decides what Squid does then?

**Task 5.** Make the EICAR test file blocked at branch 1 again, with clean files still passing, and with the
scanning set up the way the series built it in `sse-pop-malware-scan`.

**Close the tickets:** for each one, write a sentence for the user and a sentence for IT. Say what was wrong,
on which device, and how you'd find such a change before a user does.

## Implementation notes

- Squid's configuration is `/etc/squid/squid.conf` plus the files in `/etc/squid/conf.d/`. After a change,
  `squid -k parse` checks it and `squid -k reconfigure` (or `systemctl restart squid`) applies it.
- The category lists are in `/etc/squid/categories/`, the never-decrypt list is `/etc/squid/never-decrypt`, and
  Squid's TLS files are in `/etc/squid/tls/`.
- c-icap's own settings, its port among them, are in `/etc/c-icap/c-icap.conf`; its logs are
  `/var/log/c-icap/access.log` and `server.log`.
- The OpenZiti admin user and password are test values for this lab only. `ziti edge update identity` and
  `ziti edge update service-policy` change an identity and a policy. The solution also restarts the connector's tunneler (`systemctl restart ziti-host`)
  so it reads its services again at once; this lab doesn't measure how long a tunneler takes to notice on its own.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sse-troubleshooting
```

## Security lens

- A control can stop working while every service still looks healthy: the proxy runs, pages load, and nothing
  logs an error. A daily test from each branch that expects a refusal (a gambling test site, the EICAR file)
  notices that before a user does; the security team's weekly test caught one such case here.
- `bypass=on` on an ICAP service trades safety for availability: Squid's `icap_service` documentation says the
  service is then "treated as optional", and when it can't be reached Squid processes the message "as if the
  service was not enabled". If you choose it, alert on every bypass.
- A certificate error at the PoP is the inspection working: never fix it by letting Squid accept errors
  (`sslproxy_cert_error allow all`) or by adding the site to the never-decrypt list. Find out why the root isn't
  trusted, and add a root only after checking where it came from.
- In OpenZiti, an identity that matches no policy is denied, not allowed: a mistake there fails closed. Keep
  attributes and policies in one place (a script or a provisioning tool) so a rebuild can't drift from them.

## Further consideration

1. Which single test, run every hour from each branch through each PoP, would have caught tickets 2 and 5?
2. A site you need moves to a certificate from a root you have never seen. What would you check before adding
   that root to the PoP's list?
3. How would you know a ZTNA service has stopped being reachable, before a user tells you? What would you
   watch on the controller?

## Reference

- [Squid: tls_outgoing_options](https://www.squid-cache.org/Doc/config/tls_outgoing_options/): `cafile=`, the roots Squid checks sites against (Part 1)
- [Squid: sslproxy_cert_error](https://www.squid-cache.org/Doc/config/sslproxy_cert_error/): what Squid does when a site's certificate fails its checks (Part 1)
- [RFC 9110 §7.6.3](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.6.3): the Via header, which every proxy adds, and what it is for (Concepts)
- [RFC 8446 §9.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-9.3): a TLS-terminating middlebox acts as server and client, and verifies the server's certificate (Concepts)
- [Squid wiki: SslPeekAndSplice](https://wiki.squid-cache.org/Features/SslPeekAndSplice): bump and splice (Concepts)
- [Squid: acl](https://www.squid-cache.org/Doc/config/acl/): `dstdomain` and the leading dot (Part 2)
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html) and [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): queueing disciplines on any interface, added delay (Part 3)
- [OpenZiti: policies](https://openziti.io/docs/learn/core-concepts/security/authorization/policies/overview/): roles, attributes, `#attribute` (Part 4)
- [OpenZiti: services](https://openziti.io/docs/learn/core-concepts/services/overview/): Bind and Dial, terminators (Part 4)
- [RFC 3507: Internet Content Adaptation Protocol](https://www.rfc-editor.org/rfc/rfc3507.html): REQMOD and RESPMOD (Part 5)
- [Squid: icap_service](https://www.squid-cache.org/Doc/config/icap_service/): `bypass=on` and `bypass=off` (Part 5)
- [EICAR anti-malware test file](https://www.eicar.org/download-anti-malware-testfile/): the harmless test file (Part 5)
- This lab's dispatcher capture of Dec 25, 2026, with every ticket's fix in place: every output in "What healthy output looks like"
