# Signing in to the intranet

## Introduction

**What this lab is about.** `krb-primer` tells Kerberos's story, and `krb-tickets-ssh` signed alice in to
`srv1` with a ticket through the Generic Security Service Application Program Interface (GSS-API). A web
server can accept the same kind of ticket, so the office's intranet can know who is reading it without a
password typed into every page.

**Where Negotiate came from.** The Hypertext Transfer Protocol (HTTP) scheme for Kerberos is called
Negotiate. Request for Comments (RFC) 4559, dated June 2006, defines it, and its title describes it as
authentication in Microsoft Windows.
The name comes from the Simple and Protected GSS-API Negotiation Mechanism (SPNEGO), which lets both sides
agree on a mechanism first. The mechanism behind the name Negotiate had an earlier specification. RFC 4178
(October 2005) replaces RFC 2478 (December 1998) to fix defects in it ([RFC 4178,
Abstract](https://www.rfc-editor.org/rfc/rfc4178.html)).

**Where this lab fits.** This is the third of the seven `krb-tickets` labs in the Kerberos module,
`id-kerberos`, after `krb-tickets-ssh`. It also lets a ticket travel on to another server (delegation),
which `krb-reading-trust` explains. Next, `krb-tickets-time-dns` shows what a wrong clock and a
mismatched name do to sign-ins like these.

## Before you start

- `krb-tickets-ssh`: a service principal with a random key, `ktadd` into a keytab with `kadmin -p alice/admin`,
  reading a keytab with `klist -k`, and the Ticket-Granting Service (TGS) exchange a login causes. This lab does
  the same for a web server.
- `krb-primer` and `reading-trust`: tickets, the TGS, keytabs and key version numbers (kvno).

## Scenario

Harbor's intranet runs on `web1`, on Apache. Today anyone who can reach it can read it, and the office wants it
to know who is reading. Typing a password into every internal page is what the office is trying to get away
from: alice already holds a Kerberos ticket from the morning's `kinit`. In this lab you give `web1` its own
service principal, turn on Kerberos sign-in in Apache with `mod_auth_gssapi`, and watch `curl` on alice's
workstation answer the server's challenge with a ticket. The page then greets her by her principal name, and
she never typed a password to the web server.

| Node | Role today |
|---|---|
| `kdc1` | the Key Distribution Center (KDC) for the realm `HARBOR.TEST`, and its admin server |
| `ns1` | Domain Name System (DNS) for `harbor.test`, forward and reverse records |
| `kdc2` | a second KDC, idle until `krb-tickets-replica` |
| `kdc3` | the partner company's machine, idle until `krb-tickets-crossrealm` |
| `web1` | the intranet, Apache 2.4 at `10.30.0.22`, installed but off |
| `ws1` | alice's workstation at `10.30.0.31`, with `curl` and the Kerberos tools |

**Lab credentials** (lab-local test values): `alice` / `Alice-2026`, the administrator `alice/admin` /
`Admin-2026`.

> **What's real here.** The Massachusetts Institute of Technology (MIT) Kerberos, Apache 2.4.72 and
> `mod_auth_gssapi` 1.6.4 are Debian's own packages, configured as on any Debian server. Only the network is
> small: one switch, one KDC, one DNS server.

## Concepts for this lab

### A web server that asks for a ticket

The Hypertext Transfer Protocol (HTTP) has a standard way for a server to say "who are you?": the reply
`401 Unauthorized` with a `WWW-Authenticate` header naming a scheme. For Kerberos the scheme is called
**Negotiate**, defined in Request for Comments (RFC) 4559.

The browser, or `curl`, then sends the same request again with an `Authorization:
Negotiate <token>` header. The token is a Generic Security Service API (GSS-API) token in base64, and inside
it is a Kerberos service ticket for the web server plus an authenticator, the same pair `ssh` sent to `srv1`
in `krb-tickets-ssh`.

The token isn't Kerberos alone: it is wrapped in the Simple and Protected GSS-API Negotiation Mechanism
(SPNEGO, RFC 4178), which lets both sides agree on a mechanism first. That is where the name "Negotiate"
comes from. RFC 4178 describes SPNEGO as a pseudo-security mechanism that lets GSS-API peers choose from a
common set of mechanisms. When the chosen mechanism offers per-message integrity, the peers exchange
integrity tokens to confirm that nobody modified the mechanism list, so an attacker can't force a mechanism
the peers didn't prefer.

RFC 4559 §6 lists two limits of this scheme:

- It authenticates the user to the server but gives no protection to the HTTP headers or data, so the RFC
  suggests other mechanisms such as Transport Layer Security (TLS) for confidentiality.
- A proxy between client and server must take care not to share authenticated connections between different
  clients, or the server can lose track of its security context associations.

Here is how the five steps play out on the wire:

| Step | Who | HTTP | What it carries |
|---|---|---|---|
| 1 | client | `GET /intranet/` | nothing yet |
| 2 | server | `401`, `WWW-Authenticate: Negotiate` | no token: "send me one" (RFC 4559 §4.1) |
| 3 | client | (to the KDC) a Ticket-Granting Service request (TGS-REQ) for `HTTP/web1.harbor.test` | alice's ticket-granting ticket (TGT) |
| 4 | client | `GET`, `Authorization: Negotiate YII…` | the service ticket and an authenticator |
| 5 | server | `200 OK`, `WWW-Authenticate: Negotiate oYG…` | the page, and a token that proves the server, too |

### The HTTP service principal

A web server's principal is `HTTP/<host name>@REALM`, with `HTTP` in capitals (RFC 4559 §4.1). The client
builds that name from the host name in the Uniform Resource Locator (URL); it never asks the server what
its principal is. RFC 4120 §1.3 gives the general reason to be careful here: the client has to decide which
principal it intends to talk to, and should do that from the user's input and configuration rather than from
data an attacker could change.

The operational consequence is that the principal in the KDC and keytab must match
the exact name people type, here `web1.harbor.test`.

### mod_auth_gssapi

Apache's Kerberos sign-in comes from the module `mod_auth_gssapi`. Three lines from its README control
which scheme Apache advertises, where it reads its secret key, and which GSS-API mechanisms it will accept:

| Line | Means |
|---|---|
| `AuthType GSSAPI` | this location is protected by GSS-API (Negotiate) sign-in |
| `GssapiCredStore keytab:/etc/apache2/http.keytab` | where Apache finds its own key; Apache needs read access to it |
| `GssapiAllowedMech krb5` | accept Kerberos only; with no such line, every mechanism installed on the server is allowed |

`Require valid-user` (Apache's `mod_authz_core`) then lets in anyone who signed in, and nobody who didn't.

## Part 1 — A key for the web server

### The idea

Apache on `web1` must open the service tickets clients bring, and for that it needs the long-term key of
`HTTP/web1.harbor.test`, in a keytab.

Why give Apache its own keytab instead of adding the HTTP key to
the host's default keytab? MIT says a host's keytab should be readable only by root, and that a service's
keytab should sit where the service can read it ([MIT Kerberos, Application servers](https://web.mit.edu/kerberos/krb5-latest/doc/admin/appl_servers.html)).
Unlike `sshd`, Apache starts as root and then answers requests as an unprivileged user and group set in its
configuration ([Apache mod_unixd, User](https://httpd.apache.org/docs/2.4/mod/mod_unixd.html#user)). On this
Debian host that group is `www-data`, as the listing below shows.

The rest is this lab's design choice, not a rule from either project: a separate keytab with group
`www-data` and mode `640` lets Apache read its own HTTP key, while the host's default keytab stays
root-only. Root may write the file, and others get nothing.

```show
title: "The HTTP key on kdc1 and web1"
text: "Step through making HTTP/web1.harbor.test and writing its key to Apache's keytab."
simplifies: "Only the aes256 entry is shown per kvno; the keytab holds an aes128 entry for each kvno too."
scene:
  type: table
  from: "krb-tickets-web, MIT Kerberos on web1: kadmin -p alice/admin addprinc -randkey, then ktadd"
tables:
  "kdc1 database":
    columns: [principal, kvno, key]
    rows: []
  "/etc/apache2/http.keytab":
    columns: [principal, kvno, enctype, mode]
    rows: []
simulate:
  - caption: "addprinc -randkey makes the principal on kdc1 with a random key, kvno 1. Nobody knows a password for it."
    tables: {"kdc1 database": {set: [["HTTP/web1.harbor.test", "1", "random"]]}}
  - caption: "ktadd asks kadmind to randomize the key again and writes the new one into the keytab: kvno 2, on both sides."
    tables: {"kdc1 database": {set: [["HTTP/web1.harbor.test", "2", "random"]]}, "/etc/apache2/http.keytab": {set: [["HTTP/web1.harbor.test", "2", "aes256-cts-hmac-sha1-96", "as ktadd made it"]]}}
  - caption: "chgrp www-data and chmod 640: Apache's group may read the key, others may not."
    tables: {"/etc/apache2/http.keytab": {set: [["HTTP/web1.harbor.test", "2", "aes256-cts-hmac-sha1-96", "640 root:www-data"]]}}
    mark: {"/etc/apache2/http.keytab": {"HTTP/web1.harbor.test": ok}}
```

**Predict.** `klist -k` will list the key with a kvno. Will it be 1, the number the principal was made with,
or something else?

**Task 1.** On `web1`, as the administrator `alice/admin`, make the HTTP principal with a random key, write its
key into `/etc/apache2/http.keytab`, and give the file to Apache's group:

```bash on:web1
kadmin -p alice/admin -q "addprinc -randkey HTTP/web1.harbor.test"
kadmin -p alice/admin -q "ktadd -k /etc/apache2/http.keytab HTTP/web1.harbor.test"
chgrp www-data /etc/apache2/http.keytab
chmod 640 /etc/apache2/http.keytab
ls -l /etc/apache2/http.keytab
klist -k -e /etc/apache2/http.keytab
```

- Each `kadmin` asks `Password for alice/admin@HARBOR.TEST:`; type `Admin-2026`. The lab's own solution script
  passes it with `-w` because nobody is there to type it; at a keyboard, let `kadmin` prompt.
- `-randkey` gives the principal a random key: a service never types a password (MIT kadmin, `add_principal`).
- `-k` names the keytab. Without it, `ktadd` writes to `/etc/krb5.keytab`, the host keytab `sshd` reads.
- `klist -k -e` lists a keytab's entries, with `-e` adding each key's encryption type (enctype).

### What happened

```text
-rw-r----- 1 root www-data 170 Dec 24 01:06 /etc/apache2/http.keytab
Keytab name: FILE:/etc/apache2/http.keytab
KVNO Principal
---- --------------------------------------------------------------------------
   2 HTTP/web1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   2 HTTP/web1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
```

The file is `rw-r-----`, owner root, group `www-data`. There are two entries, one per enctype the KDC supports
by default, aes256 and aes128 (MIT `kdc.conf`, `supported_enctypes`). Both are kvno 2, not 1: `ktadd`
randomizes the key as it writes it, unless you give it `-norandkey`, so writing a keytab makes a new key
version (MIT kadmin, `ktadd`). Run `ktadd` a second time and any keytab that still holds kvno 2 is out of date.

```quiz
question: "Why is http.keytab 640 root:www-data, when srv1's host keytab in krb-tickets-ssh is 600 root?"
choices:
  - text: "Apache's workers run as www-data, and they must read the key to open tickets"
    correct: true
    why: "The group gets read, nobody else gets anything; root stays the only one who can change it."
  - text: "HTTP keys are less secret than host keys"
    why: "Anyone with this file can pose as the intranet to every client. It is as secret as a password."
  - text: "mod_auth_gssapi refuses a keytab with mode 600"
    why: "Its README asks only for read access by the Apache server; a 600 root file just can't be read by www-data."
```

## Part 2 — Apache asks for Negotiate

### The idea

Now Apache must ask for the ticket. The intranet's location gets `AuthType GSSAPI` and `Require valid-user`,
and from then on a request without a ticket gets `401` and `WWW-Authenticate: Negotiate`. Debian splits
Apache's configuration into pieces you turn on by name: `a2enmod` turns on modules, `a2enconf` turns on a file
from `conf-available` (Debian a2enmod(8), a2enconf(8)).

```show
title: "curl -i http://web1.harbor.test/intranet/ with no ticket"
text: "Step through a request to the protected intranet from a client that offers no ticket."
simplifies: "The TCP connection and Apache's internal phases are left out."
scene:
  type: ladder
  from: "krb-tickets-web, Apache 2.4.72 with mod_auth_gssapi 1.6.4 on web1, curl 8.14.1 on ws1"
  parties: [{ws1: "curl (ws1)"}, {web1: "Apache (web1)"}]
simulate:
  - caption: "curl asks for the page, with no Authorization header."
    send: [{from: ws1, to: web1, label: "GET /intranet/"}]
  - caption: "/intranet is AuthType GSSAPI with Require valid-user, and nobody signed in. Apache answers 401 and names the scheme it wants: Negotiate, with no token yet."
    send: [{from: web1, to: ws1, label: "401, WWW-Authenticate: Negotiate",
            pdu: {proto: HTTP response, status: "401 Unauthorized", WWW-Authenticate: "Negotiate", Server: "Apache/2.4.72 (Debian)"}, tag: [WWW-Authenticate]}]
    mark: {web1: "who are you?"}
  - caption: "Plain curl doesn't know how to answer; it prints the 401 and stops. A browser, or curl --negotiate, would try again with a ticket."
```

**Predict.** `/var/www/intranet/index.shtml` prints `REMOTE_USER`. Before anyone signs in, will Apache send the
page with an empty name, or not send it at all?

**Task 2.** On `web1`, write the intranet's configuration, turn on the two modules and the file, and start
Apache:

```bash on:web1
cat > /etc/apache2/conf-available/intranet.conf <<'CONF'
Alias /intranet /var/www/intranet
<Directory /var/www/intranet>
    Options +Includes
    AddOutputFilter INCLUDES .shtml
    DirectoryIndex index.shtml
    AuthType GSSAPI
    AuthName "Harbor intranet"
    GssapiCredStore keytab:/etc/apache2/http.keytab
    GssapiAllowedMech krb5
    Require valid-user
</Directory>
CONF
a2enmod -q include auth_gssapi
a2enconf -q intranet
systemctl enable --now apache2
systemctl reload apache2
apache2ctl -M | grep -E 'auth_gssapi|include'
```

- `Options +Includes`, `AddOutputFilter INCLUDES .shtml` and `DirectoryIndex index.shtml` let Apache fill in
  the page's `<!--#echo var="REMOTE_USER" -->` with the signed-in name (Apache `mod_include`).
- The last five lines inside `<Directory>` are the sign-in: the README's three, a name for the realm of pages,
  and who may enter.
- `apache2ctl -M` lists the modules Apache has loaded.

Then, on `ws1`, ask for the page without a ticket:

```bash on:ws1
curl -i http://web1.harbor.test/intranet/
```

### What happened

Before Task 2, Apache wasn't running on `web1`, and `curl` from `ws1` got no answer at all. Now, on `web1`:

```text
 auth_gssapi_module (shared)
 include_module (shared)
```

…and on `ws1` (the error page is cut short):

```text
HTTP/1.1 401 Unauthorized
Date: Thu, 24 Dec 2026 01:06:53 GMT
Server: Apache/2.4.72 (Debian)
WWW-Authenticate: Negotiate
Content-Length: 503
Content-Type: text/html; charset=iso-8859-1

<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html><head>
```

Both modules are loaded. The intranet now answers `401 Unauthorized` with `WWW-Authenticate: Negotiate`, and
the header carries no token, as RFC 4559 §4.1 says the first challenge doesn't. The body is Apache's own error
page, not the intranet: nothing behind `Require valid-user` is sent to someone who hasn't signed in.

```quiz
question: "What does WWW-Authenticate: Negotiate, with nothing after it, ask the client to do?"
choices:
  - text: "Send the request again with an Authorization: Negotiate header holding a GSS-API token"
    correct: true
    why: "RFC 4559: the first challenge has no token; the client retries with one."
  - text: "Send alice's password in the next request"
    why: "Negotiate carries a ticket, never a password. Basic is the scheme that sends passwords."
  - text: "Go to the KDC and ask it for the page"
    why: "The KDC hands out tickets, not web pages. The client asks it for a ticket, then asks web1 again."
```

## Part 3 — Signed in with a ticket

### The idea

`curl --negotiate` has alice's TGT in her ticket cache, so it asks the KDC for a ticket for
`HTTP/web1.harbor.test`, wraps it in a SPNEGO token, and sends it with the request. In this lab's runs curl
sent the token with its first request, without waiting for a `401`: Apache's log has one `200` per call.

Apache opens the ticket with the key from Part 1, and now knows it is alice. Its `200` reply carries a token
of its own, so curl can check that it reached the real `web1` too. That is **mutual authentication**; RFC
4559 §4.1 says a 200 reply "can also carry" a `WWW-Authenticate` header with the final leg of the sign-in.

```show
title: "curl --negotiate -u : http://web1.harbor.test/intranet/ as alice"
text: "Step through alice's sign-in to the intranet: the TGS exchange, the request with its token, and the 200."
simplifies: "The KDC's reply is drawn as one message; the 401 of Part 2 comes only to a request with no token."
scene:
  type: ladder
  from: "krb-tickets-web: curl 8.14.1 on ws1, MIT KDC on kdc1, Apache 2.4.72 on web1"
  parties: [{ws1: "curl as alice (ws1)"}, {kdc1: "KDC (kdc1)"}, {web1: "Apache (web1)"}]
simulate:
  - caption: "curl needs a ticket for the host in the URL. It sends a TGS-REQ to the KDC with alice's TGT, for HTTP/web1.harbor.test."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ: HTTP/web1.harbor.test",
            pdu: {proto: KRB TGS-REQ, sname: "HTTP/web1.harbor.test", realm: "HARBOR.TEST", ticket: "krbtgt/HARBOR.TEST"}, tag: [sname]}]
  - caption: "The KDC answers with a service ticket locked with web1's HTTP key, kvno 2. alice's cache now holds two tickets."
    send: [{from: kdc1, to: ws1, label: "TGS-REP: ticket for HTTP/web1"}]
    mark: {ws1: "2 tickets"}
  - caption: "curl sends the request with the ticket and an authenticator in a SPNEGO token. YII… in base64 is the start of a GSS-API initial token."
    send: [{from: ws1, to: web1, label: "GET, Authorization: Negotiate YII…",
            pdu: {proto: HTTP request, method: "GET /intranet/", Authorization: "Negotiate YIIDHAYGKwYBBQUC…"}, tag: [Authorization]}]
  - caption: "Apache opens the ticket with the key in http.keytab: the client is alice@HARBOR.TEST. It sends the page, and a token oYG… that proves it holds the HTTP key too."
    send: [{from: web1, to: ws1, label: "200 OK, WWW-Authenticate: Negotiate oYG…",
            pdu: {proto: HTTP response, status: "200 OK", WWW-Authenticate: "Negotiate oYG3MIG0…", body: "Signed in as alice@HARBOR.TEST."}, tag: [WWW-Authenticate]}]
    mark: {web1: "alice@HARBOR.TEST", ws1: "server proven"}
```

**Predict.** After the sign-in, how many tickets will `klist` list in alice's cache, and for which services?

**Task 3.** On `ws1`, as root, get alice a TGT and fetch the intranet as alice with her ticket. Then look at
the exchange in detail, and at her cache:

```bash on:ws1
su - alice -c 'kinit alice'
su - alice -c 'curl -s --negotiate -u : http://web1.harbor.test/intranet/'
su - alice -c 'curl -v --negotiate -u : http://web1.harbor.test/intranet/'
su - alice -c 'klist'
```

- `kinit` asks `Password for alice@HARBOR.TEST:`; type `Alice-2026`. That is the only password of the day.
- `--negotiate` turns on Negotiate (SPNEGO) in curl. `-u :` gives it an empty user name and password, which
  curl needs to start its sign-in code; with Negotiate it then uses the ticket cache (curl(1)).
- `-v` prints the request headers (`>`) and reply headers (`<`) as curl sends and gets them.

### What happened

The page, and the lines that matter from `curl -v` (the tokens are hundreds of characters long, cut here):

```text
<p>Signed in as alice@HARBOR.TEST.</p>
```

```text
* Server auth using Negotiate with user ''
> GET /intranet/ HTTP/1.1
> Authorization: Negotiate YIIDHAYGKwYBBQUCoIIDEDCCAwygDTALBgkqhkiG9xIBAgKiggL5BIIC9WCCAvEGCSqGSIb3EgECAgEAboI
< HTTP/1.1 200 OK
< WWW-Authenticate: Negotiate oYG3MIG0oAMKAQChCwYJKoZIhvcSAQICooGfBIGcYIGZBgkqhkiG9xIBAgICAG+BiTCBhqADAgEFoQMC
<p>Signed in as alice@HARBOR.TEST.</p>
```

…and alice's cache:

```text
Ticket cache: FILE:/tmp/krb5cc_1000
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 01:06:53  12/24/26 11:06:53  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/25/26 01:06:53
12/24/26 01:06:53  12/24/26 11:06:53  HTTP/web1.harbor.test@HARBOR.TEST
	renew until 12/25/26 01:06:53
```

Apache knows alice by her full principal name and put it in the page. Decoded, the client's token begins with
the object identifier 1.3.6.1.5.5.2, SPNEGO's (RFC 4178), and Apache's begins with a `negState` of 0,
`accept-completed`: Apache is done and has proved itself. alice's cache holds her TGT and a new ticket for
`HTTP/web1.harbor.test`, from the TGS exchange `curl` made. Run the `curl` again and it reuses that ticket
until it expires, without asking the KDC.

```quiz
question: "The 200 reply carries WWW-Authenticate: Negotiate oYG…. What is that token for?"
choices:
  - text: "It proves to curl that the server could open the ticket, so it holds the real HTTP key"
    correct: true
    why: "Mutual authentication: only the holder of HTTP/web1's key could make it (RFC 4559 §4.1)."
  - text: "It asks curl to sign in a second time"
    why: "The reply is 200 OK: the sign-in is done. The token finishes it."
  - text: "It is a new TGT for alice"
    why: "TGTs come only from the KDC, and the web server never sees alice's TGT."
```

### Which ticket, and why that name

`curl` never asked `web1` for its principal: it built `HTTP/` plus a host name and asked the KDC for that. Which
host name? MIT Kerberos by default looks the name up in DNS first, and if the reverse lookup of the address
names a host, it uses that name (krb5.conf(5), `dns_canonicalize_hostname` and `rdns`, both true by default).
So a URL with `web1`'s address still leads to `HTTP/web1.harbor.test`, because `ns1`'s pointer (PTR) record for
`10.30.0.22` names `web1.harbor.test`. `krb-tickets-time-dns` looks at names in depth.

```show
title: "curl --negotiate -u : http://10.30.0.22/intranet/ as alice"
text: "Step through how a URL with an address still leads to the ticket for HTTP/web1.harbor.test."
simplifies: "The 401 challenge is left out, and curl reuses the ticket from Part 3, so no TGS exchange is drawn."
scene:
  type: ladder
  from: "krb-tickets-web: MIT Kerberos on ws1, default canonicalization, ns1's harbor.test zones"
  parties: [{ws1: "curl as alice (ws1)"}, {ns1: "DNS (ns1)"}, {web1: "Apache (web1)"}]
simulate:
  - caption: "The URL names 10.30.0.22. Before it makes the service name, the Kerberos library asks DNS who that address is."
    send: [{from: ws1, to: ns1, label: "PTR 22.0.30.10.in-addr.arpa?"}]
  - caption: "ns1's reverse zone answers web1.harbor.test. The service name becomes HTTP/web1.harbor.test."
    send: [{from: ns1, to: ws1, label: "web1.harbor.test"}]
    mark: {ws1: "HTTP/web1 ticket"}
  - caption: "alice already holds that ticket from Part 3. curl sends it, and Apache opens it with the same key."
    send: [{from: ws1, to: web1, label: "GET, Authorization: Negotiate YII…"}, {from: web1, to: ws1, label: "200 OK"}]
  - caption: "Outcome: the principal follows the name DNS gives, not the text of the URL. A name DNS doesn't know, or one that points elsewhere, asks for a principal web1 has no key for."
```

After `kdestroy` removes alice's tickets, what will `curl --negotiate` get from the intranet? Try the
intranet by its address, and with no tickets at all, and read `web1`'s logs. `kdestroy` empties alice's
cache, so `kinit` again at the end, or Task 3's check finds no ticket:

```bash on:ws1
su - alice -c "curl -s -o /dev/null -w '%{http_code}\n' --negotiate -u : http://10.30.0.22/intranet/"
su - alice -c 'kdestroy'
su - alice -c "curl -s -o /dev/null -w '%{http_code}\n' --negotiate -u : http://web1.harbor.test/intranet/"
su - alice -c 'kinit alice'
```

```bash on:web1
tail -5 /var/log/apache2/access.log
grep gssapi /var/log/apache2/error.log
```

- `-w '%{http_code}\n'` prints only the reply's status code; `-o /dev/null` throws the page away (curl(1)).

### What happened

By address, then with no tickets:

```text
200
401
```

…and on `web1`, the access log, then the error log (trimmed):

```text
10.30.0.31 - - [25/Dec/2026:23:37:46 +0000] "GET /intranet/ HTTP/1.1" 401 696 "-" "curl/8.14.1"
10.30.0.31 - alice@HARBOR.TEST [25/Dec/2026:23:41:35 +0000] "GET /intranet/ HTTP/1.1" 200 545 "-" "curl/8.14.1"
10.30.0.31 - alice@HARBOR.TEST [25/Dec/2026:23:41:35 +0000] "GET /intranet/ HTTP/1.1" 200 545 "-" "curl/8.14.1"
10.30.0.31 - alice@HARBOR.TEST [25/Dec/2026:23:42:07 +0000] "GET /intranet/ HTTP/1.1" 200 545 "-" "curl/8.14.1"
10.30.0.31 - - [25/Dec/2026:23:42:07 +0000] "GET /intranet/ HTTP/1.1" 401 696 "-" "curl/8.14.1"
```

```text
[Thu Dec 24 01:06:53.018773 2026] [mpm_event:notice] [pid 422:tid 422] AH00489: Apache/2.4.72 (Debian) mod_auth_gssapi/1.6.4 configured -- resuming normal operations
```

The address worked, for the reason in the card. With no tickets, `curl` had nothing to answer the challenge
with, and got `401`. In the access log, the third field is the user who signed in (Apache `mod_log_config`,
`%u`): `alice@HARBOR.TEST` on every `200`, `-` on every `401`. The five lines, from a test run, are Part 2's
plain `curl`, Task 3's two requests, the address, and the request without tickets: one line per call, since
curl sent its token at once whenever it had a ticket. The error log names the module and its version when
Apache starts.

```quiz
question: "alice opens http://10.30.0.22/intranet/. Which ticket does curl send?"
choices:
  - text: "One for HTTP/10.30.0.22"
    why: "MIT canonicalizes the name first: the PTR record for 10.30.0.22 names web1.harbor.test."
  - text: "One for HTTP/web1.harbor.test, the name the reverse lookup gave"
    correct: true
    why: "dns_canonicalize_hostname and rdns are true by default (krb5.conf(5))."
  - text: "Her TGT"
    why: "A TGT is only for the KDC. A web server gets a service ticket for its own principal."
```

## Part 4 — A ticket that travels: delegation

### The idea

alice signs in to `srv1`, and from there wants the intranet. On `srv1` she has no TGT: her password never
went there, and the service ticket ssh showed `srv1` is only good for `srv1`. That is the classic
double-hop problem: without delegation, srv1 cannot prove it is acting as alice to web1.

Kerberos can send her TGT along, which is called **delegation**, if two things allow it:

- Her TGT must be **forwardable**, a flag "reset by default" that a client asks for in the Authentication
  Service (AS) request. `kinit -f` asks for it (RFC 4120 §2.6, MIT kinit docs).
- ssh, which speaks Kerberos through the Generic Security Service API (GSSAPI), spelled GSS-API in the RFCs,
  must forward it. `ssh -K` "enables GSSAPI-based authentication and forwarding (delegation) of
  GSSAPI credentials to the server" (ssh(1)). `GSSAPIDelegateCredentials` in `ssh_config` does the same,
  default no (ssh_config(5)).

Both defaults are off. RFC 4120 §2.6 calls authentication forwarding a proxy where the service granted is
complete use of the client's identity, so a forwarded TGT lets srv1 act as alice. `sshd` on `srv1` puts the
forwarded TGT in a cache for the session, and `GSSAPICleanupCredentials yes` destroys it at logout
(sshd_config(5)).

```show
title: "ssh -K srv1, then the intranet from srv1"
text: "Step through a forwarded TGT, from ws1 to srv1, and the TGS request srv1 then makes as alice."
simplifies: "The SSH key exchange and the GSS-API wrapping are left out."
scene:
  type: ladder
  from: "krb-tickets-web, MIT Kerberos and OpenSSH: kinit -f and ssh -K on ws1, curl on srv1"
  parties: [{ws1: "ws1 (alice)"}, {kdc1: "kdc1 (KDC)"}, {srv1: "srv1 (sshd, curl)"}, {web1: "web1 (Apache)"}]
simulate:
  - caption: "kinit -f: the AS reply carries a TGT with the FORWARDABLE flag."
    send: [{from: ws1, to: kdc1, label: "AS-REQ, option FORWARDABLE"}, {from: kdc1, to: ws1, label: "TGT, flags F R I A"}]
  - caption: "ssh -K: before the sign-in, the client asks the KDC for a FORWARDED copy of the TGT, for use on srv1."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ krbtgt, FORWARDED"}, {from: kdc1, to: ws1, label: "forwarded TGT"}]
  - caption: "The sign-in to srv1 carries the forwarded TGT, locked with the session key. sshd stores it in a cache for alice's session."
    send: [{from: ws1, to: srv1, label: "AP-REQ + forwarded TGT"}]
    mark: {srv1: "alice's TGT (f)"}
  - caption: "On srv1, curl --negotiate asks the KDC for HTTP/web1 with that TGT, from srv1's address."
    send: [{from: srv1, to: kdc1, label: "TGS-REQ HTTP/web1 (10.30.0.21)"}, {from: kdc1, to: srv1, label: "ticket"}]
  - caption: "web1 sees alice@HARBOR.TEST, from 10.30.0.21: alice, through srv1, with no password typed on srv1."
    send: [{from: srv1, to: web1, label: "GET, Negotiate"}, {from: web1, to: srv1, label: "200 OK"}]
    mark: {web1: "alice from srv1"}
```

**Predict.** Without `-K`, what will `klist` print on `srv1`, and what will the intranet answer?

**Task 4.** On `ws1`, as alice, get a forwardable TGT. Sign in to `srv1` without forwarding first, then
with it, and fetch the intranet from there each time:

```bash on:ws1
su - alice
kinit -f alice
klist -f
ssh -n srv1.harbor.test 'klist; curl -s --negotiate -u : http://web1.harbor.test/intranet/'
ssh -n -K srv1.harbor.test 'klist -f; curl -s --negotiate -u : http://web1.harbor.test/intranet/'
exit
```

```bash on:web1
tail -4 /var/log/apache2/access.log
```

- `klist -f` prints each ticket's flags: `F` forwardable, `f` forwarded, `R` renewable, `I` initial, `A`
  pre-authenticated (MIT klist docs).
- The quotes keep the commands after the host name together: ssh runs them on `srv1`.

### What happened

`klist -f` on `ws1` after `kinit -f`:

```text
Valid starting     Expires            Service principal
12/25/26 23:43:17  12/26/26 09:43:17  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 23:43:17, Flags: FRIA
```

`F` is new: forwardable. Without `-K`, on `srv1`:

```text
klist: No credentials cache found (filename: /tmp/krb5cc_1000)
```

…and `curl` got Apache's `401 Unauthorized` page. With `-K`:

```text
Ticket cache: FILE:/tmp/krb5cc_1000_WciJO3nFGG
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/25/26 23:44:46  12/26/26 09:43:17  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 23:43:17, Flags: FfRAT
<h1>Harbor intranet</h1>
<p>Signed in as alice@HARBOR.TEST.</p>
```

`sshd` made a cache for the session, with a random suffix. The TGT in it is new (valid from 23:44:46) but
keeps the original's expiry, and its flags say what happened: `f` forwarded, and `T`, transit policy
checked (MIT klist docs). There is no `I`: it didn't come from the AS exchange. `web1`'s log:

```text
10.30.0.21 - - [25/Dec/2026:23:44:01 +0000] "GET /intranet/ HTTP/1.1" 401 696 "-" "curl/8.14.1"
10.30.0.21 - alice@HARBOR.TEST [25/Dec/2026:23:44:47 +0000] "GET /intranet/ HTTP/1.1" 200 545 "-" "curl/8.14.1"
```

Both from `srv1`, `10.30.0.21`: the first had no token to send, the second signed in as alice. Whoever is root
on `srv1` while her session lasts could use that forwarded TGT too, which is why `GSSAPIDelegateCredentials`
is off by default and `-K` is a choice made per sign-in.

```quiz
question: "Why did curl on srv1 get a 401 when alice signed in without -K?"
choices:
  - text: "Her session on srv1 had no TGT, so curl couldn't ask the KDC for an HTTP ticket"
    correct: true
    why: "Without delegation, nothing on srv1 holds a credential of alice's; the ssh ticket was for srv1 itself."
  - text: "web1 refuses requests from srv1's address"
    why: "Nothing in mod_auth_gssapi's settings here filters by address; with -K the same request got 200."
  - text: "Her ticket for host/srv1 isn't valid for HTTP"
    why: "True, but that ticket never left ws1's side of the exchange in a form curl could use; curl needs a TGT."
```

## Part 5 — A script with its own key

### The idea

A nightly report on `srv1` fetches the intranet with nobody there to type a password. Borrowing a person's
TGT would let the job act with that person's privileges, and a human password written into a script
stops working when the person changes it.

Instead, the job gets a principal of its own, `svc-report`, with a random key, and a keytab only its local
account can read, `/etc/svc-report.keytab`. `kinit -k -t` gets a TGT from a key in a keytab instead of a
password (MIT kinit docs): the same keytab idea as `srv1`'s host key, used by a client.

Because the job signs in as its own principal, the server's records name the job rather than a person, and
its key can be changed without touching any human account. Anyone who can read that keytab can be
`svc-report`, so it is `600` and owned by the account that runs the script.

```show
title: "svc-report signs in from its keytab"
text: "Step through the service account's principal, its keytab, and one run of the script."
simplifies: "Pre-authentication is drawn as one exchange; the 401 and the TGS exchange are one step."
scene:
  type: table
  from: "krb-tickets-web, MIT Kerberos on srv1: kadmin, kinit -k -t, curl --negotiate"
tables:
  "svc-report":
    columns: [piece, where, state]
    rows: []
simulate:
  - caption: "addprinc -randkey svc-report: a principal nobody knows a password for."
    tables: {"svc-report": {set: [[principal, kdc1, "random key"]]}}
  - caption: "ktadd writes its keys to /etc/svc-report.keytab on srv1; chown and chmod 600 give it to the svc-report account alone."
    tables: {"svc-report": {set: [[keytab, srv1, "600 svc-report"]]}}
    mark: {"svc-report": {keytab: ok}}
  - caption: "The script runs kinit -k -t /etc/svc-report.keytab svc-report, then curl --negotiate, then kdestroy."
    tables: {"svc-report": {set: [[run, "srv1 to web1", "200 as svc-report"]]}}
    mark: {"svc-report": {run: ok}}
  - caption: "Outcome: the job signs in as itself. Removing its access means removing one principal, not changing a person's password."
```

**Predict.** alice runs the same `kinit -k -t /etc/svc-report.keytab svc-report` on `srv1`. What happens?

**Task 5.** On `srv1`, as root, make the local account, the principal and its keytab, and the script. Then
run the script once as `svc-report`:

```bash on:srv1
useradd -r -m -s /usr/sbin/nologin svc-report
kadmin -p alice/admin -q "addprinc -randkey svc-report"
kadmin -p alice/admin -q "ktadd -k /etc/svc-report.keytab svc-report"
chown svc-report:svc-report /etc/svc-report.keytab
chmod 600 /etc/svc-report.keytab
klist -k -e /etc/svc-report.keytab
cat > /usr/local/bin/intranet-report <<'SH'
#!/bin/sh
export KRB5CCNAME=FILE:/tmp/krb5cc_svc-report
kinit -k -t /etc/svc-report.keytab svc-report || exit 1
curl -s --negotiate -u : http://web1.harbor.test/intranet/
kdestroy
SH
chmod 755 /usr/local/bin/intranet-report
printf '*/15 * * * * svc-report /usr/local/bin/intranet-report >/dev/null\n' > /etc/cron.d/intranet-report
su -s /bin/sh svc-report -c /usr/local/bin/intranet-report
su -s /bin/sh alice -c 'kinit -k -t /etc/svc-report.keytab svc-report'
```

```bash on:web1
tail -2 /var/log/apache2/access.log
```

- Each `kadmin` asks for `Admin-2026`. `-r` makes a system account, and `/usr/sbin/nologin` means nobody
  signs in as it.
- `KRB5CCNAME` gives the job a cache of its own, and `kdestroy` throws its tickets away when it is done.
- The `cron.d` line has `cron`, enabled on `srv1`, run the script every 15 minutes as `svc-report` (crontab(5)); you run it once by hand
  so as not to wait.

### What happened

`ktadd` gave the new principal its keys, and the keytab is the account's alone:

```text
Entry for principal svc-report with kvno 2, encryption type aes256-cts-hmac-sha1-96 added to keytab WRFILE:/etc/svc-report.keytab.
Entry for principal svc-report with kvno 2, encryption type aes128-cts-hmac-sha1-96 added to keytab WRFILE:/etc/svc-report.keytab.
-rw------- 1 svc-report svc-report 146 Dec 25 23:46 /etc/svc-report.keytab
```

kvno 2, not 1: `-randkey` makes a key, and `ktadd` makes a new random one as it writes it (MIT kadmin docs,
`ktadd`). The script, as `svc-report`, in a test run with `klist` added after its `kinit`:

```text
Ticket cache: FILE:/tmp/krb5cc_svc-report
Default principal: svc-report@HARBOR.TEST

Valid starting     Expires            Service principal
12/25/26 23:47:16  12/26/26 09:47:16  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 23:47:16
<h1>Harbor intranet</h1>
<p>Signed in as svc-report@HARBOR.TEST.</p>
```

alice tried the same keytab:

```text
kinit: Pre-authentication failed: Permission denied while getting initial credentials
```

She can't read the file, so she has no key to pre-authenticate with. On `web1`, the last line:

```text
10.30.0.21 - svc-report@HARBOR.TEST [25/Dec/2026:23:47:16 +0000] "GET /intranet/ HTTP/1.1" 200 550 "-" "curl/8.14.1"
```

```quiz
question: "The report job's keytab is copied to a laptop. What can the laptop's owner do with it?"
choices:
  - text: "Get tickets as svc-report from anywhere the KDC can be reached, until its key is changed"
    correct: true
    why: "A keytab holds the long-term key; kinit -k -t needs nothing else."
  - text: "Nothing, because the keytab only works on srv1"
    why: "A client keytab isn't tied to a host; the KDC doesn't check where kinit runs."
  - text: "Read alice's tickets"
    why: "It holds svc-report's key only. Tickets for alice are locked with other keys."
```

## Summary

- A web server asks for a ticket with the Negotiate scheme: a 401 reply that names it. The client answers
  with a token that holds a service ticket and an authenticator.
- The client builds the web server's principal from the host name in the URL, after DNS by default. The
  principal in the KDC and in the keytab must match that name.
- You gave web1 its own HTTP principal, in a keytab that root and Apache's group can read, separate from
  the host's root-only keytab.
- With Kerberos sign-in on, nothing behind it is sent to a client without a ticket. alice's request with a
  ticket got the page with her principal name in it, and she typed no password to the web server.
- Apache's reply carries a token of its own, so the client can check that it reached the real server.
- A ticket for srv1 is no use at web1. alice reached the intranet from srv1 only after a forwardable TGT
  was forwarded there, and a forwarded TGT gives that server complete use of her identity.
- An unattended job signs in with a principal and a keytab of its own. The logs then name the job, and its
  key can change without touching a person's account.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Negotiate | the HTTP sign-in scheme that carries Kerberos tokens in request and reply headers | A web server that asks for a ticket |
| Simple and Protected GSS-API Negotiation Mechanism (SPNEGO) | the wrapper around the token that lets both sides agree on a security mechanism first | A web server that asks for a ticket |
| HTTP service principal | the web server's Kerberos name: HTTP in capitals, then the host name people type | The HTTP service principal |
| Service keytab | a keytab for one service, kept where that service can read it, apart from the host's own | Part 1 — A key for the web server |
| Mutual authentication | the server's reply carries a token that proves the server to the client | Part 3 — Signed in with a ticket |
| Double-hop problem | a server the user signed in to can't prove to a second server that it acts for the user | Part 4 — A ticket that travels: delegation |
| Forwardable ticket | a TGT with the flag that lets it be sent on to another machine | Part 4 — A ticket that travels: delegation |
| Delegation | sending a TGT along, so that a server can act as the user | Part 4 — A ticket that travels: delegation |

## Verify

```bash
labctl check krb-tickets-web
```

## Security lens

- **The keytab is the intranet's password.** Anyone who copies `http.keytab` can pose as `web1` to every client
  and open every ticket meant for it. Keep it `640 root:www-data`, on local disk, and give each web server its
  own principal.
- **Negotiate signs you in; it doesn't encrypt the page.** RFC 4559 §6: the scheme authenticates the user and
  protects neither the headers nor the data. On a real intranet, serve it over HTTP Secure (HTTPS), HTTP inside Transport Layer Security (TLS).
- **Names matter.** The client trusts whatever host name DNS gives it for the principal. Protect the DNS that
  your Kerberos clients use, and name servers consistently forward and back.
- **Allow Kerberos only.** `GssapiAllowedMech krb5` keeps other installed GSS-API mechanisms off this location,
  so the only way in is a ticket from your KDC.
- **A valid ticket is not permission.** `Require valid-user` admits every principal of the realm, the report
  job included. Apache's `Require user alice@HARBOR.TEST svc-report@HARBOR.TEST` (mod_authz_user) admits only
  the names listed, as the principal names Apache logs.
- **Delegate on purpose.** A forwarded TGT is as good as alice's own on `srv1` until it expires: forward
  only to servers you trust, which is why `ssh` leaves `GSSAPIDelegateCredentials` off by default.

## Further consideration

1. `Require user` names principals one by one. How would you let in only one group, and where would that
   information come from?
2. The intranet runs over plain HTTP here. What could someone on the local area network (LAN) read from these requests, and what
   couldn't they reuse? What changes with HTTPS?
3. If a second web server answers for `intranet.harbor.test` too, which principal does a client ask for, and
   which keytab must hold it?

## Reference

- [RFC 4559: SPNEGO-based Kerberos and NTLM HTTP Authentication in Microsoft Windows](https://www.rfc-editor.org/rfc/rfc4559.html) (title and June 2006 date, Introduction; §4.1 Negotiate challenge and mutual authentication, §6 no protection of headers or data, proxy connection sharing)
- [RFC 4178: The Simple and Protected GSS-API Negotiation Mechanism](https://www.rfc-editor.org/rfc/rfc4178.html) (mechanism negotiation, protection of the mechanism list, obsoleting RFC 2478; October 2005, Introduction)
- [RFC 2478](https://www.rfc-editor.org/rfc/rfc2478.html): the earlier SPNEGO specification, December 1998 (Introduction)
- [RFC 4120: The Kerberos Network Authentication Service (V5)](https://www.rfc-editor.org/rfc/rfc4120.html)
  (§1.3 choosing a principal to communicate with, §2.6 forwardable tickets)
- [MIT Kerberos: Application servers](https://web.mit.edu/kerberos/krb5-latest/doc/admin/appl_servers.html) (a host keytab readable only by root; a service keytab readable by the service)
- [Apache mod_unixd](https://httpd.apache.org/docs/2.4/mod/mod_unixd.html) (User and Group; the server starts as root, then serves requests as the configured user)
- [mod_auth_gssapi README](https://github.com/gssapi/mod_auth_gssapi)
- [MIT Kerberos: kadmin (add_principal, ktadd)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html)
- [MIT Kerberos: klist](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html)
- [MIT Kerberos: krb5.conf (dns_canonicalize_hostname, rdns)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html)
- [MIT Kerberos: kdc.conf (supported_enctypes)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kdc_conf.html)
- [curl(1)](https://curl.se/docs/manpage.html)
- [a2enmod(8)](https://manpages.debian.org/trixie/apache2/a2enmod.8.en.html), [a2enconf(8)](https://manpages.debian.org/trixie/apache2/a2enconf.8.en.html)
- [Apache mod_include](https://httpd.apache.org/docs/2.4/mod/mod_include.html), [mod_log_config](https://httpd.apache.org/docs/2.4/mod/mod_log_config.html), [mod_authz_core](https://httpd.apache.org/docs/2.4/mod/mod_authz_core.html)
