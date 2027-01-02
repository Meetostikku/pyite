# Categories and TLS: decrypt, except what you never decrypt

## Introduction

**The problem.** Almost all web traffic is encrypted with Transport Layer Security (TLS), so a web gateway that
can't read it can only judge it by name. A gateway at the point of presence (PoP) can do more: it can decrypt a
session and look inside (**bump** it), or pass it through untouched (**splice** it). It then has to choose, for
every connection, which of the two to do, and some sites, such as banking and health, must never be opened. This
lab builds that choice, and a block by category, into `pop1`'s Squid.

**Where it came from.** Decrypting proxies are older than this module: `firewall-reading-next-generation`
explains the trick. Squid's way of deciding in steps, and the field the never-decrypt list rests on, the Server
Name Indication (SNI), each have a history of their own, which `sse-reading-web-gateway` tells.

**Where this lab fits.** This is the second of the nine `sse-pop` labs. It starts where `sse-pop-web-gateway`
ended, with the branches' web traffic reaching the proxy, and the next lab, `sse-pop-malware-scan`, scans the
downloads that the decrypted sessions carry.

## Before you start

- `sse-pop-web-gateway`: this lab starts where it ended. `pop1`'s Squid is an explicit proxy on port 3128 for
  branch 1 and a transparent one on port 3129 for branch 2's tunnel.
- `sse-reading-web-gateway`: the decision to peek, splice or bump, designing the never-decrypt list, and
  categories as lists of names.
- `firewall-reading-next-generation`, in `cyber-firewalls`: what decryption costs, and who must agree to it.

## Scenario

Harbor Freight Lines' acceptable use policy says no gambling on company devices, and its security team wants
to see inside web traffic, because almost all of it is encrypted with Transport Layer Security (TLS) and a proxy
that can't read it can only judge it by name. Its works council and its lawyers said yes to decryption on one
condition: people's banking and health stay private. The PoP must never open those.

The company already owns a certificate authority (CA) for inspection, **Harbor PoP Inspection CA**, and IT has
installed it on every company device: `pc1` and `pc2` trust it, next to the in-lab "public" root, **Example Web
Root CA**, that signed the sites' own certificates. `pop1` has the inspection CA's certificate and key in
`/etc/squid/tls/pop-ca.pem`, readable only by Squid.

| Site | Address | The policy |
|---|---|---|
| `www.news.example` | `192.0.2.11` | allowed, decrypted |
| `www.bank.example` | `192.0.2.12` | allowed, never decrypted |
| `www.health.example` | `192.0.2.13` | allowed, never decrypted |
| `www.casino.example` | `192.0.2.14` | blocked: category gambling |

## Concepts for this lab

### A category is a list

A Uniform Resource Locator (URL) category is a list of domain names with a label. Squid reads it with a `dstdomain` access control list
(ACL): a name with a leading dot, `.casino.example`, matches every name in that domain, such as
`www.casino.example`; without the dot it matches only that exact name (Squid wiki, "SquidAcl"). `pop1` already has some lists in `/etc/squid/categories/`:

| File | Names in it |
|---|---|
| `gambling` | `.casino.example`, `.betting.example` |
| `news` | `.news.example` |
| `finance` | `.bank.example` |
| `health` | `.health.example` |
| `business` | `files.example`, `saas.example` |

A real gateway buys its lists from a vendor and updates them all day. These are written by hand so you can see
the whole mechanism: a name in, a rule matched, a refusal page out, a line in the log.

### Why a proxy can't read HTTPS, and how it can

In `sse-pop-web-gateway`, an HTTPS request (HTTP Secure: the Hypertext Transfer Protocol, HTTP, inside TLS) reached Squid as `CONNECT www.news.example:443`, and Squid only
relayed the encrypted bytes. To read them, Squid must be one end of the TLS session: it answers the laptop's
TLS handshake itself, with a certificate for `www.news.example` that it makes on the spot and signs with the
inspection CA, and opens a second TLS session of its own to the real site. Squid calls this **bump**; passing
the session through untouched is **splice**. The laptop accepts the made-up certificate only because it trusts
the CA that signed it. A device that doesn't trust that CA shows an error instead, which is what should happen:
it is exactly what an attacker in the middle would look like.

Squid decides in steps (Squid wiki, "SslBump Peek and Splice"). At step 1 it has the `CONNECT` (or, for an
intercepted connection, only an address and port). If a rule says `peek`, it reads the laptop's first TLS
message, the ClientHello, which carries the **Server Name Indication (SNI)**: the name the laptop wants. At step
2 it can still splice or bump, so that is where a never-decrypt list belongs.

The SNI wasn't made for gateways (Introduction), but Request for Comments (RFC) 8744's list of the uses
middleboxes found for it includes what this lab builds: enterprise firewalls that exempt health and financial
sites from man-in-the-middle inspection ([RFC 8744 §2.1](https://www.rfc-editor.org/rfc/rfc8744.html#section-2.1)).

| Squid setting | Meaning |
|---|---|
| `ssl-bump` on an `http_port` | the port may bump the `CONNECT` tunnels it receives |
| `https_port … intercept ssl-bump` | a port for intercepted TLS connections, which arrive without a `CONNECT` |
| `tls-cert=/etc/squid/tls/pop-ca.pem` | the CA certificate and key Squid signs with |
| `generate-host-certificates=on` | make a certificate per site, on the spot |
| `dynamic_cert_mem_cache_size=4MB` | keep the made certificates in 4 megabytes (MB) of memory |
| `sslcrtd_program … -s /var/spool/squid/ssl_db -M 4MB` | the helper that makes them, and its 4 MB disk store |
| `tls_outgoing_options cafile=…/web-roots.pem` | the roots Squid checks the real sites against, when it is the client |
| `acl step1 at_step SslBump1` | a name for step 1 |
| `ssl_bump peek step1` / `splice …` / `bump all` | the decisions, checked in order; the first match wins |

`tls_outgoing_options` matters: once Squid bumps, the laptop no longer sees the real site's certificate, so
Squid must check it in the laptop's place. Here it trusts only Example Web Root CA (squid.conf
`tls_outgoing_options`). TLS itself demands this: a middlebox that terminates TLS must act as a compliant client to
the server, "including verifying the original server's certificate"
([RFC 8446 §9.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-9.3)). The laptop's own check now only proves it
reached the PoP; whether it reached the real site rests on the PoP's.

### Reading the certificate

`openssl s_client` opens a TLS connection and prints what it got (openssl-s_client(1)). In this lab:

| Option | Meaning |
|---|---|
| `-connect www.news.example:443` | the server and port |
| `-servername www.news.example` | the SNI to send |
| `-proxy pop1:3128` | go through the explicit proxy, with a `CONNECT` |
| `</dev/null` | send nothing, so it closes after the handshake |

The `issuer=` line answers the lab's question: if it names Harbor PoP Inspection CA, the PoP decrypted the
connection; if it names Example Web Root CA, the laptop is talking to the site itself.

## Part 1: block a category

```show
title: A request in a blocked category
text: Step through pc1 asking for www.casino.example, and pop1 refusing it without asking the site.
simulate:
  - caption: pc1 asks pop1's proxy for http://www.casino.example/.
    send:
      - {path: [pc1, br1, inet, pop1], label: "GET casino", color: "#e8590c", pdu: {proto: "HTTP request", Request: "GET http://www.casino.example/"}}
  - caption: Squid checks its http_access rules from the top. www.casino.example matches .casino.example in the gambling list, and that rule says deny.
    ports: {pop1:eth1: {text: "deny gambling", tone: bad}}
  - caption: Squid never contacts the site. It answers pc1 with 403 Forbidden and its own refusal page, and logs TCP_DENIED.
    send:
      - {path: [pop1, inet, br1, pc1], label: "403 Forbidden", color: "#c92a2a"}
```

**Task 1.** On `pop1`, add the gambling category as a rule:

```bash on:pop1
cat > /etc/squid/conf.d/30-categories.conf <<'CONF'
# URL categories are lists of domains (/etc/squid/categories/); a leading dot means the domain and every name under it
acl cat_gambling dstdomain "/etc/squid/categories/gambling"
http_access deny cat_gambling
CONF
systemctl restart squid
```

| Line | Meaning |
|---|---|
| `acl cat_gambling dstdomain "/etc/squid/categories/gambling"` | an ACL named `cat_gambling`: the request's destination name is in that file (the quotes mean "read the values from a file") |
| `http_access deny cat_gambling` | refuse those requests |

The file sorts after `10-` and `20-`, and the whole `conf.d` folder comes before the base file's
`http_access allow branches`, so the deny is checked first. Now ask from `pc1`:

```bash on:pc1
curl -s -x http://pop1:3128 -D - -o /dev/null http://www.casino.example/
```

```text
HTTP/1.1 403 Forbidden
Server: squid/6.13
Mime-Version: 1.0
Content-Type: text/html;charset=utf-8
Content-Length: 3064
X-Squid-Error: ERR_ACCESS_DENIED 0
Vary: Accept-Language
Content-Language: en
Cache-Status: pop1
Via: 1.1 pop1 (squid/6.13)
Connection: keep-alive
```

And `pop1`'s log (`tail -n 1 /var/log/squid/access.log`):

```text
1798096837.226 203.0.113.2 TCP_DENIED/403 GET http://www.casino.example/ sni=- tls=-
```

### What happened

`Server: squid/6.13` and `X-Squid-Error: ERR_ACCESS_DENIED` say the answer came from the proxy, not the site:
Squid's refusal page (the `ERR_ACCESS_DENIED` template, 3064 bytes of Hypertext Markup Language (HTML)) in place of the casino's. `TCP_DENIED`
in the log is the record that the policy worked, the line a security team counts and a help desk looks up when
someone says "the site is broken".

```quiz
question: "The gambling list holds .casino.example. Squid gets a request for http://games.casino.example/. What happens?"
choices:
  - text: "It is refused: the leading dot matches every name in the domain"
    correct: true
    why: "That is the point of the dot. Without it, the entry would match only casino.example itself."
  - text: "It is allowed: only www.casino.example is in the list"
    why: "The list holds the domain, not one name. Any name ending in .casino.example matches."
  - text: "Squid asks DNS which category the name is in"
    why: "dstdomain compares names with the list; no lookup is needed."
```

## Part 2: decrypt at the PoP

```show
title: pop1 bumps an HTTPS connection
text: Step through pc1's HTTPS request for www.news.example once pop1 decrypts.
simulate:
  - caption: pc1 asks the proxy for a tunnel, CONNECT www.news.example:443, and starts TLS inside it with a ClientHello naming the site.
    send:
      - {path: [pc1, br1, inet, pop1], label: "CONNECT + Hello", color: "#1c7ed6", pdu: {proto: "TLS ClientHello", SNI: "www.news.example"}}
  - caption: Squid peeks at the ClientHello, then bumps. It opens its own TLS session to the real site and checks the site's certificate against Example Web Root CA.
    send:
      - {path: [pop1, inet, web], label: "TLS to the site", color: "#1c7ed6"}
    ports: {pop1:eth1: {text: bump, tone: warn}}
  - caption: To pc1 it presents a certificate for www.news.example that it just made, signed by Harbor PoP Inspection CA. pc1 trusts that CA, so the handshake succeeds.
    send:
      - {path: [pop1, inet, br1, pc1], label: "cert by PoP CA", color: "#c2255c"}
  - caption: Inside the PoP the request is plain HTTP again, GET https://www.news.example/, with its full path. Categories, logs and the scanner in the next lab can read it.
    send:
      - {path: [pc1, br1, inet, pop1], label: "GET / (readable)", color: "#e8590c"}
```

**Predict.** After this task, `pc1` asks for `www.news.example` over HTTPS. Whose name will be on the
certificate's `issuer=` line, and will `pc1` complain?

**Task 2.** On `pop1`, turn on bumping on both proxy ports, add the TLS settings, and redirect branch 2's
port 443 as well:

```bash on:pop1
cat > /etc/squid/conf.d/10-explicit.conf <<'CONF'
# the explicit proxy; ssl-bump: for a CONNECT, Squid may open the TLS itself with a certificate it makes and signs
http_port 3128 ssl-bump tls-cert=/etc/squid/tls/pop-ca.pem generate-host-certificates=on dynamic_cert_mem_cache_size=4MB
CONF
cat > /etc/squid/conf.d/20-intercept.conf <<'CONF'
# intercepted traffic: plain HTTP on 3129, TLS on 3130 (nftables redirects both here)
http_port 3129 intercept
https_port 3130 intercept ssl-bump tls-cert=/etc/squid/tls/pop-ca.pem generate-host-certificates=on dynamic_cert_mem_cache_size=4MB
CONF
cat > /etc/squid/conf.d/40-tls.conf <<'CONF'
# the helper that makes and caches the certificates Squid presents, and the roots it checks the real sites against
sslcrtd_program /usr/lib/squid/security_file_certgen -s /var/spool/squid/ssl_db -M 4MB
tls_outgoing_options cafile=/etc/squid/tls/web-roots.pem
# step 1: read the client's hello (the server name), then decrypt everything
acl step1 at_step SslBump1
ssl_bump peek step1
ssl_bump bump all
CONF
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "wg-br2" tcp dport 80 redirect to :3129
    iifname "wg-br2" tcp dport 443 redirect to :3130
  }
}
NFT
systemctl restart squid
```

Each setting is in the table under "Why a proxy can't read HTTPS". The new nftables line sends branch 2's
TLS to port 3130, the same way port 80 went to 3129. Now read the certificate from `pc1`:

```bash on:pc1
openssl s_client -proxy pop1:3128 -connect www.news.example:443 -servername www.news.example </dev/null 2>/dev/null | grep -E '^(subject|issuer)='
curl -s -x http://pop1:3128 https://www.news.example/
```

```text
subject=CN=www.news.example
issuer=O=Harbor Freight Lines, CN=Harbor PoP Inspection CA
Harbor Daily News: today's headlines
```

And from `pc2`, which has no proxy setting:

```bash on:pc2
openssl s_client -connect www.news.example:443 -servername www.news.example </dev/null 2>/dev/null | grep '^issuer='
curl -s https://www.news.example/
```

```text
issuer=O=Harbor Freight Lines, CN=Harbor PoP Inspection CA
Harbor Daily News: today's headlines
```

`pop1`'s log has both:

```text
1798096883.386 203.0.113.2 TCP_MISS/200 GET https://www.news.example/ sni=www.news.example tls=bump
1798096889.346 10.2.0.10 NONE_NONE/000 CONNECT 192.0.2.11:443 sni=www.news.example tls=bump
1798096889.353 10.2.0.10 TCP_MISS/200 GET https://www.news.example/ sni=www.news.example tls=bump
```

### What happened

The certificate's subject is still `www.news.example`, so the name matches, but the issuer is Harbor PoP
Inspection CA: the PoP made it. Neither curl nor openssl complained, because both laptops trust that CA. That
answers the Predict. Every TLS connection through the PoP is now readable there.

The log shows it two ways. The `GET https://www.news.example/` lines carry a full URL with `https`, which
Squid could only see by decrypting. And `pc2`'s intercepted connection first appears as
`CONNECT 192.0.2.11:443`: at step 1 Squid had only the address the till connected to; the name,
`sni=www.news.example`, came from the ClientHello it peeked at. That is why the never-decrypt list in the next
Part matches the SNI, not the address.

```quiz
question: "A guest's phone that doesn't trust Harbor PoP Inspection CA connects to www.news.example through the PoP now. What happens?"
choices:
  - text: "The phone rejects the certificate: it can't tell the PoP from an attacker in the middle"
    correct: true
    why: "The certificate is signed by a CA the phone doesn't know. Bumping works only for devices that trust the inspection CA."
  - text: "The page loads normally, because the subject name is right"
    why: "A correct name isn't enough: the certificate must also be signed by a CA the device trusts."
  - text: "Squid detects the phone and splices instead"
    why: "Squid can't see what a client trusts. It bumps by its rules, and the client decides whether to accept."
```

## Part 3: design the never-decrypt list

```show
title: Splice by name, bump the rest
text: Step through pop1 peeking at two ClientHellos and deciding each by the never-decrypt list.
simulate:
  - caption: pc1 opens TLS to www.bank.example. Squid peeks at the ClientHello and finds bank.example on the never-decrypt list.
    send:
      - {path: [pc1, br1, inet, pop1], label: "Hello bank", color: "#1c7ed6", pdu: {proto: "TLS ClientHello", SNI: "www.bank.example"}}
    ports: {pop1:eth1: {text: splice, tone: ok}}
  - caption: Squid splices. The bytes go through unread, and pc1 gets the bank's own certificate, signed by Example Web Root CA.
    send:
      - {path: [pc1, br1, inet, pop1, inet, web], label: "TLS end to end", color: "#2b8a3e"}
  - caption: pc1 opens TLS to www.news.example. That name isn't on the list, so Squid bumps it and pc1 gets a certificate signed by the PoP's CA.
    send:
      - {path: [pc1, br1, inet, pop1], label: "Hello news", color: "#1c7ed6", pdu: {proto: "TLS ClientHello", SNI: "www.news.example"}}
    ports: {pop1:eth1: {text: bump, tone: warn}}
```

**Task 3.** The policy says banking and health stay private. Design the list that says so: which names, in
which form? Compare the category lists in `/etc/squid/categories/`, then write it on `pop1` and put the splice
rule in its place:

```bash on:pop1
cat > /etc/squid/never-decrypt <<'LIST'
# the PoP never decrypts people's banking or health: spliced by the TLS server name
.bank.example
.health.example
LIST
cat > /etc/squid/conf.d/40-tls.conf <<'CONF'
# the helper that makes and caches the certificates Squid presents, and the roots it checks the real sites against
sslcrtd_program /usr/lib/squid/security_file_certgen -s /var/spool/squid/ssl_db -M 4MB
tls_outgoing_options cafile=/etc/squid/tls/web-roots.pem
# step 1: read the client's hello (the server name); splice the never-decrypt list; decrypt the rest
acl step1 at_step SslBump1
acl never_decrypt ssl::server_name "/etc/squid/never-decrypt"
ssl_bump peek step1
ssl_bump splice never_decrypt
ssl_bump bump all
CONF
systemctl restart squid
```

| Line | Meaning |
|---|---|
| `.bank.example`, `.health.example` | the two domains and every name under them, as in a category list |
| `acl never_decrypt ssl::server_name "…"` | matches the name Squid knows at that step: the `CONNECT` name, the SNI, or the server certificate's name (squid.conf `acl`, `ssl::server_name`) |
| `ssl_bump splice never_decrypt` | before `bump all`, so a listed name is spliced: rules are checked in order and the first match wins |

Read the certificate for all three sites from `pc1`:

```bash on:pc1
for s in www.bank.example www.health.example www.news.example; do openssl s_client -proxy pop1:3128 -connect $s:443 -servername $s </dev/null 2>/dev/null | grep -E '^(subject|issuer)='; done
```

```text
subject=CN=www.bank.example
issuer=O=Example Trust Services, CN=Example Web Root CA
subject=CN=www.health.example
issuer=O=Example Trust Services, CN=Example Web Root CA
subject=CN=www.news.example
issuer=O=Harbor Freight Lines, CN=Harbor PoP Inspection CA
```

Then ask for the casino over HTTPS, and read the log:

```bash on:pc1
curl -s -x http://pop1:3128 -o /dev/null -w 'casino https: %{http_code}\n' https://www.casino.example/
```

```text
casino https: 403
```

```text
1798096929.211 203.0.113.2 TCP_TUNNEL/200 CONNECT www.bank.example:443 sni=www.bank.example tls=splice
1798096929.224 203.0.113.2 TCP_TUNNEL/200 CONNECT www.health.example:443 sni=www.health.example tls=splice
1798096929.243 203.0.113.2 NONE_NONE/200 CONNECT www.news.example:443 sni=www.news.example tls=bump
1798096929.255 203.0.113.2 TCP_DENIED/200 CONNECT www.casino.example:443 sni=www.casino.example tls=bump
1798096929.256 203.0.113.2 NONE_NONE/403 GET https://www.casino.example/ sni=www.casino.example tls=-
```

### What happened

The bank and the clinic now show their own certificates, from Example Web Root CA: the laptop talks to them
end to end, and the PoP's log has only `TCP_TUNNEL ... tls=splice`, the name and nothing else. The news site is
still bumped. That is the policy, and the certificate proves it from the laptop's side: anyone can check which
of their sites the company reads.

The casino line shows a category still works on an HTTPS site: Squid denied the `CONNECT`
(`TCP_DENIED`) and sent its refusal page inside a bumped connection (`NONE_NONE/403 GET https://…`), so the
laptop sees a 403 instead of a broken connection. A spliced site could still be blocked by name, but it gets no
refusal page and no download scan: nothing inside it is visible. Splicing is a trade, and the list should be as
short as the policy allows.

```quiz
question: "A user opens https://www.bank.example/statement.pdf. What does pop1 see of it?"
choices:
  - text: "The name www.bank.example and the amount of data, not the path or the file"
    correct: true
    why: "The bank is spliced: Squid read the SNI in the ClientHello and passed the rest through unread."
  - text: "The full URL, but not the file's contents"
    why: "The path is inside the encrypted session. Only a bumped connection shows it."
  - text: "Nothing: spliced connections don't reach Squid"
    why: "They do. Squid peeks at the ClientHello, decides, and logs the name and the splice."
```

## Part 4: Explore: what decrypting costs

```show
title: One page, bumped or spliced
text: "The two ways pop1 can carry pc1's HTTPS page to www.news.example. The Runs tab's lever switches between them."
simulate:
  - caption: Bumped. pop1 ends pc1's TLS with a certificate it signs, opens its own TLS to the site, and reads the page in between. Two handshakes, and a certificate to make the first time a name is seen.
    send:
      - {path: [pc1, br1, inet, pop1], label: "TLS 1 (PoP's CA)", color: "#e8590c"}
      - {path: [pop1, inet, web], label: "TLS 2 (site)", color: "#1c7ed6", at: 1}
    ports: {pop1:eth1: {text: "bump: decrypt", tone: warn}}
  - caption: Spliced. pop1 reads the server name in the ClientHello and passes every byte after it through. One handshake, end to end, and nothing for the PoP to read.
    send:
      - {path: [pc1, br1, inet, pop1, inet, web], label: "TLS end to end", color: "#2b8a3e"}
    ports: {pop1:eth1: {text: "splice: pass", tone: ok}}
```

The **Viewer**'s **Runs** tab has a lever for this lab:

| Lever | What it sets | The command it runs |
|---|---|---|
| **www.news.example at the PoP** | **Bump (decrypt)**, the lab's policy, or **Splice (never decrypt)** | writes `/etc/squid/never-decrypt` on `pop1` with or without `.news.example`, then `squid -k reconfigure` |

A run fetches `https://www.news.example/` from `pc1` through the proxy once a second, ten times, and shows the
average **One HTTPS page** time, the average time **Until TLS is up** (`curl`'s `time_appconnect`, from the start of
the request to the end of the TLS handshake), **The first page**, and whether `pc1` saw a certificate from the
PoP's CA. **Pin this run** keeps a run, and the next one is drawn over it.

1. Leave the lever at **Bump**, **▶ Run**, then **Pin this run**.
2. Set it to **Splice**, **▶ Run**.
3. Set it back to **Bump**, **▶ Run** again.

Which is faster, and by how much? Is the first bumped page slower than the rest, and why might that be (think of
the certificate `security_file_certgen` makes and caches)? In this lab the site is one hop from the PoP, so the
difference is the PoP's own work, not distance. Put the lever back at **Bump** before you check the lab.

## Verify

```console
labctl check sse-pop-categories-tls
```

## Security lens

- The inspection CA's key can sign a certificate for any site that every company device will believe. Treat it
  like the most sensitive key you own: only Squid can read `pop-ca.pem` here (mode 600), and a real PoP keeps it
  in a hardware security module or a CA used for nothing else, with a short lifetime.
- `tls_outgoing_options` is the laptop's safety net now. If Squid didn't check the sites' certificates, a fake
  site would look real to every user behind the PoP. Never turn that check off to make an error go away.
- The never-decrypt list is a privacy promise, not a control. A program can send a bank's name to another server
  (Squid's wiki warns that "not all servers" refuse that), so a spliced name says what a client asked for, not
  where its bytes went.
- Decrypted traffic is personal data in the PoP's memory and, if you log URLs, in its logs. Agree on what is
  logged, who reads it and for how long, with the same people who agreed to the never-decrypt list.

## Further consideration

1. Which other sites in your own organization would you splice, and for which reason: privacy, an application
   that pins its certificate, or a service everyone depends on?
2. A newer TLS extension, Encrypted Client Hello, hides the SNI from anyone on the path. What could the PoP still decide on,
   and what would you change in this design?
3. A guest network uses the same PoP. Its devices don't trust the inspection CA. What should the PoP do with
   their TLS?

## Reference

- [Squid wiki: SslBump Peek and Splice](https://wiki.squid-cache.org/Features/SslPeekAndSplice): the steps, peek, splice and bump, "Bump All Sites Except Banks", the warning about client-supplied names, (Concepts, Parts 2 and 3)
- [squid.conf ssl_bump](http://www.squid-cache.org/Doc/config/ssl_bump/): the actions and their order (Parts 2 and 3)
- [squid.conf http_port](http://www.squid-cache.org/Doc/config/http_port/) and [https_port](http://www.squid-cache.org/Doc/config/https_port/): `ssl-bump`, `tls-cert`, `generate-host-certificates`, `dynamic_cert_mem_cache_size` (Part 2)
- [squid.conf sslcrtd_program](http://www.squid-cache.org/Doc/config/sslcrtd_program/) and [tls_outgoing_options](http://www.squid-cache.org/Doc/config/tls_outgoing_options/): the certificate helper and the check of the real sites (Part 2)
- [squid.conf acl](http://www.squid-cache.org/Doc/config/acl/): `dstdomain`, `ssl::server_name`, `at_step` (Parts 1 and 3)
- [Squid wiki: SquidAcl](https://wiki.squid-cache.org/SquidFaq/SquidAcl): `.foo.com` and `foo.com` match differently (Concepts)
- [openssl-s_client(1)](https://docs.openssl.org/3.5/man1/openssl-s_client/): `-connect`, `-servername`, `-proxy` (Concepts)
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): Server Name Indication (Concepts)
- [RFC 8744 §2](https://www.rfc-editor.org/rfc/rfc8744.html#section-2): Issues and Requirements for Server Name Identification (SNI) Encryption in TLS (C. Huitema, July 2020), its use by middleboxes, including exempting healthcare and financial sites from inspection (Concepts)
- [RFC 8446 §9.3](https://www.rfc-editor.org/rfc/rfc8446.html#section-9.3): TLS 1.3's protocol invariants, a TLS-terminating middlebox must verify the original server's certificate (Concepts)
- Lab runs on Dec 24, 2026 (UTC): the headers, certificates and log lines above
