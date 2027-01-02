# Users and groups from the office directory

## Introduction

**What user federation is.** Keycloak, the office's identity provider (IdP), can keep its own list of
people, or it can look them up in a directory the office already runs. Keycloak calls the second way
**user federation**: it finds each person in the directory over the Lightweight Directory Access Protocol
(LDAP), and the directory itself checks the password; Keycloak never imports it (Keycloak Server
Administration Guide, LDAP and Active Directory).

**The problem it solves.** `sso-primer` told why single sign-on moves every password check to one
place. An office that already has a directory would otherwise keep two lists of people, the directory and
the IdP, and every new person, every group change and every person who leaves would have to be made twice.
With federation the directory stays the one source of who works here, and the IdP reads from it.

**Where it came from.** The directory's own story, where LDAP came from and why, is told in
`ldap-primer` of the `id-ldap` module; `sso-primer` Part 7 shows where the directory sits behind an IdP.

**Where this lab fits.** This is the fourth lab of the `sso-web` series, after `sso-web-saml`. Here
Keycloak reads the people and groups that the `id-ldap` labs left on `ldap1`, and a directory group
opens app1's admin pages. `sso-web-mfa` comes next and adds a second factor for everyone.

## Before you start

- `sso-web-saml`: the step before this one. Keycloak, the office's identity provider (IdP), signs people
  in to app1 with OpenID Connect (OIDC) and to app2 with the Security Assertion Markup Language (SAML).
  This lab starts with all of that in place.
- `sso-web-oidc-login`: how app1 sends a browser to Keycloak and what the ID token it gets back says.
- `ldap-directory-protect`: the Lightweight Directory Access Protocol (LDAP) over Transport Layer
  Security (TLS), or LDAP over TLS (LDAPS), access rules, and a service account that can only read.
  Keycloak gets an account just like it.

**Lab credentials** (lab-only test values): directory people `erin` / `Erin-2026` (in ops and staff) and
`frank` / `Frank-2026` (in staff); Keycloak's directory account `cn=keycloak,ou=services,dc=harbor,dc=test`
/ `Keycloak-2026`; the directory's administrator `cn=admin,dc=harbor,dc=test` / `Admin-2026`.

**On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
default: this lab's pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the one
Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the virtual machine (VM), so
do the sign-ins with `pyite-sso-walk` on `ws1`, which takes the same steps a browser takes and prints them.

## Scenario

Keycloak knows four people, alice, bob, carol and dave, typed into its own database. The rest of the
office lives in the directory on `ldap1`, where the LDAP labs left it. Today Keycloak reads that
directory, so erin and frank sign in to every app with the password they already have. Their directory
groups come along, app1's admin pages open to the group ops only, and ops brings the realm role admin.

| Node | Role today |
|---|---|
| `idp` | Keycloak 26.8.4, realm `harbor`, at `10.50.0.10`; `kcadm.sh` there is signed in as the lab's administrator |
| `ldap1` | OpenLDAP, `dc=harbor,dc=test`, at `10.50.0.30`; LDAPS on port 636 with the lab's certificate authority (CA) |
| `app1` | the intranet, Apache with `mod_auth_openidc`, at `10.50.0.21` |
| `ws1` | a staff workstation at `10.50.0.31`, with the scripted browser `pyite-sso-walk` |

## Concepts for this lab

### User federation: where a password is checked

**User federation** means Keycloak looks people up in another store instead of holding them itself.
When erin signs in, Keycloak finds her entry on `ldap1` and asks `ldap1` whether her password is right.
Keycloak's documentation puts it plainly: Keycloak never imports passwords; the LDAP server checks
them. `ldap1`'s access rules agree: nobody may read `userPassword`, it may only be used to sign in
(`by anonymous auth`).

So the only way to check erin's password is an LDAP **bind** as her entry,
`uid=erin,ou=people,dc=harbor,dc=test`.

With **import** on, Keycloak keeps a local copy of each person it has seen: the username, a few
attributes, and a **federation link**, the identifier of the directory they came from. The copy has no
password.

Import is a trade-off the guide spells out. With it, every Keycloak feature works efficiently, because the
extra data Keycloak keeps per user is stored locally; the cost is a database insert the first time each
person is looked up, and an extra LDAP search for each imported user a search returns, to check they
still exist.

Without import, LDAP alone backs Keycloak's user model, so no copies need syncing, but a
feature that needs data LDAP can't hold doesn't work ([Keycloak Server Administration Guide, Storage
mode](https://www.keycloak.org/docs/latest/server_admin/index.html)).

### Read-only, encrypted, least privilege

Three settings keep the link safe. **LDAPS** (LDAP over TLS, `ldaps://ldap1`) encrypts the connection,
so a password in a bind never crosses the local area network (LAN) in clear. Edit mode **READ_ONLY**
means Keycloak never writes to the directory: the directory stays the source of truth. And Keycloak
searches as `cn=keycloak,ou=services`, an account `ldap1`'s rules let read entries and nothing else.

The edit mode decides who owns the data. READ_ONLY forbids changing the username or any attribute mapped
from LDAP, and password updates aren't supported. WRITABLE writes such changes, passwords included, back
to the directory.

UNSYNCED keeps them in Keycloak's own storage, so an administrator must carry them back
to LDAP by hand.

The guide advises choosing the edit mode when the provider is created, because the
initial mappers (the rules that copy a directory field or group into Keycloak) are set up to match it and don't change if the mode changes later ([Keycloak Server
Administration Guide, Edit mode](https://www.keycloak.org/docs/latest/server_admin/index.html)).

### Groups, claims and roles

In the directory a group is a `groupOfNames` entry whose `member` values are people's distinguished
names (DNs). Keycloak's **group-ldap-mapper** reads those entries and puts each person into Keycloak
groups of the same name. The realm's `groups` scope already puts a person's groups into a `groups`
**claim**, a named value in a token, so app1 can decide on it.

A **realm role** is a name, such as `admin`, that Keycloak puts into the access token's
`realm_access.roles`. A role can be given to one user, or to a group so that every member has it.

## Part 1 — The directory as a user store

### The idea

Keycloak learns about erin the moment she signs in. It searches `ou=people` for `uid=erin`, bound as its
own read-only account, then checks her password with a bind as her entry. Both go over LDAPS. No sync job
has to run first.

```show
title: "erin signs in to app1; ldap1 checks her password"
text: "Step through one sign-in of a person Keycloak has never seen."
simplifies: "The redirects between app1 and Keycloak are folded into one step (sso-web-oidc-login has them). The LDAP messages are drawn by what they do, not as the protocol's operations."
scene:
  type: ladder
  from: "sso-web-directory: pyite-sso-walk as erin on ws1; ldap1's access rules; Keycloak docs"
  parties: [{ws1: "ws1 (browser)"}, {idp: "idp (Keycloak)"}, {ldap1: "ldap1 (directory)"}]
simulate:
  - caption: "erin opens app1, which sends her to Keycloak's sign-in form. She types her directory password."
    send: [{from: ws1, to: idp, label: "POST sign-in: erin + password"}]
  - caption: "erin isn't in Keycloak's own database. Keycloak searches the directory, over LDAPS, bound as its read-only account."
    send: [{from: idp, to: ldap1, label: "search uid=erin (as cn=keycloak)"}, {from: ldap1, to: idp, label: "uid=erin,ou=people,…"}]
  - caption: "Keycloak can't read userPassword. It binds as erin's entry with the password she typed, and ldap1 answers yes or no."
    send: [{from: idp, to: ldap1, label: "bind as uid=erin with her password"}, {from: ldap1, to: idp, label: "bind OK"}]
    mark: {ldap1: "checks password"}
  - caption: "Keycloak keeps a copy of erin with a federation link and no password, and sends her back to app1 signed in."
    send: [{from: idp, to: ws1, label: "302 to app1 with a code"}]
    mark: {idp: "linked, no password"}
  - caption: "Outcome: one password, kept in one place. Change it on ldap1, and the next sign-in at any app uses the new one."
```

**Predict.** After erin has signed in once, Keycloak has a copy of her. If her password changes on
`ldap1`, which password works at the next sign-in?

**Task 1.** On `idp`, connect Keycloak to `ldap1`. `kcadm.sh` is Keycloak's admin command line; it is
already signed in. The first line finds the realm's internal id, which the new component hangs under:

```bash on:idp
rid=$(kcadm.sh get realms/harbor --fields id --format csv --noquotes)
kcadm.sh create components -r harbor -s name=office-directory -s providerId=ldap \
  -s providerType=org.keycloak.storage.UserStorageProvider -s parentId="$rid" \
  -s 'config.enabled=["true"]' -s 'config.vendor=["other"]' -s 'config.editMode=["READ_ONLY"]' \
  -s 'config.connectionUrl=["ldaps://ldap1"]' -s 'config.useTruststoreSpi=["always"]' \
  -s 'config.authType=["simple"]' -s 'config.bindDn=["cn=keycloak,ou=services,dc=harbor,dc=test"]' \
  -s 'config.bindCredential=["Keycloak-2026"]' -s 'config.usersDn=["ou=people,dc=harbor,dc=test"]' \
  -s 'config.searchScope=["1"]' -s 'config.userObjectClasses=["inetOrgPerson"]' \
  -s 'config.usernameLDAPAttribute=["uid"]' -s 'config.rdnLDAPAttribute=["uid"]' \
  -s 'config.uuidLDAPAttribute=["entryUUID"]' -s 'config.importEnabled=["true"]' \
  -s 'config.syncRegistrations=["false"]' -s 'config.trustEmail=["true"]' -s 'config.cachePolicy=["NO_CACHE"]'
```

- `-r harbor` works in the realm `harbor`; each `-s key=value` sets one field. `--fields id --format csv
  --noquotes` prints only the bare id.
- `providerId=ldap` makes it an LDAP user store; `vendor other` is a plain OpenLDAP server.
- `connectionUrl ldaps://ldap1` is LDAPS on port 636. `useTruststoreSpi always` checks `ldap1`'s
  certificate against Keycloak's trust store, which holds the lab's certificate authority (CA), fetched from `ldap1` at start.
- `authType simple`, `bindDn` and `bindCredential` are the read-only account Keycloak searches as.
- `usersDn`, `searchScope 1` (one level below it) and `userObjectClasses` say where people are. `uid`
  is the username and the first part of each DN; `entryUUID` is the directory's own permanent id for an
  entry, so a renamed person stays the same person.
- `importEnabled true` keeps the local copies; `syncRegistrations false` never writes new Keycloak users
  to the directory; `trustEmail true` treats the directory's addresses as verified.
- `cachePolicy NO_CACHE`: Keycloak keeps no cached copy, so it reads `ldap1` at every sign-in.

Then fix the first name. Keycloak's default `first name` mapper reads `cn`, the full name (`Erin Harbor`),
but this directory keeps the first name in `givenName`:

```bash on:idp
lid=$(kcadm.sh get components -r harbor -q name=office-directory --fields id --format csv --noquotes)
fid=$(kcadm.sh get components -r harbor -q parent="$lid" -q name="first name" --fields id --format csv --noquotes)
kcadm.sh update "components/$fid" -r harbor -s 'config."ldap.attribute"=["givenName"]'
```

- `-q name=…` and `-q parent=…` filter the list, here to the mapper Keycloak made under the new component.

Now sign erin in from `ws1`:

```bash on:ws1
pyite-sso-walk --user erin --password Erin-2026 http://sso-web--app1--80.localhost:8081/whoami
```

- `pyite-sso-walk` acts like a browser: it follows every redirect, keeps cookies, fills Keycloak's form
  with `--user` and `--password`, and prints one line per request. The last argument is the page to open.

### What happened

The component as Keycloak stores it (`kcadm.sh get components -r harbor -q name=office-directory`,
trimmed; Keycloak never shows the bind password back):

```text
  "name" : "office-directory",
  "providerId" : "ldap",
  "config" : {
…
    "usersDn" : [ "ou=people,dc=harbor,dc=test" ],
    "cachePolicy" : [ "NO_CACHE" ],
…
    "bindDn" : [ "cn=keycloak,ou=services,dc=harbor,dc=test" ],
…
    "editMode" : [ "READ_ONLY" ],
…
    "connectionUrl" : [ "ldaps://ldap1" ],
…
```

erin's walk ends on app1's `/whoami` with `user: erin`. On `idp`, her local copy shows what Keycloak keeps:

```text
[ {
  "username" : "erin",
  "attributes" : { },
  "federationLink" : "gKfgqCSvSX2IjCHYHkVx_A"
} ]
```

That is `kcadm.sh get users -r harbor -q username=erin --fields username,federationLink,attributes`. The
`federationLink` is the component's id: erin belongs to `office-directory`, and her password is asked of
`ldap1` every time.

Without the first-name fix, her ID token said `"name": "Erin Harbor Harbor"`, the
`cn` and then `sn`; with it, `"given_name": "Erin"` and `"name": "Erin Harbor"`.

```quiz
question: "erin has signed in once, so Keycloak has a copy of her. Then her password is changed on ldap1. What happens at her next sign-in?"
choices:
  - text: "The new password works: Keycloak checks every password with a bind on ldap1"
    correct: true
    why: "Keycloak never imports directory passwords; the copy has a federation link and no password."
  - text: "The old password works until a sync runs"
    why: "There is no password in the copy to be out of date; the bind on ldap1 decides."
  - text: "Neither works until an administrator resets her in Keycloak"
    why: "Nothing about erin is stored in Keycloak that the change could break."
```

## Part 2 — Groups from the directory

### The idea

erin can sign in, but her ID token has no groups yet: Keycloak hasn't read `ou=groups`. A group mapper
under the LDAP component reads the `groupOfNames` entries there and, for each person, the groups whose
`member` values hold that person's DN.

```show
title: "From groupOfNames entries to erin's groups claim"
text: "Step through what the mapper reads on ldap1 and what app1 sees."
simplifies: "Only the two groups erin is in are drawn; the claim is the value app1's /whoami printed."
scene:
  type: table
  from: "sso-web-directory: ldapsearch on ldap1; pyite-sso-walk --show as erin on ws1"
tables:
  "ldap1: ou=groups":
    columns: [group, member]
    rows:
      - ["cn=ops", "uid=erin, uid=hank"]
      - ["cn=staff", "uid=erin, uid=frank"]
  "erin's ID token":
    columns: [claim, value]
    rows:
      - [groups, "(none)"]
simulate:
  - caption: "On ldap1, ops lists erin and hank, and staff lists erin and frank, each by DN in a member value."
    mark: {"ldap1: ou=groups": {"cn=ops": info, "cn=staff": info}}
  - caption: "With the mapper, Keycloak looks for groups whose member holds erin's DN and puts her in Keycloak's groups of the same names."
    tables: {"erin's ID token": {set: [[groups, "staff,ops"]]}}
    mark: {"erin's ID token": {groups: ok}}
  - caption: "Outcome: who is in which group is decided on ldap1. Keycloak only reports it in the token."
```

**Predict.** The realm already has groups named `ops` and `staff`, which bob and alice are in. Will erin
land in those, or in new groups?

**Task 2.** On `idp`, add the group mapper under the component, then copy the directory's groups in once:

```bash on:idp
lid=$(kcadm.sh get components -r harbor -q name=office-directory --fields id --format csv --noquotes)
kcadm.sh create components -r harbor -s name=directory-groups -s providerId=group-ldap-mapper \
  -s providerType=org.keycloak.storage.ldap.mappers.LDAPStorageMapper -s parentId="$lid" \
  -s 'config."groups.dn"=["ou=groups,dc=harbor,dc=test"]' -s 'config."group.name.ldap.attribute"=["cn"]' \
  -s 'config."group.object.classes"=["groupOfNames"]' -s 'config."membership.ldap.attribute"=["member"]' \
  -s 'config."membership.attribute.type"=["DN"]' -s 'config."membership.user.ldap.attribute"=["uid"]' \
  -s 'config.mode=["READ_ONLY"]' -s 'config."user.roles.retrieve.strategy"=["LOAD_GROUPS_BY_MEMBER_ATTRIBUTE"]' \
  -s 'config."preserve.group.inheritance"=["false"]' -s 'config."ignore.missing.groups"=["false"]' \
  -s 'config."drop.non.existing.groups.during.sync"=["false"]' -s 'config."groups.path"=["/"]'
mid=$(kcadm.sh get components -r harbor -q parent="$lid" -q name=directory-groups --fields id --format csv --noquotes)
kcadm.sh create "user-storage/$lid/mappers/$mid/sync?direction=fedToKeycloak" -r harbor
```

- `parentId="$lid"` hangs the mapper under `office-directory`. `groups.dn` is where groups live; `cn` is
  a group's name; `groupOfNames` is their object class.
- `membership.ldap.attribute member` with type `DN`: a group lists its members by full DN.
- `LOAD_GROUPS_BY_MEMBER_ATTRIBUTE`: a person's groups are found by searching for groups whose `member`
  holds that person's DN. `mode READ_ONLY`: Keycloak never changes a group on `ldap1`.
- `groups.path /` puts them at the top of the realm's group tree, where `/ops` and `/staff` already are.
- The last line asks the mapper to copy the groups from the directory into Keycloak (`fedToKeycloak`) now.

Then read erin's groups as app1 sees them:

```bash on:ws1
pyite-sso-walk --user erin --password Erin-2026 --show http://sso-web--app1--80.localhost:8081/whoami | grep OIDC_CLAIM_groups
```

- `--show` prints the last page in full: app1's `/whoami` lists every claim as `OIDC_CLAIM_<name>=`.

### What happened

```text
OIDC_CLAIM_groups=staff,ops
```

The groups landed in the realm's existing `/ops` and `/staff`: same names, same path. So erin and bob are
in one group `ops` now, one from the directory and one typed into Keycloak. On `ldap1` the source looks
like this (`ldapsearch -LLL -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b
ou=groups,dc=harbor,dc=test`, trimmed):

```text
…
dn: cn=ops,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: ops
member: uid=erin,ou=people,dc=harbor,dc=test
member: uid=hank,ou=people,dc=harbor,dc=test
…
```

```quiz
question: "hank is in ops on ldap1 but has never signed in. Is he in Keycloak's group ops?"
choices:
  - text: "He appears there once Keycloak has read him, at his first sign-in or a sync; ldap1 decides either way"
    correct: true
    why: "Membership comes from the member values on ldap1; Keycloak only keeps copies of people it has read."
  - text: "Never: only people typed into Keycloak can be in its groups"
    why: "erin, who came from the directory, is in ops now."
  - text: "Yes, and he can sign in without a password"
    why: "Every sign-in is still a bind on ldap1 with the person's own password."
```

## Part 3 — Admin pages for ops only

### The idea

app1 already lets in anyone Keycloak signed in (`Require valid-user`). Its `/admin/` pages should open only
for ops. `mod_auth_openidc` can decide on any claim of the ID token: `Require claim groups:ops` lets a
request through only when the `groups` claim holds `ops`. Keycloak says who erin is and what groups she is
in; app1 decides what that allows.

```show
title: "Two people ask app1 for /admin/"
text: "Step through erin and frank, both signed in, asking for the same page."
simplifies: "The sign-ins themselves are left out; only app1's decision is drawn."
scene:
  type: table
  from: "sso-web-directory: pyite-sso-walk to /admin/ as erin and as frank on ws1"
tables:
  "app1: /admin/":
    columns: [person, groups claim, answer]
    rows: []
simulate:
  - caption: "erin's ID token says groups staff,ops. Require claim groups:ops matches, and app1 serves the page."
    tables: {"app1: /admin/": {set: [[erin, "staff,ops", "200 admin pages"]]}}
    mark: {"app1: /admin/": {erin: ok}}
  - caption: "frank's says staff only. He is signed in, so it's not a sign-in problem: app1 refuses him the page."
    tables: {"app1: /admin/": {set: [[frank, staff, "401 Unauthorized"]]}}
    mark: {"app1: /admin/": {frank: bad}}
  - caption: "Outcome: the same sign-in, two answers. The difference is one value in one claim."
```

**Predict.** frank signs in fine but isn't in ops. Will app1 send him back to Keycloak, or answer him with
an error?

**Task 3.** On `app1`, write the site with a new `<Location /admin>` block, and restart Apache. Everything
else is the site as the earlier steps left it:

```bash on:app1
cat > /etc/apache2/sites-available/app1.conf <<'CONF'
# app1 behind single sign-on: Apache's OpenID Connect module, a relying party of Keycloak's realm harbor
<VirtualHost *:80>
  ServerName sso-web--app1--80.localhost
  DocumentRoot /var/www/app1
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
  OIDCProviderMetadataURL http://idp:8080/realms/harbor/.well-known/openid-configuration
  OIDCClientID app1
  OIDCClientSecret app1-Lab-Secret-2026
  OIDCRedirectURI http://sso-web--app1--80.localhost:8081/redirect_uri
  OIDCCryptoPassphrase app1-Lab-Cookie-Key-2026
  OIDCPKCEMethod S256
  OIDCScope "openid profile email"
  OIDCRemoteUserClaim preferred_username
  OIDCRefreshAccessTokenBeforeExpiry 30
  OIDCInfoHook iat access_token access_token_expires id_token userinfo session
  <Location />
    AuthType openid-connect
    Require valid-user
  </Location>
  # the admin pages: only people whose ID token says they are in the group ops
  <Location /admin>
    AuthType openid-connect
    Require claim groups:ops
  </Location>
  # app1 calls api1 for the signed-in person, with that person's access token
  <Location /orders>
    ProxyPass http://api1/orders
    RequestHeader set Authorization "Bearer %{OIDC_access_token}e"
  </Location>
</VirtualHost>
CONF
systemctl restart apache2
```

- `<Location /admin>` applies to `/admin` and everything under it, and overrides `Require valid-user`
  from `<Location />` there.
- `Require claim groups:ops`: the claim's name, a colon, and the value it must hold. For a list such as
  `groups`, it matches an item in the list (the `mod_auth_openidc` wiki matches one of
  `realm_access.roles` the same way).

Then try both people from `ws1`:

```bash on:ws1
pyite-sso-walk --user erin --password Erin-2026 http://sso-web--app1--80.localhost:8081/admin/ | tail -1
pyite-sso-walk --user frank --password Frank-2026 http://sso-web--app1--80.localhost:8081/admin/ | tail -2
```

### What happened

erin's walk ends with `final: 200` on the page "app1 admin pages". frank's:

```text
   <- 401 Unauthorized (1 ms)  sets mod_auth_openidc_session
final: 401 at http://sso-web--app1--80.localhost:8081/admin/: Unauthorized
```

frank's sign-in worked: app1 even set his session cookie. The 401 is the claim rule refusing him, not
Keycloak. Sending him back to Keycloak would not help, since his groups would come out the same.

```quiz
question: "frank asks to be let in to /admin/. Which change gives him access, the way this lab is built?"
choices:
  - text: "Add him to cn=ops on ldap1"
    correct: true
    why: "His next ID token's groups claim then holds ops, and Require claim groups:ops matches."
  - text: "Add him to the group ops in Keycloak's admin console"
    why: "The mapper is READ_ONLY: Keycloak's groups for directory people come from ldap1."
  - text: "Give him a new password"
    why: "His sign-in already works; the 401 comes from a claim, not the password."
```

## Part 4 — A realm role from a group

### The idea

app1 decides on a group. An application programming interface (API) such as api1 often checks a **role**
in the access token instead. You could give `admin` to each person, as bob has it: as a role on his own
user.

Given to the group `ops`, it follows membership on `ldap1`: roles by group are easier to keep right,
because nobody has to remember to take a role away from someone who changes jobs.

```show
title: "erin's access token after the role mapping"
text: "Step through the part of erin's access token that carries realm roles."
simplifies: "Only realm_access is shown; the token's other claims are left out."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "#"
  from: "sso-web-directory, Keycloak 26.8.4: pyite-sso-walk --claims as erin on ws1"
simulate:
  - caption: "erin's realm roles, read from the access token app1 holds for her. admin is there, though nobody gave it to erin herself."
    run:
      cmd: "pyite-sso-walk --user erin --password Erin-2026 --claims <app1>/whoami"
      out: |
        "realm_access": {
         "roles": [
          "offline_access",
          "admin",
          "uma_authorization",
          "default-roles-harbor"
         ]
        },
      hl: {"\"admin\"": ok}
  - caption: "Outcome: the role comes from the group ops, and erin is in ops because ldap1 says so."
    run:
      hl: {"default-roles-harbor": info}
```

**Predict.** bob has `admin` on his own user. If bob left ops, would he lose `admin`?

**Task 4.** On `idp`, give the realm role `admin` to the group `ops`:

```bash on:idp
kcadm.sh add-roles -r harbor --gname ops --rolename admin
kcadm.sh get-roles -r harbor --gname ops
```

- `add-roles` adds role mappings; `--gname ops` names the group, `--rolename admin` the realm role.
  `get-roles` lists what the group has now.

Then read erin's access token:

```bash on:ws1
pyite-sso-walk --user erin --password Erin-2026 --claims http://sso-web--app1--80.localhost:8081/whoami | sed -n '/access_token_claims/,$p'
```

- `--claims` prints the ID token's claims and the access token's, as app1 holds them; the `sed` keeps the
  access token's part.

### What happened

`realm_access.roles` holds `admin`, as on the card. The roles a person has are the union of their own and
their groups'. bob keeps `admin` whatever group he is in, because it is on his user; erin has it only as
long as she is in ops.

**Explore in the Runs tab.** After Task 3, each run signs erin in and prints her groups and what `/admin/`
answers. Run once with the lever **erin in the directory group ops** on **erin is in ops**, and pin it.
Switch to **erin is taken out of ops** and run again. The lever changes `cn=ops` on `ldap1` as the
directory's administrator, `cn=admin,dc=harbor,dc=test`, never through Keycloak.

In a test run of this
lab, the first run printed `groups: staff,ops` and `/admin/: 200`; the second `groups: staff` and
`/admin/: 401`.

Nothing was synced in between: with `NO_CACHE`, Keycloak read the change at the next
sign-in.

```quiz
question: "erin is taken out of cn=ops on ldap1. What does her next sign-in show?"
choices:
  - text: "groups staff only, no admin role, and a 401 on /admin/"
    correct: true
    why: "Keycloak reads her groups from ldap1 at each sign-in, and the role comes with the group."
  - text: "Nothing changes until an administrator removes her in Keycloak"
    why: "The mapper is read-only and the cache is off: ldap1 is the source of truth."
  - text: "She can't sign in at all"
    why: "Her entry and password are untouched; only her group changed."
```

## Part 5 — Changes in the directory, and Keycloak's copy

### The idea

Keycloak imported each directory person it met into its own database, linked to the entry on `ldap1`
(the user's `federationLink`, Task 1). The directory stays the source: names, addresses and groups are
changed there, by whoever runs it, never in Keycloak (the component is `READ_ONLY`). Keycloak's copy is
brought up to date two ways (Keycloak Server Administration Guide, "Synchronizing LDAP users to
Keycloak"):

- **On lookup.** This component's cache policy is `NO_CACHE`, so Keycloak reads a person's entry from
  `ldap1` whenever it loads them: at sign-in, or when an administrator opens their user. Part 4's runs
  showed that for groups.
- **Periodic sync.** A full sync (`fullSyncPeriod`) "synchronizes all LDAP users into the Keycloak
  database"; a changed-users sync (`changedSyncPeriod`) takes only the users "created or updated after
  the last sync" (the guide).

  This lab's component has neither turned on. They matter for what no lookup reaches: people nobody has opened since a
  change, new people who should show up in the admin console and in group lists before their first
  sign-in, and the copy any cache would keep.

```show
title: "frank's new address, from ldap1 to Keycloak"
text: "Step through the change on ldap1 and what Keycloak shows before and after its sync."
simplifies: "Only the email is followed; the other attributes travel the same way."
scene:
  type: ladder
  from: "sso-web-directory: ldapmodify on ldap1, kcadm.sh get users and the changed-users sync on idp"
  parties: [{adm: "directory admin"}, {ldap1: "ldap1"}, {kc: "Keycloak"}]
simulate:
  - caption: "Keycloak now looks for changed entries every 60 seconds."
    mark: {kc: {text: "changedSyncPeriod 60", tone: info}}
  - caption: "frank's address changes on ldap1, the only place it is kept. ldap1 sets the entry's modifyTimestamp."
    send: [{from: adm, to: ldap1, label: "modify frank: mail frank.shore@…"}]
  - caption: "Within a minute the changed-users sync asks ldap1 for entries changed since the last one, and updates frank's user."
    send: [{from: kc, to: ldap1, label: "search: changed since last sync"}, {from: ldap1, to: kc, label: "frank, mail frank.shore@…"}]
    mark: {kc: {text: "frank.shore@harbor.test", tone: ok}}
  - caption: "Outcome: the directory stays the source; Keycloak's copy follows, on lookup and every minute."
```

**Predict.** With the cache off, does Keycloak show frank's new address before the sync has run?

**Task 5.** On `idp`, make Keycloak sync changed entries every 60 seconds:

```bash on:idp
lid=$(kcadm.sh get components -r harbor -q name=office-directory --fields id --format csv --noquotes)
kcadm.sh update "components/$lid" -r harbor -s 'config.changedSyncPeriod=["60"]'
```

- `config.changedSyncPeriod` is in seconds; the value is a list of strings, like every component setting.

On `ldap1`, change frank's address as the directory's administrator:

```bash on:ldap1
ldapmodify -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: uid=frank,ou=people,dc=harbor,dc=test
changetype: modify
replace: mail
mail: frank.shore@harbor.test
LDIF
```

- `replace: mail` sets the attribute to the one value given, whatever it held before.

On `idp`, read frank's user at once, and again after a minute:

```bash on:idp
kcadm.sh get users -r harbor -q username=frank -q exact=true --fields username,email
sleep 65
kcadm.sh get users -r harbor -q username=frank -q exact=true --fields username,email
```

### What happened

In a capture run, the two reads of frank's user, a little over a minute apart:

```text
[ {
  "username" : "frank",
  "email" : "frank@harbor.test"
} ]

[ {
  "username" : "frank",
  "email" : "frank.shore@harbor.test"
} ]
```

<details class="deeper"><summary>Reading the capture, line by line</summary>

Right after the change on `ldap1`, Keycloak still showed the old address: the admin interface's list of
users reads Keycloak's own stored copy of each federated user, and nothing had told Keycloak the entry had
changed. About a minute later the changed-users sync had run, asked `ldap1` for entries modified since the
last sync, found frank's, and updated the copy.

So the answer to the prediction is no: without a lookup
that goes to the directory or a sync, Keycloak's copy is as old as its last sync.

For a mail address that
is a short delay; for a group that grants access, it is the reason the period should be short, or the
change should be followed by a sync the administrator starts.

</details>

```quiz
question: "Keycloak's component is READ_ONLY. Where does an administrator fix a typo in frank's address?"
choices:
  - text: "On ldap1: Keycloak shows the directory's value and can't write it back"
    correct: true
    why: "With editMode READ_ONLY Keycloak refuses changes to federated attributes; the directory is the source."
  - text: "In Keycloak's admin console, and the sync copies it to ldap1"
    why: "Sync runs one way, from the directory to Keycloak; a READ_ONLY component never writes to ldap1."
  - text: "In both, so they agree"
    why: "One source is the point: two places to change a fact end up disagreeing."
```

## Part 6 — A person who has left

### The idea

hank has left Harbor. Deleting his entry would also lose its history and his group memberships, which
an audit may need, and any app that keys on his user. Most directories **disable** instead. In OpenLDAP
that is the password policy overlay, `slapo-ppolicy`, which `ldap1` runs (its init script loads it, with a
default policy that names only the password attribute: no lockout, no expiry).

The overlay refuses a bind when the entry's `pwdEndTime`, the time its password
stops working, is in the past: "Authentication attempts made after this time will fail" (slapo-ppolicy(5)).

Other directories
have their own switch: Active Directory's `userAccountControl` flag ACCOUNTDISABLE, for one.

Keycloak never holds a directory password: it checks one with a bind to `ldap1` (Part 1). So once `ldap1`
refuses hank's bind, Keycloak refuses his sign-in, at once, with no sync and no change in Keycloak.
What that does not end is a session hank already has; `sso-web-logout` deals with those.

```show
title: "hank tries to sign in after he has left"
text: "Step through the sign-in and the bind Keycloak makes for it."
simplifies: "The redirects to and from Keycloak are left out; they are those of Part 1."
scene:
  type: ladder
  from: "sso-web-directory: pyite-sso-walk as hank on ws1, ldap1's slapd log"
  parties: [{ws1: "ws1 (hank)"}, {kc: "Keycloak"}, {ldap1: "ldap1"}]
simulate:
  - caption: "hank's entry gets a pwdEndTime in the past. His entry, groups and password stay as they were."
    mark: {ldap1: {text: "pwdEndTime 2026-12-01", tone: warn}}
  - caption: "hank types his old password on Keycloak's form, which is still right."
    send: [{from: ws1, to: kc, label: "POST the sign-in form: hank, Hank-2026"}]
  - caption: "Keycloak binds to ldap1 as hank. The overlay refuses the bind: invalid credentials, as for a wrong password."
    send: [{from: kc, to: ldap1, label: "bind uid=hank,…"}, {from: ldap1, to: kc, label: "invalidCredentials (49)", color: "#c92a2a"}]
  - caption: "Keycloak shows the form again, refused. His user is still in Keycloak, linked to ldap1."
    send: [{from: kc, to: ws1, label: "the sign-in form again: refused", color: "#c92a2a"}]
  - caption: "Outcome: one change on ldap1 shuts hank out of every app that signs in through Keycloak."
```

**Predict.** ldap1 refuses hank's bind with the same result code as a wrong password. Why might a
directory not say "this account is disabled"?

**Task 6.** On `ldap1`, end hank's password on Dec 1, then try his bind:

```bash on:ldap1
ldapmodify -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: uid=hank,ou=people,dc=harbor,dc=test
changetype: modify
replace: pwdEndTime
pwdEndTime: 20261201000000Z
LDIF
ldapwhoami -x -H ldaps://ldap1 -D uid=hank,ou=people,dc=harbor,dc=test -w Hank-2026
```

- `pwdEndTime` is LDAP GeneralizedTime, `YYYYMMDDHHMMSSZ`, in Coordinated Universal Time (UTC). A time in the future would end the
  password then: that is how a leaving date can be set ahead.
- `ldapwhoami` binds as hank with his password, as Keycloak will, and prints who the directory thinks
  you are.

On `ws1`, sign hank in to `app1`:

```bash on:ws1
pyite-sso-walk --user hank --password Hank-2026 http://sso-web--app1--80.localhost:8081/whoami | grep -E 'page:|^final' | cut -c1-120
```

### What happened

In a capture run, the bind on `ldap1`, the walk on `ws1`, `slapd`'s log of Keycloak's two binds as
hank, and hank's user in Keycloak afterwards:

```text
ldap_bind: Invalid credentials (49)

   page: the sign-in form; filling it in as hank
   page: the sign-in form again: refused (Invalid username or password.)
final: 200 at http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?session_code=iQoXUuh2…

Dec 26 01:41:45 ldap1 slapd[411]: conn=1074 op=0 BIND dn="uid=hank,ou=people,dc=harbor,dc=test" method=128
Dec 26 01:41:45 ldap1 slapd[411]: conn=1074 op=0 RESULT tag=97 err=49 qtime=0.000019 etime=0.000131 text=
Dec 26 01:41:53 ldap1 slapd[411]: conn=1076 op=0 BIND dn="uid=hank,ou=people,dc=harbor,dc=test" method=128
Dec 26 01:41:53 ldap1 slapd[411]: conn=1076 op=0 RESULT tag=97 err=49 qtime=0.000016 etime=0.000138 text=

[ {
  "username" : "hank",
  "enabled" : true,
  "federationLink" : "daNaUjdKTwi3gzlTinulsw"
} ]
```

<details class="deeper"><summary>Reading the capture, line by line</summary>

The right password, and still `Invalid credentials (49)`: the ppolicy overlay refused the bind because
the password's end time had passed, and it answers as for a wrong password. Keycloak got the same answer
when it bound as hank for the sign-in, and showed its usual "Invalid username or password." The walk's
`final:` is a 200 because the form page itself loaded; the `refused` line is the result.

In Keycloak, hank
is still `enabled` and still linked to the directory (`federationLink`): nothing changed there, and nothing
needed to. One change at the source shut him out of every app that signs in through Keycloak.

</details>

```quiz
question: "hank still had a session open in app1 when his password was ended. What happens to it?"
choices:
  - text: "It keeps working until it ends: nobody asked ldap1 about it"
    correct: true
    why: "app1 trusts its own session, and Keycloak checks the directory only at sign-in; ending sessions is sso-web-logout."
  - text: "app1 ends it at once"
    why: "app1 never talks to ldap1; it learns nothing of the change."
  - text: "Keycloak deletes hank's user at the next sync"
    why: "His entry is still on ldap1, so the sync keeps his user."
```

## Summary

- You connected Keycloak to the office directory read-only over LDAPS, so erin and frank sign in to every app with the password they already have.
- The directory checks every password with a bind as the person; Keycloak keeps a copy of names and attributes, never the password.
- A group mapper reads the directory's groups into Keycloak, and the groups claim carries them to app1.
- app1 opens its admin pages to one group with a rule on that claim: Keycloak says who a person is, and app1 decides what that allows.
- A realm role given to the group follows membership in the directory, while a role given to one user stays whatever group that person is in.
- With the cache off, Keycloak reads a person's entry at each sign-in; the periodic sync is for the stored copies that no lookup reaches.
- You ended hank's password in the directory, and every sign-in through Keycloak was refused at once, with no sync; a session he already had would go on.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| User federation | Keycloak looks people up in another store instead of holding them itself | User federation: where a password is checked |
| Bind | the directory operation that checks a password by signing in as an entry | User federation: where a password is checked |
| Import | Keycloak keeps a local copy of each person it has seen, without the password | User federation: where a password is checked |
| Federation link | the identifier, on Keycloak's copy, of the directory the person came from | User federation: where a password is checked |
| LDAPS | the directory protocol over TLS, so a password in a bind is encrypted | Read-only, encrypted, least privilege |
| Edit mode | the setting that decides whether Keycloak may write changes to the directory | Read-only, encrypted, least privilege |
| Group mapper | the rule that puts people into Keycloak groups from the directory's group entries | Groups, claims and roles |
| Realm role | a name Keycloak puts into the access token, given to a user or to a group | Groups, claims and roles |
| Changed-users sync | a periodic copy of only the entries created or updated since the last sync | Part 5 — Changes in the directory, and Keycloak's copy |
| Password policy overlay | the part of the directory server that refuses a bind once a password's end time has passed | Part 6 — A person who has left |

## Verify

```console
labctl check sso-web-directory
```

## Security lens

- **The bind account.** If `cn=keycloak` could write, anyone who took Keycloak's configuration could
  change the directory. `ldap1`'s rules give signed-in accounts read only (`to * by users read`); read them
  with `ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config olcAccess` on `ldap1`.
- **Passwords stay on ldap1.** A Keycloak database copied off `idp` holds no directory passwords. Keep the
  link on LDAPS, so binds are encrypted: `connectionUrl` in `kcadm.sh get components` says `ldaps://`.
- **Group membership is access.** Whoever can change `cn=ops` on `ldap1` can open app1's admin pages and
  get the role `admin`. Guard directory write rights as tightly as Keycloak's admin console.
- **Leavers.** Disable in the directory, as in Part 6, and every sign-in through Keycloak is refused at
  once. app1 decides on the ID token it got at sign-in, so a session already open keeps the old groups
  until it ends. `sso-web-logout` ends sessions from Keycloak.

## Further consideration

1. With `NO_CACHE`, every sign-in reads `ldap1`. What happens to sign-ins when `ldap1` is down, and what
   would a cache trade for that?
2. app1 checks a group and api1 would check a role. Which is the better thing for an app to depend on
   when groups get renamed?

## Reference

- [Keycloak Server Administration Guide: LDAP and Active Directory](https://www.keycloak.org/docs/latest/server_admin/index.html):
  passwords validated on the LDAP server, never imported (Introduction); edit modes; import; mappers including the group
  mapper (Parts 1, 2); Storage mode (what import gains and costs) and Edit mode (READ_ONLY, WRITABLE,
  UNSYNCED, and choosing the mode when the provider is created) (Concepts)
- [Keycloak Server Administration Guide: Assigning permissions using roles and groups](https://www.keycloak.org/docs/latest/server_admin/index.html):
  realm roles, roles on groups (Part 4)
- [Keycloak Admin CLI](https://www.keycloak.org/docs/latest/server_admin/index.html):
  `kcadm.sh create`, `get`, `update`, `add-roles`, `-q`, `--fields`
- [mod_auth_openidc wiki: Authorization](https://github.com/OpenIDC/mod_auth_openidc/wiki/Authorization):
  `Require claim` on ID token claims (Part 3)
- [Keycloak Server Administration Guide: Synchronizing LDAP users to Keycloak](https://www.keycloak.org/docs/latest/server_admin/index.html):
  periodic full sync and changed users sync, cache policies (Part 5)
- [slapo-ppolicy(5), OpenLDAP 2.6](https://www.openldap.org/software/man.cgi?query=slapo-ppolicy&sektion=5&manpath=OpenLDAP+2.6-Release):
  the default policy, `pwdEndTime` (Part 6)
- [Microsoft: userAccountControl](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties):
  the ACCOUNTDISABLE flag (Part 6)
- [RFC 4511: LDAP, the protocol](https://www.rfc-editor.org/rfc/rfc4511.html): §4.2 the bind operation (Part 1)
- [RFC 4519: LDAP schema for user applications](https://www.rfc-editor.org/rfc/rfc4519.html): `groupOfNames`,
  `member`, `cn`, `givenName` (Parts 1, 2)
- [OpenID Connect Core 1.0 §5.1](https://openid.net/specs/openid-connect-core-1_0.html#StandardClaims):
  `name`, `given_name`, `family_name` (Part 1)
