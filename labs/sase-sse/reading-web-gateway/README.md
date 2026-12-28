# The web gateway: proxies, the TLS decision, and malware scanning

`sse-primer` put a Secure Web Gateway (SWG) at the point of presence (PoP), the provider's site where users'
traffic is inspected. This lesson opens it up. A web gateway is a web proxy with policy: it gets users' web
requests, decides for each one whether to look inside, checks the site against lists, and has downloads scanned
before they reach the user.

`firewall-reading-next-generation` already explained the core trick, an interception proxy that turns one
Transport Layer Security (TLS) connection into two, and what decrypting costs. Read it first; this lesson
builds on it and doesn't repeat it. What's new here is the plumbing around that trick: how traffic gets to the
proxy, how the decision to decrypt is made per connection, and how scanning is bolted on. The `sse-pop` labs
build each with Squid, the open-source proxy.

Squid is older than most of the problems this lesson describes. Its own project page says it is based on the
Harvest Cache Daemon, developed in the early 1990s, and was one of two forks of the Harvest code after that project
ended ([Squid: Introduction](http://www.squid-cache.org/Intro/)).
It began as a cache, as that first name says. The decryption features this lesson uses
came much later: the peek and splice actions below arrived in Squid 3.5 ([Squid wiki: SslBump Peek and Splice](https://wiki.squid-cache.org/Features/SslPeekAndSplice)).

## An explicit proxy: the browser knows

The simplest gateway is one the browser is told about. The browser has a proxy setting, an address and a
port such as `3128`, and sends its requests there instead of to the sites. That is an **explicit proxy**.

For a plain HTTP request, the browser sends the whole web address to the proxy, not only the path. RFC 9112
§3.2.2 calls this the "absolute-form", and gives this example:

```text
GET http://www.example.org/pub/WWW/TheProject.html HTTP/1.1
```

The proxy reads the address, applies its policy, fetches the page itself and returns it. It sees everything.

For HTTPS, the browser can't send the request in the clear, so it asks the proxy for a tunnel instead. RFC 9110
§9.3.6 defines the `CONNECT` method for that: it asks the proxy to "establish a tunnel to the destination
origin server" and then to restrict itself to "blind forwarding of data, in both directions". The request names
only a host and a port:

```text
CONNECT server.example.com:443 HTTP/1.1
Host: server.example.com:443
```

| Part | Meaning |
|---|---|
| `CONNECT` | the method: open a tunnel, don't fetch a page |
| `server.example.com:443` | the only form of target `CONNECT` takes: host and port, and the port is never optional |
| `Host:` | the same host and port, as every HTTP/1.1 request carries |

Any 2xx answer means the proxy has switched to tunnel mode: whatever follows is between the browser and the
site, and the browser starts its TLS handshake through it. Without decrypting, the proxy knows the host name
and port from the `CONNECT` line, the server name in the TLS ClientHello, and how many bytes went each way.
It doesn't see the path, the page or the download.

That blindness follows from what a tunnel is, not from a limit someone forgot to remove. RFC 9110 says tunnels are commonly used "to
create an end-to-end virtual connection, through one or more proxies, which can then be secured using TLS"
([RFC 9110 §9.3.6](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.3.6)). After a successful reply, the proxy must "restrict its behavior to blind forwarding of data", which
is how TLS's promise, that only the two ends read the conversation, survives a proxy on the way (the RFC doesn't
state that as its design reason). The proxy keeps the name and port, enough to apply a policy to, and nothing
else. A
gateway that wants more has to break that promise openly, with a certificate of its own, which is the TLS decision
below.

RFC 9110 adds a warning that every gateway configuration should follow: a tunnel to an arbitrary port is a
risk. Its example is a `CONNECT` to port 25, which would turn the proxy into a relay for spam email, so
"Proxies that support `CONNECT` SHOULD restrict its use to a limited set of known ports".

```show
title: An HTTPS request through an explicit proxy
text: Step through how a browser asks the gateway for a tunnel, and what the gateway refuses.
simplifies: One request; the TLS handshake inside the tunnel is shown as one frame. Proxy authentication is left out.
stage:
  nodes:
    lap: {at: [80, 200], label: laptop browser, kind: host}
    px: {at: [460, 200], label: gateway (Squid)}
    site: {at: [840, 110], label: shop.example, kind: server}
    mail: {at: [840, 330], label: "mail server :25", kind: server}
  links:
    - lap-px
    - px-site
    - px-mail
simulate:
  - caption: The browser's proxy setting names the gateway. For an HTTPS site it sends `CONNECT` with the host and port, nothing more.
    send:
      - {from: lap, to: px, label: "CONNECT shop.example:443", color: "#1c7ed6"}
  - caption: The gateway checks its policy for the name and the port, opens a TCP connection to the site, and answers 200. From now on it forwards bytes blindly.
    send:
      - {from: px, to: site, label: "TCP SYN :443", color: "#1c7ed6"}
      - {from: px, to: lap, label: "200 Connection established", color: "#2b8a3e", at: 0.8}
  - caption: The browser runs TLS with the site through the tunnel. Unless the gateway decrypts, it sees only the server name in the ClientHello and the byte counts.
    send:
      - {path: [lap, px, site], label: "TLS ClientHello", color: "#e8590c"}
  - caption: A program asks for a tunnel to port 25. The gateway allows only known web ports, so it refuses, and it never becomes a relay for spam.
    send:
      - {from: lap, to: px, label: "CONNECT mail:25", color: "#c92a2a", drop: "port not allowed"}
```

```quiz
question: "A user reports that `https://shop.example/basket` is blocked but `https://shop.example/` is not. The gateway is an explicit proxy that never decrypts. What do you conclude?"
choices:
  - text: "The report can't be right as stated: without decrypting, the gateway sees `CONNECT shop.example:443` for both, never the path"
    correct: true
    why: "The path is inside the TLS session. A rule that tells the two apart needs a decrypted connection, so look for something else: the site itself, or a decrypting rule after all."
  - text: "The gateway has a URL rule for `/basket`, which it read from the `CONNECT` line"
    why: "`CONNECT` carries only a host and a port; the path travels later, encrypted, inside the tunnel."
  - text: "The gateway read the path from the TLS ClientHello"
    why: "The ClientHello carries the server name (SNI), not the path or the page."
```

## PAC files: telling every browser at once

Setting an address by hand on every laptop doesn't scale, and a laptop that leaves the office needs a different
answer. A **Proxy Auto-Configuration (PAC) file** solves both. It is a small JavaScript function, served from a
web server, that the browser calls for every request to decide "whether web browser requests ... go directly
to the destination or are forwarded to a web proxy server" (Mozilla's reference for web developers). A gateway at a PoP usually
serves its own PAC file.

The format is older than any security service: Netscape designed it in 1996 for Netscape Navigator 2.0
([Wikipedia: Proxy auto-config](https://en.wikipedia.org/wiki/Proxy_auto-config)). Because it is a program, not a
list, it can look at the host, the address and the network and choose per request. A gateway inherits that
flexibility, and with it the fact that only programs that run the function obey it.

```javascript
function FindProxyForURL(url, host) {
  if (isPlainHostName(host) || dnsDomainIs(host, ".corp.example"))
    return "DIRECT";
  return "PROXY pop1.sse.example:3128; DIRECT";
}
```

| Line | What it does |
|---|---|
| `FindProxyForURL(url, host)` | the one function a PAC file must define; the browser passes the address and the host name |
| `isPlainHostName(host)` | true for a name with no dots, such as `intranet` |
| `dnsDomainIs(host, ".corp.example")` | true for names in the company's own domain |
| `return "DIRECT"` | connect straight to the site, no proxy |
| `"PROXY pop1.sse.example:3128; DIRECT"` | use the gateway; the list is tried left to right, so if the gateway can't be reached, go direct |

Two details matter for security. Mozilla's page notes that for `https://` addresses the path and query are stripped
before the function sees them, so a PAC file can choose by host, not by page. And the `; DIRECT` at the end is a
decision: it means **fail open**. When the PoP is unreachable, browsers go to the Internet uninspected. Drop it
and they **fail closed**: no web until the gateway is back. `sse-primer` explains why you choose this per
traffic class; in a PAC file you see the choice in one word.

A PAC file only steers programs that read it, mostly browsers. Everything else on the device goes around it.

```show
title: One PAC file, three answers
text: Step through the browser calling the PAC file above for three requests, the last one with the PoP down.
simplifies: The PAC file is the one in this section; the browser's DNS lookups and the TLS inside the tunnel are left out.
stage:
  nodes:
    lap: {at: [80, 200], label: laptop browser, kind: host}
    intra: {at: [460, 60], label: intranet.corp.example, kind: server}
    pop: {at: [460, 340], label: pop1.sse.example:3128}
    site: {at: [840, 200], label: www.news.example, kind: server}
  links:
    - lap-intra
    - lap-pop
    - pop-site
    - lap-site
tables:
  "FindProxyForURL answers":
    columns: [host, answer, "inspected?"]
    rows: []
simulate:
  - caption: The browser asks the PAC function about intranet.corp.example. `dnsDomainIs` matches the company's domain, so the answer is DIRECT.
    send:
      - {from: lap, to: intra, label: "GET / (direct)", color: "#2b8a3e"}
    tables: {"FindProxyForURL answers": {set: [[intranet.corp.example, DIRECT, "no"]]}}
  - caption: For www.news.example nothing matches, so the function returns the list `PROXY pop1.sse.example:3128; DIRECT` and the browser tries the first entry.
    send:
      - {path: [lap, pop, site], label: "CONNECT :443", color: "#1c7ed6"}
    ports: {lap:pop: {text: proxy, tone: ok}}
    tables: {"FindProxyForURL answers": {set: [[www.news.example, PROXY pop1, "yes"]]}}
  - caption: Later the PoP is unreachable. The browser tries the first entry and gets no answer.
    links: {lap:pop: down}
    send:
      - {from: lap, to: pop, label: "CONNECT :443", color: "#c92a2a", drop: "no answer"}
  - caption: It moves to the next entry, DIRECT, and reaches the site with no gateway in between. In the end the user never noticed, and nothing inspected the visit.
    send:
      - {from: lap, to: site, label: "TLS (direct)", color: "#e8590c"}
    ports: {lap:pop: {text: fail open, tone: warn}}
    tables: {"FindProxyForURL answers": {set: [[www.news.example (PoP down), DIRECT, "no"]]}}
```

### Finding the PAC file: Web Proxy Auto-Discovery, and why it is risky

The browser still needs the PAC file's address. You can set it by device management, or let the browser
find it: **Web Proxy Auto-Discovery**, named for the `wpad` host it looks for. It was never finished as a standard; its only text is an
Internet-Draft from 1999 that expired that December. It gives two ways to find the file. The Dynamic Host
Configuration Protocol (DHCP) server can hand out the address in option 252. Or the browser asks DNS for a host
called `wpad` in its own domain, `wpad.branch.corp.example`; with no answer it drops the leftmost label and
tries again, `wpad.corp.example`, and so on. With no path given, it fetches `/wpad.dat`.

That guessing is the risk. A PAC file decides where every web request goes, so whoever answers for a `wpad`
name can send the browser to a proxy of their choosing. The United States Cybersecurity and Infrastructure
Security Agency (CISA) warned in 2016 that `wpad` lookups leak to public DNS when a laptop is off the company
network, and that a leaked name in a new top-level domain can be registered by someone else, who can then
serve "MitM proxy configuration files" from the Internet.

<details class="deeper"><summary>Going deeper: CISA's defenses, and what a gateway design takes from them</summary>

CISA's alert lists the defenses. Consider turning automatic proxy discovery off in browsers and operating
systems unless the systems stay on internal networks. Root the internal names in a domain you have registered,
or in an internal top-level domain that can't be registered publicly, and have the internal DNS answer for it
with authority. And have firewalls and proxies log and block outbound requests for `wpad.dat`.

For an SSE design that means: managed laptops get the PAC address from device management, as a full HTTPS
address on a name the company owns, and auto-discovery stays off. A PoP that serves its own PAC file, as `sse-pop`'s does,
needs no guessing at all. If you must keep auto-discovery for some old devices, keep it to DHCP on networks you run, where
the answer comes from your own server.

</details>

```show
title: Where auto-discovery finds its answer
text: Step through a laptop looking for a PAC file in the office and again at home.
simplifies: The draft's DNS method only, with one label dropped per try; the DHCP method and the browser's own caching are left out.
stage:
  nodes:
    lap: {at: [80, 200], label: laptop, kind: host}
    idns: {at: [460, 70], label: office DNS, kind: server}
    pdns: {at: [460, 330], label: public DNS, kind: server}
    pac: {at: [840, 70], label: "wpad.corp.example", kind: server}
  links:
    - lap-idns
    - lap-pdns
    - idns-pac
simulate:
  - caption: In the office, the laptop asks the office DNS for wpad.corp.example, a name the company runs.
    send:
      - {from: lap, to: idns, label: "A? wpad.corp.example", color: "#1c7ed6"}
  - caption: The answer is the company's server, and the laptop fetches /wpad.dat from it. The PAC file is the company's own.
    send:
      - {path: [lap, idns, pac], label: "GET /wpad.dat", color: "#2b8a3e"}
    ports: {lap:idns: {text: own answer, tone: ok}}
  - caption: At home the same laptop asks the home network's resolver, which asks public DNS. The wpad query has left the company.
    send:
      - {from: lap, to: pdns, label: "A? wpad.corp.example", color: "#e8590c"}
    ports: {lap:pdns: {text: leaked, tone: warn}}
  - caption: Whoever answers for that name on the Internet now chooses the laptop's proxy. In the end the fix is not to guess at all, so the laptop's PAC address comes from device management.
    send:
      - {from: pdns, to: lap, label: "answer from anyone", color: "#c92a2a"}
    ports: {lap:pdns: {text: "untrusted PAC", tone: bad}}
```

```quiz
question: "Managed laptops are set to `http://pop1.sse.example/proxy.pac`, whose last line is `return \"PROXY pop1.sse.example:3128; DIRECT\";`. The security team wants no uninspected web if the PoP fails, and no guessing of the PAC address. What do you change?"
choices:
  - text: "Drop `; DIRECT` so browsers fail closed, and keep the PAC address set by device management with auto-discovery turned off"
    correct: true
    why: "Without the fallback a dead PoP means no web, which is fail closed. A fixed address on a company name needs no `wpad` lookup that could leak."
  - text: "Keep `; DIRECT` and turn on auto-discovery so browsers find a working PAC file by themselves"
    why: "`; DIRECT` is the fail-open path, and auto-discovery adds the guessing the team wants to avoid."
  - text: "Add a second `PROXY` entry for the same PoP"
    why: "A second try of the same dead PoP changes nothing; only removing `DIRECT` makes the list fail closed. A second, different PoP would help availability, not the inspection question."
```

## Transparent proxying: the browser doesn't know

A branch full of printers, kiosks and guests can't be given proxy settings. The other way is to make the
network deliver web traffic to the proxy: the branch edge, or the PoP's own firewall, redirects packets for
ports 80 and 443 to the proxy, which answers as if it were the site. Squid's documentation calls this
**interception** and lists "Transparent Proxying" among its other names: connections from clients "are
redirected to a cache server, without their knowledge or explicit configuration".

The name has a history. "Transparent proxy" was the caching community's word for a proxy that needed no setting in
the browser. In 2001 RFC 3040, the Internet Engineering Task Force (IETF) taxonomy of web caching, introduced the term
**interception proxy** in its place, citing discrepancies with the HTTP definition of a proxy and "objections to the use of the word
'transparent'" ([RFC 3040 §2.5](https://www.rfc-editor.org/rfc/rfc3040.html#section-2.5)). The objection is easy to
see: the client is not told, and the same RFC records the argument, made by others, that an interception proxy is
itself a kind of denial of service, "since the end-to-end nature of the Internet is destroyed without the content consumer's
knowledge" (§9.3.1). RFC 9110 keeps both names, and adds that an interception proxy "is not chosen by the client".

It catches everything that uses those ports, from every device, with nothing installed. Squid's own list of
what it breaks is long; the points that matter for a gateway:

| Explicit proxy | Intercepting proxy |
|---|---|
| the browser asks for the proxy | the client believes it talks to the site |
| proxy sign-in works: the proxy can ask who the user is | "Proxy authentication does not work" (Squid), so the gateway knows an address, not a user |
| for HTTPS, `CONNECT` names the host | for HTTPS, the first thing the proxy has is an address and a port; the name only arrives in the TLS ClientHello |
| programs that ignore the setting go around it | only the redirected ports are caught; other protocols go around it |
| path MTU discovery works as usual | Squid warns that interception can make path MTU discovery fail, worst on links with a smaller MTU such as PPPoE |

Many gateways use both: explicit for managed laptops, with sign-in, and interception at branches for
everything else. `sse-pop-web-gateway` builds the explicit proxy and the PAC file first, then adds interception
for a branch that can't set proxies.

```show
title: A till that doesn't know about the proxy
text: Step through branch 2's till fetching a page in sse-pop-web-gateway, and what each side's log records.
simplifies: "Values from sse-pop-web-gateway's recorded run (Dec 24, 2026): the addresses, the Via header and the log lines. The branch router and the Internet router between pop1 and web are left out."
stage:
  nodes:
    pc2: {at: [80, 200], label: "pc2 (till) 10.2.0.10", kind: host}
    pop1: {at: [460, 200], label: "pop1 Squid :3129"}
    web: {at: [840, 200], label: www.news.example, kind: server}
  links:
    - {pc2-pop1: wg-br2}
    - pop1-web
tables:
  "what each side sees":
    columns: [who, sees]
    rows: []
simulate:
  - caption: pc2 has no proxy setting. It sends a plain GET to www.news.example on port 80, and branch 2's tunnel, wg-br2, carries it to pop1.
    send:
      - {from: pc2, to: pop1, label: "GET / :80", color: "#1c7ed6"}
  - caption: On pop1, an nftables rule for packets arriving in wg-br2 for TCP port 80 changes their destination to pop1's own port 3129, where Squid listens in intercept mode.
    ports: {pop1:pc2: {text: "redirect :3129", tone: warn}}
  - caption: Squid fetches the page itself. The site's log shows the request coming from 198.51.100.2, the PoP, not from the till.
    send:
      - {from: pop1, to: web, label: "GET / :80", color: "#1c7ed6"}
    tables: {"what each side sees": {set: [[web's log, "198.51.100.2 (the PoP)"]]}}
  - caption: pc2 gets the page with a Via header naming the proxy, which it never asked for. Squid's log names the till by its address, 10.2.0.10, and no user, because nothing asked pc2 who was signed in.
    send:
      - {path: [web, pop1, pc2], label: "200 + Via: 1.1 pop1", color: "#2b8a3e"}
    tables: {"what each side sees": {set: [[web's log, "198.51.100.2 (the PoP)"], [pc2, "Via: 1.1 pop1 (squid/6.13)"], [pop1's log, "10.2.0.10, no user"]]}}
```

```quiz
question: "A kiosk at branch 2 reaches `ftp.example` over FTP (TCP port 21) without the gateway seeing it, while its web pages show `Via: 1.1 pop1`. The redirect rule is `iifname \"wg-br2\" tcp dport 80 redirect to :3129`. Why?"
choices:
  - text: "Interception catches only the ports the rule redirects; port 21 is routed through pop1 like any packet"
    correct: true
    why: "The kiosk doesn't know about a proxy, so only the rule decides what reaches Squid. Everything else is forwarded, inspected by nothing but the firewall."
  - text: "The kiosk ignores the PAC file for FTP"
    why: "An intercepted device has no PAC file or proxy setting at all; the network decides, by the redirect rule."
  - text: "Squid refused FTP because it isn't on its list of safe ports"
    why: "Squid never saw the connection: nothing redirected port 21 to it."
```

## Who is asking: per-user and per-site policy

A rule like "finance may use the banking sites, interns may not" needs the gateway to know **who** sent each
request. How it learns that depends on how the traffic arrived, and some ways give it no user at all.

**Proxy authentication** is the explicit proxy's way. RFC 9110 defines the exchange: the proxy answers a
request with `407 Proxy Authentication Required` (§15.5.8) and a `Proxy-Authenticate` header naming the sign-in
schemes it accepts (§11.7.1); the browser sends the request again with a `Proxy-Authorization` header holding
the credentials (§11.7.2). In Squid, `auth_param` sets up the schemes and an `acl` of type `proxy_auth` matches
users by name, so `http_access` rules can allow or deny per user. Squid's log format has `%un`, the user name,
for the log line.

Interception can't do this. The client doesn't know a proxy is there, so a `407` means nothing to it; Squid
says plainly that proxy authentication doesn't work with interception. The same holds for a whole branch
sent through a tunnel: the PoP sees the tunnel and the device's address inside it, so its policy is **per
site** (this branch may do this) or per address, not per person.

SSE providers close that gap with an **agent** on the device: a program the user signs in to, which sends the
device's traffic to the PoP along with who the user is. Cloudflare's documentation, for example, says its
identity-based policies "require you to deploy" its device client. Without the agent, the same laptop at a
branch counts as the branch.

<details class="deeper"><summary>Going deeper: what the lab's logs show when no one is signed in</summary>

`sse-pop` runs no proxy authentication, so its logs show what a gateway knows without it. Squid's lab log
format leaves the user out and starts each line with the client's address: `203.0.113.2` for branch 1's
explicit requests (the address the PoP sees after branch 1's router), `10.2.0.10` for the till at branch 2.
The scanner's log, from c-icap in `sse-pop-malware-scan`, has fields for both and fills neither:
`http client ip: -, http user: -`. Squid shares the client's address with the scanner only when
`icap_send_client_ip` is on, and its default is off (squid.conf); the lab leaves it at the default.

An address can still be mapped to a user afterward, by matching it against the records of who held it at the
time (DHCP leases, VPN sessions). That is slower and less certain than a name the gateway got at sign-in, and
it is the job a Security Information and Event Management (SIEM) system ends up doing (see "Logging" below).

</details>

```show
title: Three ways the gateway learns who is asking
text: Step through a laptop that signs in to the proxy, a till behind a branch tunnel, and a laptop with an agent.
simplifies: "The sign-in scheme and the agent's own protocol are left out; the user names are examples, not lab values."
stage:
  nodes:
    lap: {at: [80, 80], label: managed laptop, kind: host}
    till: {at: [80, 330], label: branch till, kind: host}
    pop: {at: [520, 200], label: gateway at the PoP}
    site: {at: [880, 200], label: web site, kind: server}
  links:
    - lap-pop
    - {till-pop: tunnel}
    - pop-site
tables:
  "what the log can name":
    columns: [request from, source, user]
    rows: []
simulate:
  - caption: The laptop's browser sends CONNECT with no credentials. The explicit proxy answers 407 Proxy Authentication Required.
    send:
      - {from: lap, to: pop, label: "CONNECT site:443", color: "#1c7ed6"}
      - {from: pop, to: lap, label: "407 + Proxy-Authenticate", color: "#e8590c", at: 0.8}
  - caption: The browser sends it again with a Proxy-Authorization header. The proxy checks it, applies the user's rules and logs the name.
    send:
      - {path: [lap, pop, site], label: "CONNECT + Proxy-Authorization", color: "#2b8a3e"}
    tables: {"what the log can name": {set: [[explicit + sign-in, laptop's address, "ana (signed in)"]]}}
  - caption: The till's request arrives through the branch tunnel and is intercepted. It doesn't know a proxy exists, so there is no one to ask; the log has an address and a dash.
    send:
      - {path: [till, pop, site], label: "GET / (intercepted)", color: "#1c7ed6"}
    ports: {pop:till: {text: per site, tone: warn}}
    tables: {"what the log can name": {set: [[explicit + sign-in, laptop's address, "ana (signed in)"], [branch, "10.2.0.10", "-"]]}}
  - caption: An agent on the laptop signs the user in once and sends the traffic to the PoP with that identity. In the end, only the sign-in and the agent give per-user policy; the branch gets per-site policy.
    send:
      - {path: [lap, pop, site], label: "agent tunnel (user known)", color: "#2b8a3e"}
    ports: {pop:lap: {text: per user, tone: ok}}
    tables: {"what the log can name": {set: [[explicit + sign-in, laptop's address, "ana (signed in)"], [branch, "10.2.0.10", "-"], [agent, laptop, "ana (agent)"]]}}
```

```quiz
question: "HR wants interns blocked from a job site, but full-time staff allowed. Staff and interns share branch 2, which is sent to the PoP through one tunnel and intercepted. What must change for the rule to work?"
choices:
  - text: "Give the gateway a user: an agent on the devices, or an explicit proxy with sign-in for those browsers"
    correct: true
    why: "An intercepted branch tunnel gives the PoP addresses only. A per-user rule needs the user's identity from a sign-in or an agent."
  - text: "Write the rule against the branch tunnel's name"
    why: "That is per-site policy: it would block or allow everyone at branch 2 alike."
  - text: "Turn on proxy authentication on the intercept port"
    why: "An intercepted client doesn't know it talks to a proxy, so it never answers a 407; Squid says authentication doesn't work with interception."
```

## The TLS decision: peek, splice or bump

Once the gateway has a TLS connection in front of it, it must decide: pass it through untouched, or decrypt it.
Squid calls the first **splice** ("Become a TCP tunnel without decrypting proxied traffic") and the second
**bump** (decrypt, presenting "a mimicked server certificate" to the client). Splice is the default: Squid's
`ssl_bump` page says "If no rules match, the splice action is used", so a gap in the rules means no decryption,
not more. The question is what it
knows when it decides. Squid's SslBump works in up to three steps, and each step tells it more.

The steps exist because the older design decided too early. Before Squid 3.5, bumping used actions called
server-first and client-first, which, in the wiki's words, "did not work well" in many cases; at the first step
"intercepted TCP connections reveal nothing but IP addresses and port numbers". Peek and splice "gives admin a way
to make bumping decisions later in the TLS handshake process", once the server name is known
([Squid wiki: SslBump Peek and Splice](https://wiki.squid-cache.org/Features/SslPeekAndSplice)). The trade is
that each step Squid waits, it commits to more: a peek keeps splicing possible and gives bumping up.

```mermaid
flowchart TB
  s1["Step 1: TCP and CONNECT<br/>(or only address and port, if intercepted)"] --> d1{rule matches?}
  d1 -- "peek or stare" --> s2["Step 2: TLS ClientHello<br/>server name (SNI) known"]
  d1 -- "splice, bump or terminate" --> done[final action]
  s2 --> d2{rule matches?}
  d2 -- "splice, bump or terminate" --> done
  d2 -- "peek or stare" --> s3["Step 3: TLS ServerHello<br/>certificate readable in TLS 1.2 only"]
  s3 --> done
```

| Action | What it does (Squid documentation) |
|---|---|
| `peek` | read the next message but keep the option to splice; peeking at the server's certificate usually rules out bumping |
| `stare` | read the next message but keep the option to bump; staring at the server's certificate usually rules out splicing |
| `splice` | become a plain TCP tunnel; client and server talk "as if there is no proxy in between" |
| `bump` | decrypt: one TLS connection to the server, one to the client with a mimicked certificate |
| `terminate` | close both connections |

Rules are checked at each step, and the first match wins. The useful step is the second: after peeking at the
ClientHello, Squid knows the **Server Name Indication (SNI)**, the host name the client asked for, and can still
do either. Squid's wiki gives the pattern for "Bump All Sites Except Banks"; with a never-decrypt list it looks
like this:

```text
acl step1 at_step SslBump1
acl nodecrypt ssl::server_name .bank.example .clinic.example
ssl_bump peek step1
ssl_bump splice nodecrypt
ssl_bump bump all
```

| Line | What it does |
|---|---|
| `acl step1 at_step SslBump1` | names the first step, so a rule can apply only there |
| `acl nodecrypt ssl::server_name ...` | the never-decrypt list: names matched against the `CONNECT` target, the SNI or the server certificate's subject, whichever Squid has at that step (the certificate only where it can read it: below) |
| `ssl_bump peek step1` | at step 1, look at the ClientHello and move on to step 2 |
| `ssl_bump splice nodecrypt` | at step 2, a listed name is tunneled without decrypting |
| `ssl_bump bump all` | everything else is decrypted |

Squid's documentation adds a warning about this design: at step 2 the decision rests only on what the client
said. A client can send a bank's name to another server; most servers then refuse the connection, but "not all
servers will do that". The never-decrypt list is a privacy promise to users, not a control against a determined
program.

<details class="deeper"><summary>Going deeper: why a peek can prevent a later bump, in TLS's own rules</summary>

TLS 1.3 wrote down what a box in the middle may do, as "protocol invariants" that apply to earlier versions too
([RFC 8446 §9.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-9.3)). There are two honest roles, and peek and
bump are one each:

- A middlebox that forwards a ClientHello it doesn't fully understand "MUST NOT process any messages beyond that
  ClientHello" and "MUST forward all subsequent traffic unmodified". Peek and splice is the closest match, though the RFC doesn't mention Squid. The
  client may have offered features the middlebox doesn't know, and the server may pick them, so any later message
  can change in ways the middlebox can't read.
- A middlebox that terminates TLS "MUST behave as a compliant TLS server" to the client, with a certificate the
  client accepts, and as a compliant client to the server, "including verifying the original server's
  certificate". That is the role a bump plays.

Squid's wiki gives the same reason in practical terms: after a peek, the two ends may use extensions Squid's TLS
library doesn't support, so it "cannot reliably bump the connection". RFC 8446 also records that its design "was
constrained by widely deployed non-compliant TLS middleboxes" (§9.3), and its Appendix D.4 describes an optional
compatibility mode that makes a TLS 1.3 handshake look more like a TLS 1.2 one, to get through boxes that
misbehave when they see TLS 1.3.

</details>

`sse-pop-categories-tls` builds this with the lab's certificate authority (CA), and you read the certificate the
laptop sees in each case.

```show
title: One gateway, two decisions
text: Step through a spliced connection to a bank and a bumped connection to a news site, and the certificate the laptop sees for each.
simplifies: One connection each; the TLS handshakes are shown as single frames. The lab's own names and CA are shown, not a real bank's.
stage:
  nodes:
    lap: {at: [80, 220], label: laptop, kind: host}
    px: {at: [460, 220], label: gateway (Squid)}
    bank: {at: [840, 100], label: www.bank.example, kind: server}
    news: {at: [840, 340], label: www.news.example, kind: server}
  links:
    - lap-px
    - px-bank
    - px-news
tables:
  "certificate the laptop sees":
    columns: [site, issued by, "decrypted?"]
    rows: []
simulate:
  - caption: Step 1 and 2. The laptop's ClientHello names www.bank.example. The gateway peeks, finds the name on the never-decrypt list, and splices.
    send:
      - {from: lap, to: px, label: "ClientHello SNI bank", color: "#1c7ed6"}
    ports: {px:lap: {text: splice, tone: ok}}
  - caption: The connection is a tunnel now. The laptop gets the bank's own certificate, from the bank's own CA, and the gateway sees only bytes.
    send:
      - {path: [lap, px, bank], label: "TLS end to end", color: "#2b8a3e"}
    tables: {"certificate the laptop sees": {set: [[www.bank.example, "the bank's CA", "no"]]}}
  - caption: A second connection names www.news.example. It isn't on the list, so the gateway bumps it, opening its own TLS connection to the site.
    send:
      - {from: lap, to: px, label: "ClientHello SNI news", color: "#1c7ed6"}
      - {from: px, to: news, label: "TLS to the site", color: "#1c7ed6", at: 0.8}
    ports: {px:lap: {text: bump, tone: warn}}
  - caption: The laptop gets a certificate for www.news.example made on the spot and signed by the gateway's CA, which it trusts only because that CA was installed on it. Inside the gateway the request is readable.
    send:
      - {path: [lap, px, news], label: "GET /today", color: "#e8590c"}
    tables: {"certificate the laptop sees": {set: [[www.bank.example, "the bank's CA", "no"], [www.news.example, "the gateway's CA", "yes"]]}}
```

### Step 3 under TLS 1.3: the certificate is sealed

Squid's wiki says step 3 brings the server's hello "including the server certificate". That was true of TLS 1.2,
where the server sends its Certificate message in the clear, before the two sides switch on encryption
(RFC 5246 §7.3). TLS 1.3 changed it: "All handshake messages after the ServerHello are now encrypted"
(RFC 8446 §1.2). The Certificate message (§4.4.2) is one of them, sealed with keys that only the client and the
server can work out from their key exchange.

To peek, Squid has to "forward the entire Client Hello intact" (Squid wiki), so the key exchange is the
client's, and Squid has none of the keys. On a TLS 1.3 connection that it peeks at, step 3 gives it the
ServerHello and then encrypted bytes: no certificate, no subject, no issuer. Only a connection Squid opened
itself, a bumped one, lets it read the server's certificate. That is why the lab decides at step 2, on the SNI:
with TLS 1.3, step 2 is the last point where a spliced connection still tells the gateway a name.

<details class="deeper"><summary>Going deeper: what a peeking gateway sees in each TLS version</summary>

| Message | TLS 1.2 (RFC 5246 §7.3) | TLS 1.3 (RFC 8446 §2) |
|---|---|---|
| ClientHello, with the SNI | clear | clear (unless Encrypted Client Hello is used: see the next section) |
| ServerHello | clear | clear: the last message in the clear |
| server Certificate | clear: subject and issuer readable | encrypted |
| everything after | encrypted application data | encrypted |

RFC 8446 §2 splits the TLS 1.3 handshake into three phases. The key exchange comes first, and "Everything
after this phase is encrypted"; the Authentication phase that follows carries Certificate, CertificateVerify
and Finished. So `ssl::server_name` can match a certificate's name at step 3 only for TLS 1.2, or after Squid
has made its own connection to the server. A design that waits for the certificate's name to decide on
splicing gets it from TLS 1.2 servers and not from TLS 1.3 ones, where Squid has only the names from the
earlier steps. Decide on the SNI at step 2 instead, and remember it is what the client claimed.

</details>

```show
title: Peeking at a TLS 1.3 handshake
text: Step through what a gateway that peeks and splices can read of one TLS 1.3 handshake.
simplifies: The handshake's messages are drawn as four frames; HelloRetryRequest and session resumption are left out.
stage:
  nodes:
    lap: {at: [80, 200], label: laptop, kind: host}
    px: {at: [460, 200], label: "gateway (peek)"}
    site: {at: [840, 200], label: www.bank.example, kind: server}
  links:
    - lap-px
    - px-site
tables:
  "what the gateway can read":
    columns: [message, "readable?"]
    rows: []
simulate:
  - caption: The laptop's ClientHello carries the SNI and the laptop's key share. To keep splicing possible, the gateway forwards it unchanged.
    send:
      - {path: [lap, px, site], label: "ClientHello SNI + key share", color: "#1c7ed6"}
    tables: {"what the gateway can read": {set: [[ClientHello, "yes: SNI www.bank.example"]]}}
  - caption: The server answers with a ServerHello and its own key share. It is the last message in the clear.
    send:
      - {path: [site, px, lap], label: "ServerHello + key share", color: "#1c7ed6"}
    tables: {"what the gateway can read": {set: [[ClientHello, "yes: SNI www.bank.example"], [ServerHello, "yes"]]}}
  - caption: Laptop and server now share handshake keys the gateway never had. The server's Certificate travels encrypted.
    send:
      - {path: [site, px, lap], label: "Certificate (encrypted)", color: "#e8590c"}
    ports: {px:site: {text: sealed, tone: warn}}
    tables: {"what the gateway can read": {set: [[ClientHello, "yes: SNI www.bank.example"], [ServerHello, "yes"], [Certificate, "no: encrypted"]]}}
  - caption: The gateway splices. In the end it decided on the SNI alone, the only name it could read; a rule on the certificate's name would have found nothing to match.
    send:
      - {path: [lap, px, site], label: "TLS end to end", color: "#2b8a3e"}
    ports: {px:lap: {text: splice, tone: ok}}
```

```quiz
question: "A colleague wants the never-decrypt decision made at step 3, on the server certificate's name, because a client can fake the SNI but not the server's certificate. Most of the listed sites run TLS 1.3. What is the flaw?"
choices:
  - text: "A peeking gateway can't read a TLS 1.3 certificate: it travels encrypted, with keys only the laptop and the server have"
    correct: true
    why: "RFC 8446 encrypts every handshake message after the ServerHello. To keep splicing possible Squid forwards the ClientHello intact, so it never has the keys; the SNI at step 2 is the last name it can read."
  - text: "There is none: the certificate arrives in the clear at step 3 in every TLS version"
    why: "That was TLS 1.2, which sends the Certificate before encryption starts. TLS 1.3 seals it."
  - text: "The certificate is readable, but peeking at step 2 rules out splicing at step 3"
    why: "It is the other way round: peeking keeps splicing possible and usually rules out bumping; staring is what rules out splicing."
```

### Designing the never-decrypt list

The list works only because the ClientHello names the site, and that was never meant for gateways. Server Name
Indication was specified in 2003, in RFC 3546, so that one server address could host many sites
([RFC 8744 §2](https://www.rfc-editor.org/rfc/rfc8744.html#section-2)). TLS had no way for a client "to tell a server
the name of the server it is contacting" ([RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3)). The
developers of middleboxes then found they could use it, and RFC 8744's list of such uses includes this section's
own case: enterprise firewalls that exempt healthcare and financial sites from man-in-the-middle inspection, because
inspecting them "would intrude on the privacy of employees" (§2.1). The never-decrypt list rests on a field nobody designed
for it, which is why the next section's changes to that field matter.

What goes on the list is a policy decision, made with people outside the network team. Common reasons to splice:

- **Privacy and law.** Banking, health and personal communication expose users' private lives to the gateway
  and its logs. `firewall-reading-next-generation` lists this cost; the never-decrypt list is how a gateway
  acts on it.
- **Applications that pin.** An application that only accepts its server's real certificate refuses the
  gateway's mimicked one. Bumping it breaks it; splicing is the only option.
- **Services everyone depends on.** You may choose to splice software updates or the identity provider's
  sign-in, so that a fault in the gateway's decryption can't break them for every user at once.

What a spliced connection gives up is everything that needs the contents: no full URL, no download scan. A
category can still be checked, by the server name. MEF 117.1, the standard from `sse-primer`, says the same in
its terms: many security functions "can only work on Sessions that are unencrypted", so a decrypting function
must come first.

## Traffic that goes around the gateway: QUIC and Encrypted Client Hello

Everything so far assumes web traffic is TCP and that the ClientHello names the site. Two newer protocols break
each assumption, and a gateway design has to plan for both.

**HTTP/3 runs over QUIC, on UDP.** A site advertises it in an `Alt-Svc` response header, and the browser "MAY
attempt to establish a QUIC connection" to the port given there (RFC 9114 §3.1.1). An intercepting design
redirects TCP ports; the lab's rule is `tcp dport 80`. A QUIC flow to the same site is UDP, so it is routed past
Squid like any other packet. The standard gives the defense its lever: when blocking UDP stops QUIC, "clients
SHOULD attempt to use TCP-based versions of HTTP" (§3.1). So gateways block QUIC, and the browser falls back to
TCP, where the proxy sees it. Cisco's guidance for its gateway is to block UDP port 443, or QUIC by
application name, or to turn QUIC off in browsers, so that "web requests route correctly through the SWG proxy".

**Encrypted Client Hello (ECH)** hides the SNI. Its authors call the plaintext SNI "perhaps the most sensitive
information left unencrypted in TLS 1.3" ([RFC 9849 §1](https://www.rfc-editor.org/rfc/rfc9849.html#section-1)), and
the reason it became the target is that the other clues were disappearing: as DNS moved into encrypted transports
and many services came to share the few addresses of a Content Delivery Network (CDN), "monitoring focuses on the cleartext SNI"
([RFC 8744 §1](https://www.rfc-editor.org/rfc/rfc8744.html#section-1)). The same field that lets a gateway keep a bank
private lets anyone on the path see which bank. RFC 8744 (2020) also notes that earlier attempts at SNI
encryption "generally floundered", because simple designs failed against known attacks.

RFC 9849 (March 2026) has the client send an outer ClientHello
with "innocuous values for sensitive extensions"; the real one, with the real server name, travels encrypted
inside it. The outer one carries the provider's `public_name` (§6.1), so a gateway that peeks at step 2 reads
the name of the hosting provider, not the site. A never-decrypt list and a category check by SNI then see one
name for every site behind that provider.

An explicit proxy is less affected: the browser still names the host in `CONNECT`, before any TLS starts. ECH
bites hardest on interception, where the ClientHello was the only name. RFC 9849 §8.2 names two ways out for
"managed enterprise settings": turn ECH off by group policy, or intercept and decrypt the connections.

<details class="deeper"><summary>Going deeper: why blocking UDP 443 is the usual rule, and its limits</summary>

RFC 9114 §3.1 lets a server offer HTTP/3 "on any UDP port", and the `Alt-Svc` advertisement "always includes
an explicit port". Its example is `Alt-Svc: h3=":50781"`. A rule for UDP 443 therefore blocks the sites that
advertise 443, which vendors' guidance targets, not every possible QUIC flow; a rule by application name, or
browser policy on managed devices, covers the rest.

Blocking costs little in function, because the fallback is in the standard: the browser gives up on QUIC and
uses HTTP/1.1 or HTTP/2 over TLS over TCP, which the gateway can splice, bump and scan.

Why not inspect QUIC itself, as a gateway inspects TCP? Because QUIC was built so that the network can't. It
"integrates TLS to encrypt all payload data and most control information", and "no information in the protocol
header is intended to be mutable by the network", a property enforced by integrity protection
([RFC 9312 §1](https://www.rfc-editor.org/rfc/rfc9312.html#section-1)). The IETF's guidance for operators covers filtering too: admitting a handful of UDP packets and only then
filtering is "particularly unwise", because the endpoint has learned the path accepts QUIC and then faces "slow and costly timeouts" before abandoning the connection
(§4.5). Blocking whole QUIC flows, it adds, lets applications fall back to TCP (§4.6).

ECH needs its configuration from somewhere: RFC 9849 delegates publication to DNS HTTPS records
(RFC 9460, with RFC 9848 for the details), or the client may have it preconfigured. A protective DNS service,
where the PoP runs one, sees those lookups. The RFC is also clear
on the limits: ECH still shows "that a client is connecting to a particular service provider", and the site's
name can leak through plaintext DNS.

</details>

```show
title: Two ways around the gateway, and what puts traffic back
text: Step through a browser trying HTTP/3, falling back to TCP, then a site that uses Encrypted Client Hello.
simplifies: An intercepting branch; the QUIC and TLS handshakes are shown as single frames. The provider and site names are examples.
stage:
  nodes:
    lap: {at: [80, 200], label: laptop browser, kind: host}
    edge: {at: [330, 200], label: branch edge}
    px: {at: [600, 200], label: gateway (Squid)}
    site: {at: [880, 200], label: site behind a CDN, kind: server}
  links:
    - lap-edge
    - edge-px
    - px-site
tables:
  "what the gateway sees":
    columns: [attempt, gateway sees]
    rows: []
simulate:
  - caption: The site advertised HTTP/3 in Alt-Svc on an earlier visit, so the browser tries QUIC on UDP 443. The branch edge drops UDP 443.
    send:
      - {from: lap, to: edge, label: "QUIC Initial, UDP 443", color: "#c92a2a", drop: "UDP 443 blocked"}
    tables: {"what the gateway sees": {set: [[QUIC on UDP, "nothing (blocked at the edge)"]]}}
  - caption: The QUIC connection fails, so the browser falls back to TCP. The edge redirects TCP 443 to the gateway, which peeks at the ClientHello.
    send:
      - {path: [lap, edge, px], label: "TCP 443, ClientHello", color: "#1c7ed6"}
    ports: {px:edge: {text: SNI read, tone: ok}}
    tables: {"what the gateway sees": {set: [[QUIC on UDP, "nothing (blocked at the edge)"], [TLS over TCP, the site's name]]}}
  - caption: Now the browser uses ECH for this site. The outer ClientHello carries only the provider's public name; the real name is encrypted inside.
    send:
      - {path: [lap, edge, px], label: "outer SNI: public name", color: "#e8590c"}
    ports: {px:edge: {text: name hidden, tone: warn}}
    tables: {"what the gateway sees": {set: [[QUIC on UDP, "nothing (blocked at the edge)"], [TLS over TCP, the site's name], [TLS with ECH, "the provider's name only"]]}}
  - caption: With ECH turned off on managed laptops by policy, the ClientHello names the site again. In the end the gateway sees what its policy needs because the devices were set up for it, not because the network forced it.
    send:
      - {path: [lap, edge, px, site], label: "ClientHello, real SNI", color: "#2b8a3e"}
    ports: {px:edge: {text: SNI read, tone: ok}}
```

```quiz
question: "Since a browser update, a branch's video site skips the category check: Squid's log has no line for it, yet it plays. The branch is intercepted with a rule for TCP 80 and 443. What do you check first?"
choices:
  - text: "Whether the browser now reaches the site over HTTP/3 on UDP, which the TCP-only redirect never sends to Squid"
    correct: true
    why: "No log line means the traffic never reached Squid. A UDP flow is routed past it; blocking UDP 443 at the edge makes the browser fall back to TCP, which the redirect catches."
  - text: "Whether the site's name is missing from the category list"
    why: "A name missing from the list would still leave a log line: Squid would see the request and allow it."
  - text: "Whether the site now uses Encrypted Client Hello"
    why: "ECH hides the name, but a TLS connection over TCP is still redirected to Squid and leaves a log line, with the provider's name."
```

## URL categories as lists

A category is a list of names (and, with decryption, of paths) with a label: "gambling", "newly registered",
"malware". The gateway looks each request up and allows, blocks or warns. As
`firewall-reading-next-generation` says, the value is in the list, which vendors build and sell; the gateway
only looks names up.

MEF 117.1 separates the two lookups. **Domain Name Filtering** decides by the site's name; **URL Filtering**
covers the case where a domain is allowed "but one or more URLs associated with that domain have a security
issue and need to be Blocked". That second kind works only on decrypted traffic, because the path is inside the
TLS session.

In the labs the categories are local files, written by you, so you can see the whole mechanism: name in, label
out, action taken, a block page shown, a line in Squid's access log.

```show
title: Reading the categories in Squid's log
text: Step through five lines of pop1's access log from sse-pop-categories-tls, one decision at a time.
simplifies: "The first digits of each timestamp are cut to fit; the lines are otherwise as Squid wrote them. The lab's log format is time, client, result/status, method, URL, then the SNI and the TLS decision."
scene:
  type: terminal
  host: "root@pop1"
  prompt: "#"
  from: "sse-pop-categories-tls Part 3, Squid 6.13 (lab run, Dec 24, 2026 UTC)"
simulate:
  - caption: Five requests from branch 1 (203.0.113.2, the address pop1 sees for it), over HTTPS through the explicit proxy.
    run:
      cmd: tail -n 5 /var/log/squid/access.log
      out: |
        …929.211 203.0.113.2 TCP_TUNNEL/200 CONNECT www.bank.example:443 sni=www.bank.example tls=splice
        …929.224 203.0.113.2 TCP_TUNNEL/200 CONNECT www.health.example:443 sni=www.health.example tls=splice
        …929.243 203.0.113.2 NONE_NONE/200 CONNECT www.news.example:443 sni=www.news.example tls=bump
        …929.255 203.0.113.2 TCP_DENIED/200 CONNECT www.casino.example:443 sni=www.casino.example tls=bump
        …929.256 203.0.113.2 NONE_NONE/403 GET https://www.casino.example/ sni=www.casino.example tls=-
  - caption: The bank and the clinic are on the never-decrypt list. Squid spliced them, so the log has the name and nothing inside.
    run:
      hl: {"tls=splice": ok}
  - caption: The news site is in no blocked category and not on the list, so it was bumped and allowed; its pages could now be filtered by path.
    run:
      hl: {"sni=www.news.example tls=bump": info}
  - caption: The casino's name is in the gambling list. Squid denied the CONNECT and, because it bumped the connection, could answer inside it.
    run:
      hl: {"TCP_DENIED/200": bad}
  - caption: The answer is Squid's own 403 page, logged with the full https URL. In the end one name lookup blocked the site, and the user saw a refusal page instead of a broken connection.
    run:
      hl: {"NONE_NONE/403 GET https://www.casino.example/": bad}
```

```quiz
question: "The casino is moved onto the never-decrypt list by mistake but stays in the gambling category. What does a user who opens it now get, and what does the log show?"
choices:
  - text: "The connection is still refused by name, but with no refusal page; the log shows the CONNECT and nothing inside"
    correct: true
    why: "A category can still be checked on the SNI of a spliced connection, but Squid can only answer with a page inside a connection it bumped. The user sees a failed connection, not a 403 page."
  - text: "The same 403 refusal page as before"
    why: "The refusal page travels inside a bumped connection. A spliced connection carries only the casino's own TLS, so Squid has no way to show its page."
  - text: "The site loads, because spliced connections skip the category check"
    why: "Splicing skips everything that needs the contents. The name is still known at step 2, so a name-based category can still deny it."
```

## Malware scanning over ICAP

A proxy is good at handling connections and bad at reading files. So scanning is handed to a separate server
with a small protocol made for it: the **Internet Content Adaptation Protocol (ICAP)**, RFC 3507 (an
Informational RFC from 2003). Squid's documentation says most popular proxies support it. RFC 3507 describes it as "a lightweight protocol for
executing a 'remote procedure call' on HTTP messages": the proxy, as ICAP client, sends an HTTP message to the
ICAP server, which sends back the message changed or unchanged.

RFC 3507's authors, J. Elson and A. Cerpa of the University of California, Los Angeles, wrote it in 2003
for a web that had outgrown single servers: "The model of centralized, monolithic servers", they say, "seems to be
reaching the end of its useful life", and caches near users were being asked to do more. One of their three examples is this lesson's: a
caching proxy asked to accept a downloaded program "can ask an external server to check the executable for viruses
before accepting it into its cache" ([RFC 3507 §1](https://www.rfc-editor.org/rfc/rfc3507.html#section-1)). The gain is
the split: the RFC says it "helps distribute load across multiple machines", and both sides
speak "a standard interface for content adaptation". The cost is one more server in the path, which is this lesson's own reasoning, not the RFC's, since the RFC states no cost of this kind.

ICAP was never a standard in the IETF's sense. The Internet Engineering Steering Group (IESG) note at its head
says a working group, Open Pluggable Services, had been chartered to produce a standards-track protocol
for the same job, and that ICAP was published as Informational only "to document existing usage", because it was
"already in widespread use" (RFC 3507, IESG Note).

ICAP has two modes, and scanning uses the second:

| Mode | The proxy sends | Used for |
|---|---|---|
| request modification, `REQMOD` | the user's request, before it goes out | blocking or rewriting requests; the server may answer with a page of its own ("you sent a request to view a page you are not allowed to see") |
| response modification, `RESPMOD` | the site's response, before the user gets it | post-processing; RFC 3507's examples include "virus checking" |

A clean file comes back with ICAP's `204 No Content`: no modification needed, and Squid then delivers the
response it already has. A file the scanner rejects comes back as a different HTTP response, a block page in
place of the download. ICAP runs over TCP, on port 1344 by default.

The 204 answer is a trade the RFC spells out. Without it, the scanner must send the whole message back even when it
changed nothing; with "Allow: 204" in the request, it may answer with no body at all. But honoring 204
for a whole message "imposes a burden on the client of buffering the entire message", since the proxy must keep
its copy until the verdict arrives ([RFC 3507 §4.6](https://www.rfc-editor.org/rfc/rfc3507.html#section-4.6)). A
second feature, **preview**, attacks the same cost from the other side: the proxy sends only the start of a file,
and the scanner can opt out early, because, the RFC says, virus checkers "can certify a large fraction of files as
'clean'" from the file type, the name and the first few bytes (§4.5).

The RFC is also blunt about privacy: "ICAP messages are not encrypted for transit by default" (§7.2). Everything a
gateway decrypted travels to the scanner in the clear, unless the scanner sits on the same machine, as it does in
the lab (Squid reaches c-icap at 127.0.0.1), or the link between them is protected some other way.

Squid's ICAP page lists c-icap among the servers it works with; the lab's c-icap passes each file to ClamAV, an
open-source scanner. Squid also notes that "some ICAP failures can be bypassed, making them invisible to proxy
end-users". That is the fail-open choice again, one layer down: if the scanner is down, do downloads pass
unscanned or fail?

```show
title: Two downloads through the scanner
text: Step through a clean download and the EICAR test file, each handed to the scanner over ICAP before the laptop gets it.
simplifies: One download each, already decrypted at the gateway; ICAP's preview and chunking are left out. The scanner knows only the EICAR test signature, as in the lab.
stage:
  nodes:
    lap: {at: [80, 140], label: laptop, kind: host}
    px: {at: [460, 140], label: gateway (Squid)}
    site: {at: [840, 140], label: files.example, kind: server}
    av: {at: [460, 360], label: "c-icap + ClamAV", kind: server}
  links:
    - lap-px
    - px-site
    - {px-av: ICAP}
simulate:
  - caption: The laptop downloads report.pdf. The gateway fetches it from the site as usual.
    send:
      - {path: [lap, px, site], label: "GET /report.pdf", color: "#1c7ed6"}
      - {from: site, to: px, label: "200 + file", color: "#1c7ed6", at: 0.9}
  - caption: Before delivering it, the gateway sends the response to the scanner with RESPMOD. Nothing matches, so the scanner answers 204, no modification needed, and the file goes to the laptop.
    send:
      - {from: px, to: av, label: "RESPMOD", color: "#1c7ed6"}
      - {from: av, to: px, label: "204", color: "#2b8a3e", at: 0.8}
      - {from: px, to: lap, label: "report.pdf", color: "#2b8a3e", at: 1.4}
  - caption: Now the laptop downloads eicar.com, the industry's harmless test file. The gateway fetches it and hands it to the scanner the same way.
    send:
      - {path: [lap, px, site], label: "GET /eicar.com", color: "#1c7ed6"}
      - {from: px, to: av, label: "RESPMOD", color: "#1c7ed6", at: 1.0}
  - caption: The scanner matches the EICAR signature and returns a block page in place of the file. The laptop never receives the test file, and the scan log names the signature.
    send:
      - {from: av, to: px, label: "block page", color: "#c92a2a"}
      - {from: px, to: lap, label: "block page", color: "#c92a2a", at: 0.8}
```

### What the lab's scanner proves, and what it doesn't

A real scanner is only as good as its signatures, and new malware appears all the time. ClamAV's own updater,
freshclam, checks for new signatures 12 times a day by default (`freshclam.conf(5)`). PYITE labs run offline,
so the lab's scanner gets no updates at all, and it knows exactly one signature: the EICAR test file's.

The **EICAR test file** was made by the European Institute for Computer Antivirus Research (EICAR) and the
Computer Antivirus Research Organization so that people can test a scanner "without having to use a real
computer virus". EICAR's page credits its original author, Paul Ducklin, and says it "consists entirely of
printable ASCII characters", so it can be typed in a basic text editor. It is 68 bytes of printable characters, "not a virus", with no fragments of viral code, and
most products react to it as if it were one. EICAR also offers it inside one and two levels of zip archives, to
test whether a scanner looks inside archives.

So `sse-pop-malware-scan` shows the **mechanism**: a download handed over ICAP, a match, a block page, a log line
naming the signature, and a clean file passing. It shows **no protection**: a scanner with one signature and no
updates would miss every real threat. Real gateways buy that protection with signature feeds and other analysis
the lab doesn't have. The same is true of the categories: the lab's lists show how lookups work, not which sites
are dangerous today.

```quiz
question: "Squid sends a download to the ICAP server with RESPMOD and gets 204 back. What does that mean?"
choices:
  - text: "No modification is needed, so Squid delivers the response it already has"
    correct: true
    why: "In ICAP, 204 says the message passes unchanged, which saves sending the file back."
  - text: "The file was infected and removed, so the user gets an empty response"
    why: "A rejected file comes back as a different HTTP response, such as a block page, not as a 204."
  - text: "The ICAP server is down, so the download is blocked"
    why: "An unreachable ICAP server gives no 204 at all; whether the download then passes depends on the bypass setting."
```

## Logging: what the PoP records, and where it goes

Every decision so far ends as a line in a log: allowed or denied, spliced or bumped, scanned or not. Those lines
are how a help desk answers "why can't I open this site?", and how a security team finds the one laptop that
downloaded something it shouldn't have. A log that stays on one PoP's disk serves neither, so a gateway sends
its lines to a **Security Information and Event Management (SIEM)** system, which collects logs from many
sources, keeps them, and searches them together.

Squid writes what its `logformat` line says. The `sse-pop` PoP uses one line of its own:

```text
logformat pop %ts.%03tu %>a %Ss/%03>Hs %rm %ru sni=%ssl::>sni tls=%ssl::bump_mode
access_log daemon:/var/log/squid/access.log pop
```

| Code | Field (squid.conf `logformat`) |
|---|---|
| `%ts.%03tu` | the time: seconds since 1970 and milliseconds |
| `%>a` | the client's source address |
| `%Ss/%03>Hs` | Squid's result (`TCP_MISS`, `TCP_DENIED`, `TCP_TUNNEL`) and the HTTP status sent to the client |
| `%rm %ru` | the method and the URL: the full URL when Squid could read it, only `host:port` for a `CONNECT` |
| `sni=%ssl::>sni` | the server name the client sent in its ClientHello |
| `tls=%ssl::bump_mode` | the TLS decision: `splice`, `bump`, or `-` when there was no TLS |
| `access_log daemon:… pop` | write lines in that format to a file, through Squid's logging helper |

`access_log` can also send each line elsewhere: to the local syslog with `syslog:` and a facility and priority
(`syslog:local4.info`), or straight to a collector as text over `udp://` or `tcp://` and a host and port. Cloud
SSE providers do the same at their scale: Cloudflare's Logpush, for example, pushes logs to "storage services,
SIEMs, and log management providers".

The SIEM's real work is joining lines. Squid's line says a download got a 403; the scanner's log, on the same
PoP at the same second, says which signature matched. Neither names a user, so the SIEM adds that too, from
whatever knows who held the address at the time.

<details class="deeper"><summary>Going deeper: what to log, and what to leave out</summary>

Squid's built-in `squid` format includes the user name, `%[un`, and the lab's format leaves it out because the
lab has no sign-in. If your gateway authenticates users, log `%un`: it is the field that turns "203.0.113.2" into
a person, and the one a per-user investigation needs.

Decide the URL field on purpose. For a bumped connection `%ru` is the full `https://` address, path and query
included, which can hold search terms and document names. That is personal data. One choice is to log the full URL
for blocked requests and only the host for allowed ones; whatever you choose, agree it with the same people who
agreed the never-decrypt list, and limit who in the SIEM can read it.

A spliced connection logs only `CONNECT host:443`, the SNI and the byte counts. That is the never-decrypt list's
privacy promise, kept in the log as well as on the wire.

</details>

```show
title: One blocked download, in two logs
text: Step through Squid's line and the scanner's lines for the same EICAR download in sse-pop-malware-scan.
simplifies: "The c-icap lines' service options after `allow204=on` are cut to fit. The OPTIONS line, Squid asking the service what it supports, is left out."
scene:
  type: terminal
  host: "root@pop1"
  prompt: "#"
  from: "sse-pop-malware-scan Part 2, Squid 6.13 and c-icap 0.5.10 (lab run, Dec 24, 2026 UTC)"
simulate:
  - caption: Squid's log has the two downloads from branch 1, the EICAR file and a clean report, a few milliseconds apart.
    run:
      cmd: tail -n 2 /var/log/squid/access.log
      out: |
        1798097171.074 203.0.113.2 TCP_MISS/403 GET http://files.example/eicar.com sni=- tls=-
        1798097171.082 203.0.113.2 TCP_MISS/200 GET http://files.example/report.txt sni=- tls=-
      hl: {"1798097171.074": info}
  - caption: The EICAR line says who asked (branch 1's address), what (the full URL) and the outcome, a 403. It doesn't say why.
    run:
      hl: {"TCP_MISS/403 GET http://files.example/eicar.com": bad}
  - caption: The scanner's access log, same PoP, same second. 1798097171 is 07:26:11 UTC on Dec 24, so the lines can be joined by time.
    run:
      cmd: tail -n 2 /var/log/c-icap/access.log
      out: |
        24/Dec/2026:07:26:11 +0000, 127.0.0.1 127.0.0.1 RESPMOD avscan?allow204=on… 200
        24/Dec/2026:07:26:11 +0000, 127.0.0.1 127.0.0.1 RESPMOD avscan?allow204=on… 204
      hl: {"07:26:11": info}
  - caption: The first RESPMOD came back 200, a new response (the block page); the second, 204, no change (the report).
    run:
      hl: {"… 200": bad, "… 204": ok}
  - caption: The scanner's client is 127.0.0.1, Squid itself, not the laptop. In the end only the SIEM, joining the two logs by time and URL, can say that branch 1 fetched a file the scanner blocked.
    run:
      hl: {"127.0.0.1 127.0.0.1": warn}
```

```quiz
question: "An incident team asks which user at branch 1 downloaded a blocked file at 07:26:11. Squid's line shows `203.0.113.2 TCP_MISS/403 GET http://files.example/eicar.com`. What do they still need?"
choices:
  - text: "A record that maps the address to a person at that time, because the gateway never knew the user"
    correct: true
    why: "The lab runs no sign-in, so the line names branch 1's address. A user name comes from proxy sign-in (`%un`), an agent, or another log the SIEM joins."
  - text: "Nothing: the 403 line already names the user"
    why: "The lab's log format has no user field, and without sign-in Squid has no user to log."
  - text: "The scanner's log, which records the laptop's address"
    why: "c-icap logs 127.0.0.1, Squid itself, as its client; it knows less about the user than Squid does."
```

## What goes wrong and how you'd see it

- **"One website shows a certificate warning."** The site was bumped and the laptop doesn't trust the gateway's
  CA (a new device), or the application pins its certificate. The certificate's issuer tells you which; the fix
  is the CA on the device, or the site on the never-decrypt list.
- **A blocked category loads.** The lookup used a name the list doesn't have: the request was spliced and only
  the SNI was checked, or the client went direct around the proxy. Squid's access log shows whether the request
  reached it, and how.
- **Downloads pass unscanned.** They were spliced, so the gateway never saw the file; or the ICAP service is
  down and the gateway bypasses it. The ICAP server's log has no line for the file.
- **Everything web is down at once.** The PAC file has no `DIRECT` fallback and the gateway is unreachable: a
  fail-closed design doing what it was told.

```show
title: Three symptoms, read from the evidence
text: Step through the outputs that tell a certificate warning, an unscanned download and a missing log line apart.
simplifies: "Outputs from sse-pop-categories-tls and sse-pop-malware-scan, trimmed to the lines that matter; the openssl options that silence its other output and the first timestamp digits are cut to fit."
scene:
  type: terminal
  host: "root@pc2, then root@pop1"
  prompt: "#"
  from: "sse-pop-categories-tls Part 2 and sse-pop-malware-scan Part 3 (lab runs, Dec 24, 2026 UTC)"
simulate:
  - caption: A user at branch 2 reports a certificate warning on www.news.example. The issuer pc2 sees is the PoP's inspection CA, so the site was bumped; a device without that CA warns.
    run:
      cmd: "openssl s_client -connect www.news.example:443 … | grep '^issuer='"
      out: |
        issuer=O=Harbor Freight Lines, CN=Harbor PoP Inspection CA
      hl: {"Harbor PoP Inspection CA": warn}
      from: "sse-pop-categories-tls Part 2, on pc2 (lab run, Dec 24, 2026 UTC)"
  - caption: A test file reached a laptop from www.bank.example. pop1's log for it has only the CONNECT, and tls=splice.
    run:
      cmd: tail -n 1 /var/log/squid/access.log
      out: |
        …171.598 203.0.113.2 TCP_TUNNEL/200 CONNECT www.bank.example:443 sni=www.bank.example tls=splice
      hl: {"tls=splice": warn}
      from: "sse-pop-malware-scan Part 3, on pop1 (lab run, Dec 24, 2026 UTC)"
  - caption: In the end each symptom had its own evidence. The issuer explains the warning; the splice explains the missed scan, the price of the never-decrypt list; and a request with no line at all never reached the gateway.
    run:
      hl: {"CONNECT www.bank.example:443": info}
```

```quiz
question: "Users at branch 2 report that a blocked category loads. Squid's log has no line at all for their requests to it. Which explanation fits?"
choices:
  - text: "The traffic never reached Squid: it went around the redirect, for example over UDP or on a port the rule doesn't catch"
    correct: true
    why: "With the lab's `access_log`, every request Squid handles leaves a line, allowed or denied. No line means look at the path, not at the category list."
  - text: "The site's name is missing from the category list"
    why: "Then Squid would still log the request, as allowed."
  - text: "The connection was spliced, so Squid didn't log it"
    why: "Spliced connections are logged too, as `TCP_TUNNEL … tls=splice`, with the name."
```

## Security lens

- **The gateway's CA key is the most valuable secret in the design.** Every bumped site's certificate is
  signed with it, so anyone who holds it can impersonate any site to your users. Keep it off shared systems and
  out of backups anyone can read.
- **Restrict `CONNECT` to web ports.** RFC 9110's own advice; an open tunnel to any port makes the gateway a
  relay.
- **Write the never-decrypt list with the people it protects.** It is a privacy policy in configuration form;
  review it like one.
- **Decide what happens when the scanner or the gateway fails.** `; DIRECT` in a PAC file and an ICAP bypass
  setting are both fail-open; choose them, don't inherit them.
- **The access log is a record of what people read.** Keep only what you need, and limit who can see it,
  in the SIEM as much as on the PoP.
- **Don't let browsers guess their proxy.** Turn automatic proxy discovery off on managed devices and set the
  PAC address on a name you own, as CISA advises; log and block outbound requests for `wpad.dat`.
- **Close the side doors.** Block QUIC (UDP 443, or by application) where the gateway must see web traffic, so
  browsers fall back to TCP; on managed devices, decide on Encrypted Client Hello by policy rather than finding
  out from a category that stopped matching.

## Check your understanding

1. Without decrypting, what can an explicit proxy learn about an HTTPS request, and what can't it?

   <details class="deeper"><summary>Answer</summary>

   From `CONNECT` it learns the host name and port; from the ClientHello, the server name the client asked for;
   from the tunnel, how many bytes went each way and for how long. It can't see the path, the page or any
   download, so URL filtering beyond the name and malware scanning both need decryption.

   </details>

2. A site starts using Encrypted Client Hello. Why does that matter more for an intercepted branch than for
   managed laptops on the explicit proxy?

   <details class="deeper"><summary>Answer</summary>

   On the explicit proxy the browser names the host in `CONNECT` before TLS starts, so the gateway still has a
   name. At an intercepted branch the ClientHello was the only place the name appeared, and with ECH its outer
   copy names only the provider. Per RFC 9849 §8.2, managed devices can have ECH turned off by policy, or the
   gateway can decrypt.

   </details>

3. Why does an intercepting proxy know less about a user than an explicit one?

   <details class="deeper"><summary>Answer</summary>

   The client doesn't know the proxy is there, so the proxy can't ask it to sign in: Squid notes proxy
   authentication doesn't work with interception. The gateway sees an address, not a user, unless something
   else maps addresses to users.

   </details>

4. A download from a site on the never-decrypt list contains malware. Why didn't the scanner stop it?

   <details class="deeper"><summary>Answer</summary>

   The connection was spliced, so the gateway forwarded encrypted bytes and never had the file to hand over
   ICAP. Not decrypting a site means not scanning it; that is the price of the privacy promise.

   </details>

## Where you'll see this

- `sse-pop-web-gateway`: Squid as an explicit proxy with a PAC file served from the PoP, then interception for a
  branch that can't set proxies.
- `sse-pop-categories-tls`: categories from local lists; a never-decrypt list you design, spliced by name, and
  the rest decrypted with the lab's CA. Its last open question asks what the PoP could still decide on with ECH.
- `sse-pop-malware-scan`: Squid, c-icap and ClamAV over ICAP; the EICAR file blocked and a clean file passed.
- `sse-troubleshooting`: a proxy error about one site's certificate, a category that should be blocked, and a
  test file that should have been scanned.
- `firewall-reading-next-generation`: interception proxies, pinning, and what decrypting costs.
- `websec-tls-terminate`: TLS at a reverse proxy, the server-side mirror of this lesson.

## Reference

- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html): HTTP Semantics, §3.7 intermediaries (an interception proxy "is not chosen by the client"), §9.3.6 `CONNECT` (tunnel, host and port target, tunnels for end-to-end TLS through proxies, 2xx switches to tunnel mode, restrict to known ports); §11.7.1 `Proxy-Authenticate`, §11.7.2 `Proxy-Authorization`, §15.5.8 `407 Proxy Authentication Required`
- [RFC 9112](https://www.rfc-editor.org/rfc/rfc9112.html): HTTP/1.1, §3.2.2 absolute-form (the full address sent to a proxy)
- [Mozilla MDN Web Docs: Proxy Auto-Configuration (PAC) file](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Proxy_servers_and_tunneling/Proxy_Auto-Configuration_PAC_file): `FindProxyForURL`, `DIRECT` and `PROXY`, semicolon-separated fallbacks, the path stripped from HTTPS addresses, `isPlainHostName` and `dnsDomainIs`
- [draft-ietf-wrec-wpad-01](https://datatracker.ietf.org/doc/html/draft-ietf-wrec-wpad-01) (expired Internet-Draft, 1999): Web Proxy Auto-Discovery, DHCP option 252, the `wpad` DNS name with leading labels dropped, the default `/wpad.dat` path
- [CISA: WPAD Name Collision Vulnerability](https://www.cisa.gov/news-events/alerts/2016/05/23/wpad-name-collision-vulnerability) (May 2016): lookups leaking to public DNS, "MitM proxy configuration files", and the defenses
- [RFC 3040](https://www.rfc-editor.org/rfc/rfc3040.html): Internet Web Replication and Caching Taxonomy (I. Cooper, I. Melve, G. Tomlinson, January 2001), §2.5 "interception proxy" chosen over "transparent proxy", §9.3.1 the end-to-end argument against interception
- [Squid: Introduction](http://www.squid-cache.org/Intro/): Squid is based on the Harvest Cache Daemon from the early 1990s and was one of two forks after Harvest ended (Squid history)
- [Proxy auto-config (Wikipedia)](https://en.wikipedia.org/wiki/Proxy_auto-config), History, citing Netscape's "Navigator Proxy Auto-Config File Format" (March 1996): designed by Netscape in 1996 for Navigator 2.0
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3) (D. Eastlake 3rd, January 2011): why Server Name Indication exists
- [RFC 8744](https://www.rfc-editor.org/rfc/rfc8744.html): Issues and Requirements for Server Name Identification (SNI) Encryption in TLS (C. Huitema, July 2020), §1 why monitoring moved to the SNI and earlier attempts at encrypting it, §2 SNI's history from RFC 3546 (2003), §2.1 its unanticipated uses, including exempting healthcare and financial sites from inspection
- [RFC 9312](https://www.rfc-editor.org/rfc/rfc9312.html): Manageability of the QUIC Transport Protocol (M. Kühlewind, B. Trammell, September 2022), §1 encryption and integrity protection of QUIC's header, §4.5 why admitting a few packets then filtering is unwise, §4.6 blocking whole flows so that clients fall back to TCP
- [Squid wiki: Interception Caching](https://wiki.squid-cache.org/SquidFaq/InterceptionProxy): transparent proxying and its disadvantages (proxy authentication, path MTU discovery)
- [Squid wiki: SslBump Peek and Splice](https://wiki.squid-cache.org/Features/SslPeekAndSplice): the three steps, the actions, "Bump All Sites Except Banks", the warning about client-supplied names; peek and splice new in Squid 3.5, replacing server-first and client-first; why a peeked connection can't reliably be bumped
- [Squid: `ssl_bump` directive](http://www.squid-cache.org/Doc/config/ssl_bump/): "If no rules match, the splice action is used", bump with a mimicked certificate, peek and stare (the page covers Squid versions up to 7)
- [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446.html): TLS 1.3 (E. Rescorla, August 2018), §1.2 "All handshake messages after the ServerHello are now encrypted", §2 the handshake's phases, §4.4.2 the Certificate message, §9.3 protocol invariants for middleboxes that forward or terminate TLS, Appendix D.4 middlebox compatibility mode
- [RFC 5246](https://www.rfc-editor.org/rfc/rfc5246.html): TLS 1.2, §7.3 the handshake, with the server's Certificate sent before encryption starts
- [RFC 9849](https://www.rfc-editor.org/rfc/rfc9849.html): TLS Encrypted Client Hello (E. Rescorla, K. Oku, N. Sullivan, C. A. Wood, March 2026), §1 why the SNI is the most sensitive field left and what observers still see, §3.2 the outer ClientHello and DNS publication, §6.1 the `public_name` in the outer SNI, §8.2 disabling ECH or intercepting in managed enterprise settings
- [RFC 9114](https://www.rfc-editor.org/rfc/rfc9114.html): HTTP/3, §3.1 any UDP port and the fallback to TCP when UDP is blocked, §3.1.1 `Alt-Svc`
- [Cisco Umbrella: Disable QUIC protocol](https://www.cisco.com/c/en/us/support/docs/security/umbrella/224709-disable-quic-protocol-to-ensure.html): block UDP 443 or QUIC by application so web requests reach the SWG proxy
- [Cloudflare: identity-based policies](https://developers.cloudflare.com/cloudflare-one/traffic-controls/identity-selectors/): identity selectors require the device client
- [Squid: `logformat`](http://www.squid-cache.org/Doc/config/logformat/) and [`access_log`](http://www.squid-cache.org/Doc/config/access_log/): the format codes (`%un`, `%>a`, `%ssl::>sni`, `%ssl::bump_mode`), the built-in `squid` format, and the `syslog`, `udp` and `tcp` modules; [`icap_send_client_ip`](http://www.squid-cache.org/Doc/config/icap_send_client_ip/) (default off)
- [Cloudflare Logpush](https://developers.cloudflare.com/logs/logpush/): pushing a provider's logs to storage, SIEMs and log management
- [RFC 3507](https://www.rfc-editor.org/rfc/rfc3507.html): ICAP (J. Elson, A. Cerpa, University of California, Los Angeles, April 2003, Informational), IESG Note (the Open Pluggable Services working group, documenting existing usage), §1 motivation (offloading work such as virus checking, a standard interface), §4.5 preview, §7.2 not encrypted by default, §3.1 request modification, §3.2 response modification, §4.6 "204 No Content", port 1344
- [Squid wiki: ICAP](https://wiki.squid-cache.org/Features/ICAP): Squid as ICAP client, c-icap, 204 responses, bypassed failures
- [EICAR: Anti Malware Testfile](https://www.eicar.org/download-anti-malware-testfile/): what the test file is, its 68 bytes, the zip variants, its printable characters, EICAR with the Computer Antivirus Research Organization, Paul Ducklin as its original author
- [ClamAV documentation](https://docs.clamav.net/manual/Usage/SignatureManagement.html) and [freshclam.conf(5)](https://manpages.debian.org/trixie/clamav-freshclam/freshclam.conf.5.en.html): signature databases, `Checks` (12 a day by default)
- Mplify Alliance, [*Mplify 117.1*](https://www.mplify.net/resources/mplify-117-1-sase-service-attributes-and-service-framework-revision/): §7.9.1 Middlebox Security Function, §7.9.4 Domain Name Filtering, §7.9.5 URL Filtering
- Lab runs on Dec 24, 2026 (UTC) in `sse-pop-web-gateway`, `sse-pop-categories-tls` and `sse-pop-malware-scan`: the addresses, headers and log lines in the cards, as recorded in those labs' workbooks
