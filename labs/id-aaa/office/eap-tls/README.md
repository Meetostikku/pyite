# EAP-TLS at the desk, and a one-time code for the routers

## Introduction

**Where the series left off.** `aaa-primer` tells the story of Authentication, Authorization and
Accounting (AAA) servers and the directory. So far in the `aaa-office` series, every desk login has sent
carol's password to radius1, inside a Transport Layer Security (TLS) tunnel, so that radius1 could check
it against the directory.

**The problem: a password is something you can lose.** Anything that sees a password can keep it: a
phishing page, a reused password on another site, a server that is broken into. A certificate works
the other way. The laptop proves that it holds a private key, and the key never leaves it, so there is
no password to steal at the desk. The cost is a certificate for each laptop, and a way to take one
back when a laptop is lost. For router logins, where a person still types a password, the answer is a
second factor: a code from the person's phone as well.

**Where it came from.** The Extensible Authentication Protocol's TLS method, EAP-TLS, was first published by Bernard Aboba and Dan Simon of Microsoft in October 1999 as Request for Comments (RFC) 2716, an
Experimental RFC for the Point-to-Point Protocol of dial-up links; RFC 5216 (March 2008) replaced it on the
Standards Track ([RFC 2716](https://www.rfc-editor.org/rfc/rfc2716.html), [RFC
5216](https://www.rfc-editor.org/rfc/rfc5216.html)).

**Where this lab fits.** This is the sixth and last lab of the `aaa-office` series, after
`aaa-office-accounting`. It builds the certificate answer in Part 2 of `aaa-primer`, and the one-time
code of Part 6. `aaa-troubleshooting` then ends the module with tickets on the same office.

## Before you start

- `aaa-office-radius-directory`: pc1 logs in at sw1 with 802.1X and EAP Tunneled TLS (EAP-TTLS), radius1
  checks carol's password with a bind to ldap1, and her group picks the Virtual LAN (VLAN).
- `aaa-office-accounting`: the office as that lab left it, with carol in staff (VLAN 10).

**Lab credentials** (lab-only test values): carol `Carol-2026`, dave `Dave-2026`, alice `Alice-2026`;
alice's one-time-code secret, as her phone holds it: `NBQXEYTPOIWWYYLCFVQWY2LDMUWW65DQ`. The lab's Certificate
Authority (CA) lives on ldap1 in `/etc/pyite/ca`; its key never leaves ldap1.

## Scenario

carol's laptop still sends her password, inside a tunnel, at every desk login, and radius1 sees it in the
clear to check it against the directory. Today the laptops prove who they are with a certificate instead,
a common way to run 802.1X. The directory still decides the VLAN. Then dave's laptop is stolen, and
you make his certificate useless the same day, without touching his directory entry. Last, the network
team's router logins get a second factor: alice's password alone no longer opens r1.

| Node | Address | Role today |
|---|---|---|
| ldap1 | 10.60.0.10 | OpenLDAP and the lab's CA: issues the laptops' certificates and the revocation list |
| radius1 | 10.60.0.11 | FreeRADIUS 3.2.7: will accept EAP-TLS and look the groups up in ldap1 |
| sw1 | 10.60.1.2 | the desk switch, hostapd on eth2 |
| pc1 | 10.60.10.10 / 10.60.30.10 | the desk: wpa_supplicant, the laptop's 802.1X program, today with a certificate for carol and one for dave |
| r1 | 10.60.0.1 | the router: Secure Shell (SSH) logins, checked by Remote Authentication Dial-In User Service (RADIUS) |
| noc1 | 10.60.0.20 | the network team's machine; `totp-code` plays alice's phone |

## Concepts for this lab

### A certificate instead of a password

EAP-TLS (Request for Comments (RFC) 5216, Extensible Authentication Protocol method 13) is a whole
Transport Layer Security (TLS) handshake used as a network login. The server shows its certificate, as in
EAP-TTLS. Then the laptop shows one of its own and proves, with its private key, that it holds it. No
password crosses the network, and none reaches the Remote Authentication Dial-In User Service (RADIUS) server: there is nothing to phish, reuse or
read off a server. That is the difference from `aaa-office-radius-directory`, where the Password Authentication Protocol (PAP) inside the
tunnel hands radius1 carol's password so it can bind to ldap1 with it.

| | EAP-TTLS with PAP (the labs so far) | EAP-TLS (this lab) |
|---|---|---|
| the laptop proves | it knows carol's password | it holds the private key of a certificate the office CA signed |
| the RADIUS server sees | the password, inside the tunnel | a certificate, no password |
| the directory is asked | to check the password (a bind) and for the groups | for the groups only |
| a leaver or a lost laptop | change the directory | revoke the certificate, and change the directory if the person left |

Why prove both sides? RFC 5216 gives the reason: the methods in the base EAP specification did not
authenticate both sides, and wireless networks need methods that offer mutual authentication and derive keys
for the link (RFC 5216 §1). A TLS handshake with certificates on both ends does both. The cost is the work
this lab does in Part 1: a certificate authority, one certificate per laptop, and a way to take certificates
back.

Hiding who logs in is optional in EAP-TLS. Implementations MAY support privacy: a peer configured for it
sends a privacy identity instead of its user name, and sends its certificate only inside a TLS session that
already provides confidentiality ([RFC 5216 §2.1.4](https://www.rfc-editor.org/rfc/rfc5216.html#section-2.1.4)).
This lab's pc1 sends the person's own name as its EAP identity, because radius1's name check below
compares it with the certificate.

### Who the certificate names

The certificate names a person: carol's has the subject `CN=carol`. The laptop also sends an EAP identity, a
plain name, before TLS starts. Those are two claims, and radius1 should insist they agree: FreeRADIUS's
`check_cert_cn` compares the certificate's Common Name (its CN) with a value you give it, here the User-Name
the laptop sent (FreeRADIUS `mods-available/eap`). Without it, anyone holding any office certificate could
sign in under carol's name and get carol's VLAN.

The groups still come from ldap1. radius1 looks the person up by that name, with its own read-only
account, and the same group policy as before picks the VLAN. The directory decides what carol gets; the
certificate only proves who she is.

### Taking a certificate back

A certificate is valid until it expires, 30 days for this lab's CA, years for many real ones. When a laptop
is stolen, the key on it must stop working today. The certificate authority (CA) publishes a **certificate
revocation list** (CRL, RFC 5280 §5): a list of the certificates it has withdrawn, by serial number, signed
by the CA so nobody can forge or shorten it, with a `Next Update` time by which a newer list will be out.
The RADIUS server checks each client certificate against the latest CRL it has and refuses one on the list.

The CRL protects the key, not the person. carol's directory entry, password and groups are untouched by a
revocation. That is the right tool for a stolen laptop. For someone who leaves the company, you do both:
take them out of the directory's groups, and revoke their certificates.

### A code that changes every 30 seconds

A Time-based One-Time Password (TOTP) is, per RFC 6238, a second factor: something you have, a phone, next to
something you know, the password. The phone and the server share one secret per person. Every 30
seconds both compute the same 6-digit code from that secret and the time:

| Step | What happens (RFC 6238 §4, RFC 4226 §5) |
|---|---|
| time step | T = the Unix time divided by X, rounded down; X is 30 seconds by default |
| keyed hash | a Hash-based Message Authentication Code (HMAC) with SHA-1, of T, keyed with the secret |
| truncate | 4 bytes picked from the HMAC become a number; its last 6 digits are the code |

Nothing travels between the phone and the server: a stolen password is useless without the phone, and a code
seen over a shoulder goes stale within about a minute (Part 4 measures how soon).

Two rules from RFC 6238 §5.2 shape every server. It may accept the code of the step before, for a slow
typist or network: "at most one time step is allowed". And it "MUST NOT accept the second attempt" of a code
once it has accepted it.

Why 30 seconds? RFC 6238 calls its default "a balance between security and usability": a longer step gives
anyone who sees a code longer to use it, and makes a person wait longer for the next code after a login
([RFC 6238 §5.2](https://www.rfc-editor.org/rfc/rfc6238.html#section-5.2)). TOTP builds on an older
algorithm, the HMAC-based One-Time Password (HOTP) of RFC 4226, and puts the time step where HOTP had a
counter. Who wrote the two, and why, is in `sso-primer`, Part 8's fold "Going deeper: where one-time codes and
WebAuthn came from".

FreeRADIUS 3.2.7 has a module for it, `rlm_totp`. Its stock `mods-available/totp` says what it needs: the
person's Base32 secret in `&control:TOTP-Secret`, the code they typed in `&request:TOTP-Password`, and
then it "will return "ok" if the passwords match". The settings: `time_step = 30`, `otp_length = 6`,
`lookback_steps = 1`, `lookforward_steps = 0`.

## Part 1 — A certificate for each laptop

### The idea

The office CA on ldap1 already signs the servers' certificates. Now it signs one per person for their
laptop, marked for client authentication, and keeps a database of what it issued so it can withdraw one
later. Each laptop gets its own key and certificate; only the CA's own certificate is shared.

```show
title: "What ldap1's CA issues for carol's laptop"
text: "Step through the files the CA makes and where each one goes."
simplifies: "A real laptop makes its own key and sends only a signing request; here ldap1 makes both (lab plumbing)."
scene:
  type: table
  from: "aaa-office-eap-tls Task 1 (OpenSSL ca on ldap1)"
tables:
  files:
    columns: [file, holds, goes to]
    rows: []
simulate:
  - caption: "A key pair and a signing request with the subject CN=carol."
    tables: {files: {set: [[carol.key, "carol's private key", "pc1 only"]]}}
    mark: {files: {carol.key: warn}}
  - caption: "The CA signs it with the client extension: extendedKeyUsage clientAuth, valid 30 days."
    tables: {files: {set: [[carol.crt, "CN=carol, signed by the CA", "pc1"]]}}
  - caption: "The CA writes the serial number into its database, index.txt, as valid (V)."
    tables: {files: {set: [[index.txt, "V, serial, CN=carol", "stays on ldap1"]]}}
  - caption: "And it publishes a signed revocation list, still empty, for radius1 to fetch."
    tables: {files: {set: [[crl.pem, "empty; next one in 7 days", "radius1"]]}}
    mark: {files: {crl.pem: info}}
  - caption: "Outcome: each laptop proves itself with a key no server ever sees."
```

**Predict.** The certificate says nothing about carol's groups. Where will radius1 get her VLAN?

**Task 1.** On ldap1, set up the CA's database, issue carol's and dave's laptop certificates, publish an
empty revocation list, and put the laptops' files where only pc1 can fetch them:

```bash on:ldap1
D=/etc/pyite/ca; cd $D
mkdir -p issued; touch index.txt; [ -f crlnumber ] || echo 1000 > crlnumber
cat > ca.cnf <<'CNF'
[ ca ]
default_ca = harbor
[ harbor ]
dir = /etc/pyite/ca
database = $dir/index.txt
new_certs_dir = $dir/issued
certificate = $dir/ca.crt
private_key = $dir/ca.key
serial = $dir/ca.srl
crlnumber = $dir/crlnumber
default_md = sha256
default_days = 30
default_crl_days = 7
policy = any
unique_subject = no
[ any ]
organizationName = optional
commonName = supplied
[ client ]
basicConstraints = CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = clientAuth
CNF
for u in carol dave; do
  [ -f $u.crt ] && continue
  openssl req -newkey rsa:2048 -nodes -subj "/O=PYITE lab/CN=$u" -keyout $u.key -out $u.csr
  openssl ca -batch -config ca.cnf -extensions client -in $u.csr -out $u.crt
done
openssl ca -config ca.cnf -gencrl -out crl.pem
install -d -m 755 /srv/lab-certs/pc1; cp carol.key carol.crt dave.key dave.crt ca.crt /srv/lab-certs/pc1/
chmod 644 /srv/lab-certs/pc1/*
cp crl.pem /var/www/html/crl.pem
grep -q 'location /pc1/' /etc/nginx/sites-enabled/lab-certs || \
  sed -i 's|  location / { deny all; }|  location /pc1/ { allow 10.60.10.10; allow 10.60.30.10; deny all; }\n  location / { deny all; }|' /etc/nginx/sites-enabled/lab-certs
systemctl reload nginx
cat index.txt
```

- `ca.cnf` is the CA's configuration for `openssl ca` (openssl-ca(1)): `database` is the list of what it
  issued, `default_days` how long a certificate lasts, `default_crl_days` how soon the next revocation
  list is due. The `[ client ]` section is the extension for a laptop: not a CA, a key for signing only,
  `extendedKeyUsage = clientAuth` for TLS client authentication (RFC 5280 §4.2.1.12).
- `openssl req -newkey rsa:2048 -nodes -subj …` makes a key pair and a signing request in one step; `-nodes`
  leaves the key unencrypted, so the laptop can use it unattended (openssl-req(1)).
- `openssl ca -batch -extensions client` signs the request with the CA's key and writes the serial into
  `index.txt`; `-gencrl` makes the signed revocation list.
- `[ -f $u.crt ] && continue` and the `grep -q` keep a second run from issuing again.
- `chmod 644` lets the web server read the copies, as for the servers' files in `/srv/lab-certs`:
  `openssl req` writes each key readable by root only. In the lab's first capture without it, pc1 got no
  key, and its wpa_supplicant log said `TLS: Failed to load private key '/etc/ssl/lab/carol.key'`. Who can
  fetch them is the web server's `allow` list, not the file mode.
- **A lab shortcut:** ldap1 makes the laptops' private keys and serves them over plain HyperText Transfer Protocol (HTTP). Don't do this
  in an office. There a laptop makes its own key pair and sends the CA only a certificate request, so the
  private key never leaves the laptop. The Enrollment over Secure Transport protocol (RFC 7030 §4.2) is one
  standard way to send that request and get the certificate back.
- The files for pc1 go to ldap1's small web service on port 8001, readable only from pc1's two addresses;
  `crl.pem` goes to the public web page, because a revocation list is meant to be read by anyone.

### What happened

In the lab's capture, `index.txt` lists both certificates, `V` for valid, with the expiry date and the
serial:

```text
V	270125061451Z		7A36B2783012DDF6E5DF7E6986F5E627FE1EB730	unknown	/O=PYITE lab/CN=carol
V	270125061451Z		7A36B2783012DDF6E5DF7E6986F5E627FE1EB731	unknown	/O=PYITE lab/CN=dave
```

carol's certificate (`openssl x509 -in carol.crt -noout -subject -issuer -dates -ext extendedKeyUsage`):

```text
subject=O=PYITE lab, CN=carol
issuer=O=PYITE lab, CN=Harbor lab CA
notBefore=Dec 26 06:14:51 2026 GMT
notAfter=Jan 25 06:14:51 2027 GMT
X509v3 Extended Key Usage:
    TLS Web Client Authentication
```

and the revocation list (`openssl crl -in crl.pem -noout -text`, trimmed):

```text
        Issuer: O=PYITE lab, CN=Harbor lab CA
        Last Update: Dec 26 06:14:51 2026 GMT
        Next Update: Jan  2 06:14:51 2027 GMT
            X509v3 CRL Number:
                4096
No Revoked Certificates.
```

The CRL number is 4096 because `crlnumber` holds the next number in hexadecimal (openssl-ca(1)): `1000`
is 4096. Each new list gets the next one, so a reader can tell a newer list from an older. As for the
prediction: nowhere in the certificate. It names carol, and only the directory knows her groups.

## Part 2 — radius1 accepts a certificate, and asks ldap1 for the groups

### The idea

radius1's `eap` module already has a TLS configuration, `tls-common`, for the server side of EAP-TTLS.
EAP-TLS uses the same one: you add a `tls` method that points at it, and three checks of the laptop's
certificate. Then a policy in `default`'s `post-auth` asks ldap1 for the groups of the name in the
certificate and sets the VLAN, as the desk policy does for TTLS.

```show
title: "carol's desk login with EAP-TLS"
text: "Step through one login after Task 2."
simplifies: "The TLS handshake is two steps; the EAP fragments and sw1's proxy are left out."
scene:
  type: ladder
  from: "aaa-office-eap-tls Task 2 (FreeRADIUS 3.2.7 rlm_eap_tls, wpa_supplicant 2.10)"
  parties: [{pc1: "pc1 (carol)"}, {radius1: "radius1"}, {ldap1: "ldap1"}]
simulate:
  - caption: "pc1 names itself carol and starts EAP-TLS. radius1 shows its server certificate; pc1 checks it is radius1.harbor.test."
    send: [{from: pc1, to: radius1, label: "EAP identity: carol, EAP-TLS"}, {from: radius1, to: pc1, label: "server certificate"}]
  - caption: "pc1 shows carol's certificate and signs the handshake with her key."
    send: [{from: pc1, to: radius1, label: "client certificate CN=carol"}]
  - caption: "radius1 checks: signed by the office CA, not on the CRL, and CN carol matches the name pc1 sent."
    mark: {radius1: "CA, CRL, CN = User-Name"}
  - caption: "post-auth asks ldap1 which groups carol is in, as radius1's own account."
    send: [{from: radius1, to: ldap1, label: "groups of carol?"}, {from: ldap1, to: radius1, label: "staff"}]
  - caption: "Outcome: an Access-Accept with VLAN 10. No password crossed the network."
    send: [{from: radius1, to: pc1, label: "Accept, VLAN 10", color: "#2b8a3e"}]
```

**Predict.** pc1 sends the EAP identity `carol` with dave's certificate. Which of radius1's checks stops it?

**Task 2.** On radius1, add EAP-TLS with the three checks, and the VLAN policy for certificate logins:

```bash on:radius1
R=/etc/freeradius/3.0
install -d -o freerad -g freerad $R/certs/lab/capath
cp $R/certs/lab/ca.crt $R/certs/lab/capath/ca.pem
curl -fs -o $R/certs/lab/capath/crl.pem http://ldap1/crl.pem
openssl rehash $R/certs/lab/capath; chown -R freerad:freerad $R/certs/lab/capath
grep -qP '^\ttls \{' $R/mods-available/eap || sed -i 's|^\tttls {|\ttls {\n\t\ttls = tls-common\n\t}\n\tttls {|' $R/mods-available/eap
grep -q 'check_crl = yes' $R/mods-available/eap || \
  sed -i 's|^\t\tca_file = ${certdir}/lab/ca.crt$|&\n\t\tca_path = ${certdir}/lab/capath\n\t\tcheck_crl = yes\n\t\tcheck_cert_cn = %{User-Name}|' $R/mods-available/eap
grep -q harbor_cert_vlan $R/policy.d/harbor || cat >> $R/policy.d/harbor <<'CONF'
harbor_cert_vlan {
	if (LDAP-Group == "contractors") {
		update reply {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "30"
		}
	}
	elsif (LDAP-Group == "staff") {
		update reply {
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
grep -q harbor_cert_vlan $R/sites-available/default || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tif (\&TLS-Client-Cert-Common-Name) {\n\t\tharbor_cert_vlan\n\t}/' $R/sites-available/default
freeradius -XC | tail -1
systemctl restart freeradius
```

Then the same on radius2. sw1's proxy sends logins there once it has given up on radius1, for example while
radius1 restarts; a lab capture with only radius1 changed left pc1 refused right then, in the state `HELD`,
where a laptop waits after a failed login:

```bash on:radius2
R=/etc/freeradius/3.0
install -d -o freerad -g freerad $R/certs/lab/capath
cp $R/certs/lab/ca.crt $R/certs/lab/capath/ca.pem
curl -fs -o $R/certs/lab/capath/crl.pem http://ldap1/crl.pem
openssl rehash $R/certs/lab/capath; chown -R freerad:freerad $R/certs/lab/capath
grep -qP '^\ttls \{' $R/mods-available/eap || sed -i 's|^\tttls {|\ttls {\n\t\ttls = tls-common\n\t}\n\tttls {|' $R/mods-available/eap
grep -q 'check_crl = yes' $R/mods-available/eap || \
  sed -i 's|^\t\tca_file = ${certdir}/lab/ca.crt$|&\n\t\tca_path = ${certdir}/lab/capath\n\t\tcheck_crl = yes\n\t\tcheck_cert_cn = %{User-Name}|' $R/mods-available/eap
grep -q harbor_cert_vlan $R/policy.d/harbor || cat >> $R/policy.d/harbor <<'CONF'
harbor_cert_vlan {
	if (LDAP-Group == "contractors") {
		update reply {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "30"
		}
	}
	elsif (LDAP-Group == "staff") {
		update reply {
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
grep -q harbor_cert_vlan $R/sites-available/default || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tif (\&TLS-Client-Cert-Common-Name) {\n\t\tharbor_cert_vlan\n\t}/' $R/sites-available/default
freeradius -XC | tail -1
systemctl restart freeradius
```

- `tls { tls = tls-common }`: the EAP-TLS method, with the server certificate and settings EAP-TTLS uses.
- `ca_path` is a folder of CA certificates and CRLs, found by hash; `openssl rehash` makes the hash links
  (openssl-rehash(1)). `check_crl = yes` makes radius1 refuse a client certificate the CRL lists
  (radius1's `mods-available/eap`).
- `check_cert_cn = %{User-Name}`: the certificate's Common Name must equal the EAP identity pc1 sent.
- `TLS-Client-Cert-Common-Name` is set only for a login with a client certificate, so the new policy runs
  for EAP-TLS and not for router logins or TTLS. It sets the VLAN in the reply directly: there is no inner
  tunnel this time.

On pc1, fetch the laptop files and log in with EAP-TLS. If neither gateway answers, sw1 has failed over to
radius2, which `wired.conf` doesn't trust: make its `domain_match` a `domain_suffix_match="harbor.test"` and restart
wpa_supplicant.

```bash on:pc1
gw=10.60.10.1; ping -c1 -W1 $gw >/dev/null 2>&1 || gw=10.60.30.1
ip route replace 10.60.0.0/24 via $gw
for f in carol.key carol.crt dave.key dave.crt; do curl -fsS -o /etc/ssl/lab/$f http://10.60.0.10:8001/pc1/$f; done
ip route del 10.60.0.0/24
chmod 600 /etc/ssl/lab/*.key
cat > /etc/wpa_supplicant/tls.conf <<'CONF'
ctrl_interface=/var/run/wpa_supplicant
ap_scan=0
network={
  key_mgmt=IEEE8021X
  eap=TLS
  identity="carol"
  ca_cert="/etc/ssl/lab/ca.crt"
  domain_suffix_match="harbor.test"
  client_cert="/etc/ssl/lab/carol.crt"
  private_key="/etc/ssl/lab/carol.key"
  eapol_flags=0
}
network={
  key_mgmt=IEEE8021X
  eap=TLS
  identity="dave"
  ca_cert="/etc/ssl/lab/ca.crt"
  domain_suffix_match="harbor.test"
  client_cert="/etc/ssl/lab/dave.crt"
  private_key="/etc/ssl/lab/dave.key"
  eapol_flags=0
  disabled=1
}
CONF
wpa_cli -i eth1 terminate; sleep 1
wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/tls.conf
sleep 8; wpa_cli -i eth1 status
```

- The route to the server room through the desk VLAN's gateway is there only while pc1 fetches its files.
- `eap=TLS` with `client_cert` and `private_key`: the laptop's certificate and key; `identity` is the
  EAP identity, which must match the certificate's CN. No password anywhere in the file.
- `ca_cert` and `domain_suffix_match="harbor.test"`: pc1 still checks the server's certificate, but
  accepts radius1.harbor.test and radius2.harbor.test, so a login answered by radius2 works too
  (wpa_supplicant.conf). EAP-TTLS's `wired.conf` names radius1 only.
- The second network, dave's laptop, is `disabled=1`: pc1 plays dave's laptop in Part 3.

### What happened

In the lab's capture, pc1's status after the login (trimmed):

```text
wpa_state=COMPLETED
Supplicant PAE state=AUTHENTICATED
suppPortStatus=Authorized
EAP state=SUCCESS
selectedMethod=13 (EAP-TLS)
eap_tls_version=TLSv1.2
EAP TLS cipher=ECDHE-RSA-AES256-GCM-SHA384
```

Method 13 is EAP-TLS (RFC 5216); the VLAN 10 gateway answered and the VLAN 30 one didn't, so the groups
came from ldap1: carol is in staff since `aaa-office-accounting`. radius1's log:

```text
Auth: (282) Login OK: [carol] (from client sw1-radsec port 0 cli 02-00-00-00-00-10)
```

For the prediction: `check_cert_cn`. dave's certificate is signed by the office CA and isn't on the CRL,
so the first two checks pass; its Common Name, `dave`, isn't the identity `carol`, and the stock comment
in `mods-available/eap` says the server then rejects the login. The capture didn't try this one; it is a
good one to try yourself, with `identity="carol"` in dave's network.

## Part 3 — dave's laptop is stolen

### The idea

dave reports his laptop stolen. Whoever has it has his certificate and key, valid for weeks. dave himself
is still on the payroll and still in contractors: changing the directory would lock out the person, not
the laptop. So the CA revokes that one certificate. ldap1 marks its serial revoked in `index.txt` and
signs a new CRL that lists it; radius1 fetches the new CRL and from then on refuses the certificate during
the TLS handshake. dave gets a new laptop and a new certificate later; his directory entry never changes.

```show
title: "Revoking dave's certificate"
text: "Step through the revocation and the stolen laptop's next login."
simplifies: "The TLS handshake is one step; the CRL fetch is one message."
scene:
  type: ladder
  from: "aaa-office-eap-tls Task 3 (OpenSSL ca -revoke, FreeRADIUS 3.2.7 check_crl)"
  parties: [{ldap1: "ldap1 (CA)"}, {radius1: "radius1"}, {pc1: "pc1 (dave's laptop)"}]
simulate:
  - caption: "The CA marks dave's serial revoked, reason keyCompromise, and signs a new CRL."
    mark: {ldap1: "CRL: dave's serial"}
  - caption: "radius1 fetches the new CRL into its CA folder and restarts FreeRADIUS to read it."
    send: [{from: ldap1, to: radius1, label: "crl.pem"}]
  - caption: "The stolen laptop tries EAP-TLS with dave's certificate."
    send: [{from: pc1, to: radius1, label: "client certificate CN=dave"}]
  - caption: "radius1 finds the serial on the CRL and ends the handshake: Access-Reject."
    send: [{from: radius1, to: pc1, label: "Access-Reject", color: "#c92a2a"}]
    mark: {pc1: {text: "port closed", tone: bad}}
  - caption: "Outcome: the key is useless; dave's directory entry and groups are unchanged."
```

**Predict.** After the revocation, carol's laptop logs in again. Does the new CRL affect her?

**Task 3.** On ldap1, revoke dave's certificate and publish the new CRL:

```bash on:ldap1
cd /etc/pyite/ca
grep -q '^R.*CN=dave' index.txt || openssl ca -config ca.cnf -revoke dave.crt -crl_reason keyCompromise
openssl ca -config ca.cnf -gencrl -out crl.pem
cp crl.pem /var/www/html/crl.pem
cat index.txt
openssl crl -in crl.pem -noout -text | sed -n '1,16p'
```

- `-revoke dave.crt -crl_reason keyCompromise`: mark the serial revoked in `index.txt`, with the reason a
  stolen key gets (RFC 5280 §5.3.1).
- `-gencrl` signs a new list with every revoked serial; `Next Update` says when the next list is due.

On radius1 and on radius2, fetch it and restart, so FreeRADIUS reads it:

```bash on:radius1
R=/etc/freeradius/3.0
curl -fs -o $R/certs/lab/capath/crl.pem http://ldap1/crl.pem
openssl rehash $R/certs/lab/capath; chown -R freerad:freerad $R/certs/lab/capath
systemctl restart freeradius
```

```bash on:radius2
R=/etc/freeradius/3.0
curl -fs -o $R/certs/lab/capath/crl.pem http://ldap1/crl.pem
openssl rehash $R/certs/lab/capath; chown -R freerad:freerad $R/certs/lab/capath
systemctl restart freeradius
```

Then, on pc1, play the stolen laptop, and go back to carol's:

```bash on:pc1
wpa_cli -i eth1 disable_network 0; wpa_cli -i eth1 enable_network 1; sleep 10; wpa_cli -i eth1 status | grep -E 'identity|PAE|EAP state'
wpa_cli -i eth1 disable_network 1; wpa_cli -i eth1 enable_network 0; sleep 10; wpa_cli -i eth1 status | grep -E 'identity|PAE|EAP state'
```

### What happened

The new CRL lists dave's serial with the reason:

```text
Revoked Certificates:
    Serial Number: 4FD4C00C2B3EECA9A4C4691F5529DE32B4AB7165
        Revocation Date: Dec 26 07:13:07 2026 GMT
        CRL entry extensions:
            X509v3 CRL Reason Code:
                Key Compromise
```

With dave's network, pc1 ends in `Supplicant PAE state=HELD` and `EAP state=FAILURE`, and radius1 says
why:

```text
ERROR: (6) eap_tls:   ERROR: (TLS) OpenSSL says error 23 : certificate revoked
ERROR: (6) eap_tls: ERROR: (TLS) TLS - Alert write:fatal:certificate revoked
Auth: (6) Login incorrect (eap_tls: (TLS) OpenSSL says error 23 : certificate revoked): [dave] (from client sw1-radsec port 0 cli 02-00-00-00-00-10)
```

Back on carol's network: `Supplicant PAE state=AUTHENTICATED`, `EAP state=SUCCESS`. That answers the
prediction: the CRL names one serial, and carol's isn't it. The groups still came from ldap1 for carol, and
dave was refused before any group lookup: the handshake itself failed. `HELD` is the supplicant's state
after a failed login: it waits there before it tries again.

## Part 4 — A code as well as a password for r1

### The idea

The network team logs in to r1 over SSH, and r1 asks radius1 with Password Authentication Protocol (PAP)
in an Access-Request (`aaa-office-radius-directory`, Part 3). An SSH password prompt has one field, so the
code goes in it, typed straight after the password: `Alice-2026` then `497561` is `Alice-2026497561`. On
radius1, two policies split it again:

- In `authorize`, `harbor_totp` looks the person up in a small users file of TOTP secrets. For someone
  enrolled, the last 6 digits become `TOTP-Password` and the rest is the password; with no code, reject.
- In `authenticate`, `ldap_then_totp` binds to ldap1 with the password as before, and only if that
  worked asks the `totp` module about the code.

Someone not in the file, bob, logs in as before. The User-Password attribute hides password and code
together with the shared secret (RFC 2865 §5.2), as it hid the password alone.

<details class="deeper"><summary>Going deeper: the code as a second prompt, Access-Challenge</summary>

RADIUS can also ask for the code on its own: the server answers the password with an Access-Challenge
and a Reply-Message, the client shows it as a prompt, and sends the code in a new Access-Request with
the State attribute it was given (RFC 2865 §4.4, §5.24). That needs a client and a login program that
show a second prompt. This lab appends the code because every SSH client can send it, and the `totp`
module does the same comparison either way.

</details>

```show
title: "alice logs in to r1 with her password and a code"
text: "Step through one login, then the same code a second time."
simplifies: "The SSH exchange is one arrow; the bind to ldap1 is one step."
scene:
  type: ladder
  from: "aaa-office-eap-tls Task 4 (FreeRADIUS 3.2.7 rlm_totp, RFC 6238)"
  parties: [{noc1: "noc1 (alice, phone)"}, {r1: "r1 (pam_radius)"}, {radius1: "radius1"}, {ldap1: "ldap1"}]
simulate:
  - caption: "The phone shows 497561. alice types her password and the code into the one prompt."
    send: [{from: noc1, to: r1, label: "SSH: Alice-2026497561"}, {from: r1, to: radius1, label: "Access-Request"}]
  - caption: "authorize: alice is in the TOTP file. The last 6 digits become the code, the rest the password."
    mark: {radius1: "code 497561"}
  - caption: "authenticate: the bind with the password works, then totp compares the code."
    send: [{from: radius1, to: ldap1, label: "bind as alice"}, {from: ldap1, to: radius1, label: "bind ok"}]
  - caption: "The code matches: Access-Accept. radius1 remembers it as used."
    send: [{from: radius1, to: r1, label: "Access-Accept", color: "#2b8a3e"}]
  - caption: "The same code again, seconds later: right password, right code, already used. Access-Reject."
    send: [{from: r1, to: radius1, label: "Access-Request, same code"}, {from: radius1, to: r1, label: "Access-Reject", color: "#c92a2a"}]
  - caption: "Outcome: radius1 refuses a used code for the next 30 seconds; bob, with no secret in the file, logs in as before."
```

**Predict.** alice logs in with a fresh code, and someone who watched her types the same password and
code five seconds later. What does radius1 answer the second time?

**Task 4.** On radius1, enroll alice, add the two policies, and use them:

```bash on:radius1
R=/etc/freeradius/3.0
ln -sf ../mods-available/totp $R/mods-enabled/totp
cat > $R/mods-config/files/totp_users <<'USERS'
alice	TOTP-Secret := "NBQXEYTPOIWWYYLCFVQWY2LDMUWW65DQ"
USERS
cat > $R/mods-available/totp_users <<'CONF'
files totp_users {
	filename = ${modconfdir}/files/totp_users
}
CONF
ln -sf ../mods-available/totp_users $R/mods-enabled/totp_users
grep -q harbor_totp $R/policy.d/harbor || cat >> $R/policy.d/harbor <<'CONF'
harbor_totp {
	totp_users
	if (ok && &control:TOTP-Secret) {
		if (&User-Password =~ /^(.+)([0-9]{6})$/) {
			update request {
				&User-Password := "%{1}"
				&TOTP-Password := "%{2}"
			}
		}
		else {
			update request {
				&Module-Failure-Message := "totp: no code after the password"
			}
			reject
		}
	}
}
ldap_then_totp {
	ldap
	if (ok && &control:TOTP-Secret) {
		totp {
			reject = 1
		}
		if (reject) {
			update request {
				&Module-Failure-Message := "totp: code %{TOTP-Password} refused"
			}
			reject
		}
	}
}
CONF
f=$R/sites-available/default
grep -q harbor_totp $f || sed -i '0,/^\t-sql$/ s/^\t-sql$/\tharbor_totp\n\t-sql/' $f
sed -i '/^\tAuth-Type LDAP {/,/^\t}/ s/^\t\tldap$/\t\tldap_then_totp/' $f
freeradius -XC | tail -1
systemctl restart freeradius
```

Do the same on radius2, which r1 asks when radius1 is silent.

<details class="deeper"><summary>Going deeper: the lines of Task 4</summary>

- `totp_users` is a second instance of the `files` module with its own file. The `:=` puts the secret in
  the request's control list, where `totp` looks for it; `files` returns `ok` only for a name it finds.
- `=~ /^(.+)([0-9]{6})$/` splits off the last 6 digits; `%{1}` and `%{2}` are the two parts.
- `totp { reject = 1 }`: a module's `reject` normally ends `authenticate` at once; with a priority instead,
  the next line runs and writes why into the log (FreeRADIUS `configurable_failover.rst`).
- The first `sed` puts `harbor_totp` into `authorize` before the lookups, the second changes only the
  `ldap` line inside `Auth-Type LDAP`.

</details>

Then, on noc1, try alice's logins, and bob's:

```bash on:noc1
k=$(totp-code NBQXEYTPOIWWYYLCFVQWY2LDMUWW65DQ); echo "code: $k"
for p in "Alice-2026$k" "Alice-2026$k" Alice-2026000000 Alice-2026; do
  try-login alice "$p" r1 "show running-config" | grep -m1 -E "hostname r1|Permission denied"
done
try-login bob Bob-2026 r1 "show version" | head -2
```

```bash on:radius1
tail -n 8 /var/log/freeradius/radius.log
```

- `totp-code SECRET` prints the current code the way an authenticator app does (a lab tool on noc1;
  `totp-code SECRET -1` gives the one before).
- The four logins: the fresh code, the same code again, a wrong code, the password alone.

### What happened

Before Task 4, `Alice-2026` plus a code was refused and `Alice-2026` alone opened r1. After it:

```console
code: 330931
hostname r1
alice@r1: Permission denied (password,keyboard-interactive).
alice@r1: Permission denied (password,keyboard-interactive).
alice@r1: Permission denied (password,keyboard-interactive).
FRRouting 10.4.1_git (r1) on Linux(6.8.0-155-generic).
Copyright 1996-2005 Kunihiro Ishiguro, et al.
```

The first login opened r1; the same password and code a second later did not, nor did a wrong code
or the password alone; bob was not asked for a code. The first login's Login OK line scrolled out of
the last 8; the rest of radius1's log says why each one failed:

```console
Sat Dec 26 09:20:32 2026 : Auth: (25) Login incorrect (totp: code 330931 refused): [alice] (from client r1 port 241 cli 10.60.0.20)
Sat Dec 26 09:20:33 2026 : Auth: (26) Login incorrect (totp: code 000000 refused): [alice] (from client r1 port 242 cli 10.60.0.20)
Sat Dec 26 09:20:35 2026 : Auth: (27) Login incorrect (totp: code 000000 refused): [alice] (from client r1 port 244 cli 10.60.0.20)
Sat Dec 26 09:20:36 2026 : Auth: (28) Invalid user (totp: no code after the password): [alice] (from client r1 port 245 cli 10.60.0.20)
Sat Dec 26 09:20:36 2026 : Auth: (28) Login incorrect (totp: no code after the password): [alice] (from client r1 port 245 cli 10.60.0.20)
Sat Dec 26 09:20:37 2026 : Auth: (29) Invalid user (totp: no code after the password): [alice] (from client r1 port 247 cli 10.60.0.20)
Sat Dec 26 09:20:37 2026 : Auth: (29) Login incorrect (totp: no code after the password): [alice] (from client r1 port 247 cli 10.60.0.20)
Sat Dec 26 09:20:38 2026 : Auth: (30) Login OK: [bob] (from client r1 port 248 cli 10.60.0.20)
```

- (25) is the reused code: right password, right code, refused because it was used. The `totp` module
  never says "reused" itself; it returns reject, and the policy's message names the code.
- A wrong code and a missing code each show twice: the SSH client tries its second method, and r1 asks again.
- "Invalid user" is the reject from `authorize`: radius1 refused before it asked ldap1 anything.

<details class="deeper"><summary>Going deeper: how long a used code stays used</summary>

The module's source (`rlm_totp.c`, FreeRADIUS 3.2.7) keeps each
accepted code in memory for `lookback_steps` × `lookback_interval`, 30 seconds here. It accepts a code
while it is the current one or the one before, up to 60 seconds. We tried one code three times with
radclient on radius1:

```console
09:21:01 step 59942562 code 303713: first use: Received Access-Accept
09:21:01 step 59942562 code 303713: again: Received Access-Reject
09:21:36 step 59942563 code 303713 (now the step before): again: Received Access-Accept
```

35 seconds later, the code was out of the memory but still inside the lookback window, and it worked a
second time. RFC 6238 §5.2 asks for one use only. With these defaults FreeRADIUS 3.2.7 keeps that
promise for half a minute, and a code used early in its step can be used again in the next one. The
memory is also lost when freeradius restarts, and radius2 has its own.

</details>

```quiz
question: "alice's code was accepted at 10:00:05. Someone tries the same password and code at 10:00:10 and again at 10:00:40. What does radius1 (3.2.7, stock totp settings) answer?"
choices:
  - text: "Reject, then Access-Accept"
    correct: true
    why: "The used code is remembered for 30 seconds only; at 10:00:40 it is still the step before, which the module accepts."
  - text: "Reject both times"
    why: "That is what RFC 6238 §5.2 asks for, but the capture shows the second try 35 seconds later accepted."
  - text: "Access-Accept both times"
    why: "Within 30 seconds the module remembers the code and refuses it."
```

## Summary

- With EAP-TLS the laptop proves that it holds the private key of a certificate the office CA signed. No
  password crosses the network or reaches the RADIUS server.
- The certificate says who, and the directory still says what: radius1 looks up the name's groups in ldap1
  and picks the VLAN from them.
- radius1 insists that the name in the certificate equals the name the laptop sent. Without that check, any
  office certificate could claim any person's VLAN.
- A stolen laptop is a stolen key. You revoked dave's certificate and published a new revocation list, and
  radius1 refused it during the TLS handshake while dave's directory entry stayed as it was.
- For someone who leaves, do both: take them out of the directory's groups and revoke their certificates.
- A time-based code is computed on both sides from a shared secret and the time. alice now needs her
  password and a code to open r1.
- A used code should never work again, but with this module's settings the memory lasts 30 seconds, and the
  same code was accepted again 35 seconds after its first use.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| EAP-TLS | a whole TLS handshake used as a network login, with a certificate on each side | A certificate instead of a password |
| Certificate authority (CA) | the office's signer of certificates, here on ldap1 | A certificate instead of a password |
| EAP identity | the plain name a laptop sends before TLS starts | Who the certificate names |
| Common Name (CN) | the name inside the certificate, which must equal the EAP identity here | Who the certificate names |
| Certificate revocation list (CRL) | the CA's signed list of the certificates it has withdrawn, by serial number | Taking a certificate back |
| Time-based One-Time Password (TOTP) | a 6-digit code made from a shared secret and the current time step | A code that changes every 30 seconds |
| Time step | the 30-second slice of time that a code belongs to | A code that changes every 30 seconds |
| Client authentication | the one use a laptop's certificate is marked for; it is not a CA certificate | Part 1 — A certificate for each laptop |
| Lookback | how many earlier time steps a server still accepts a code from, one in this lab | Part 4 — A code as well as a password for r1 |

## Verify

```console
labctl check aaa-office-eap-tls
```

## Security lens

- **The key is the credential.** Whoever holds a laptop's private key is that laptop. Keep keys on the
  laptop only (a real one generates its own and sends a signing request), and protect them with the
  operating system's key store.
- **A CRL is only as fresh as its last fetch.** radius1 refuses dave only after it has loaded the new list.
  Fetch it on a schedule well inside `Next Update`, and watch for a fetch that fails.
- **The name check.** Without `check_cert_cn`, any certificate from the office CA could claim any name and
  get that person's VLAN.
- **Revocation is for keys, the directory is for people.** A leaver loses both: their groups in ldap1 and
  their certificates on the CRL.
- **The replay memory is short.** In Part 4 radius1 accepted one code twice within a minute. Keep the
  lookback at one step, and watch the log for a code used from two places.

## Further consideration

1. carol gets a new laptop. What does the CA issue, and does anything on radius1 change?
2. Online Certificate Status Protocol (OCSP, RFC 6960) answers "is this one certificate revoked?" at login
   time instead of a list. What does radius1 then depend on that it doesn't with a CRL?

## Reference

- [RFC 5216: EAP-TLS](https://www.rfc-editor.org/rfc/rfc5216.html): March 2008, Simon, Aboba and Hurst
  (Microsoft), Standards Track (Introduction); EAP method 13, the client certificate; §1 mutual authentication and key derivation for
  wireless LANs; §2.1.4 optional privacy
- [RFC 2716: PPP EAP TLS authentication protocol](https://www.rfc-editor.org/rfc/rfc2716.html): October 1999,
  Aboba and Simon (Microsoft), Experimental (Introduction)
- [RFC 5280: X.509 certificates and CRLs](https://www.rfc-editor.org/rfc/rfc5280.html): §4.2.1.12
  extendedKeyUsage clientAuth, §5 CRLs, `nextUpdate`, §5.3.1 reason codes
- [RFC 6238: TOTP](https://www.rfc-editor.org/rfc/rfc6238.html): May 2011; §4 the time step X = 30 s, §5.2 "at
  most one time step" of delay, one use per code, 30 s as "a balance between security and usability";
  [RFC 4226: HOTP](https://www.rfc-editor.org/rfc/rfc4226.html): §5 (HMAC-SHA-1 and
  truncation)
- [RFC 2865: RADIUS](https://www.rfc-editor.org/rfc/rfc2865.html): §4.4 Access-Challenge, §5.2 User-Password
  hiding, §5.24 State
- FreeRADIUS 3.2.7 `mods-available/totp` and `src/modules/rlm_totp/rlm_totp.c` (the used-code memory,
  `totp_reused`)
- [RFC 7030: Enrollment over Secure Transport](https://www.rfc-editor.org/rfc/rfc7030.html): §4.2, a client sends
  its own certificate request
- [openssl-ca(1)](https://docs.openssl.org/3.0/man1/openssl-ca/) (`crlnumber` in hexadecimal), [openssl-req(1)](https://docs.openssl.org/3.0/man1/openssl-req/),
  [openssl-crl(1)](https://docs.openssl.org/3.0/man1/openssl-crl/), [openssl-rehash(1)](https://docs.openssl.org/3.0/man1/openssl-rehash/)
- [wpa_supplicant.conf (w1.fi)](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_supplicant.conf):
  `eap=TLS`, `client_cert`, `private_key`, `domain_suffix_match`
- aaa-office lab files (PYITE, Dec 2026): radius1's stock `mods-available/eap` comments (`tls-common`,
  `ca_path`, `check_crl`, `check_cert_cn`), ldap1's CA
