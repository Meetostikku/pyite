# Ansible Vault: secrets out of plain text, and out of the output

## Introduction

**Where we are.** `ans-primer` tells Ansible's story and outlines Vault and `no_log`; `ans-play-linux-hosts`
and `ans-play-collections` built the project this lab protects: two web servers set up by `site.yml`, with
pinned collections.

**The problem: secrets in a shared project.** An Ansible project needs secrets to do its work: passwords for
`sudo` and for routers, tokens for services. The project itself is meant to be shared, in a Git repository that
the whole team and every build job can read, and a run's output ends up in job logs. A secret written there in
plain text is readable by all of them. **Ansible Vault** encrypts secrets so they can sit in the project without
being readable, and **`no_log`** keeps them out of a task's output.

**Where Vault came from.** Vault came early in Ansible's history: release 1.5, of 28 February 2014, listed it as "a framework for encrypting your playbooks and variable files" ([Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md)). The standards inside a vault file have histories of their own, told in "Going deeper: three standards inside one vault file" in the Concepts.

**Where this lab fits.** This is the third lab of the series `ans-play` in the module `auto-ansible`, after
`ans-play-collections` and before `ans-play-testing`. The routers' passwords it encrypts are used in
`ans-play-network`, the last lab of the series.

## Before you start

- `ans-play-collections`: `site.yml` with its three plays, and `ctl`'s Secure Shell (SSH) key login to the servers.
- `ans-primer`: Ansible Vault and `no_log`, in outline. This lab uses both.

The lab also assumes what the earlier labs taught: variables in the inventory's group files, template tasks, a handler that reloads nginx, and runs in check mode with diff.

## Scenario

The project is about to go into the team's Git repository, where everybody on the team, and every build job, can read it. Today anyone who reads it also gets the servers' `sudo` password, in plain text in `group_vars/servers/main.yml`. Next comes a status page that only monitoring may read, protected by a token; then the routers' passwords for the last lab.

None of these may sit in the repository as readable text, and none may show up in a run's output, which ends up in job logs. This lab encrypts them with **Ansible Vault** and keeps them out of the output with **`no_log`**.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Debian 13, ansible-core 2.19 | the Ansible control node | `eth1` `192.168.0.10/24` |
| `srv1` | Debian 13, nginx | web server, managed by Ansible | `eth1` `192.168.0.21/24` |
| `srv2` | Debian 13, nginx | web server, managed by Ansible | `eth1` `192.168.0.22/24` |
| `r1` | FRR 10.4, AS65001 | router (`ans-play-network`) | `eth1` `192.168.0.1/24` |
| `srl1` | Nokia SR Linux 25.10, AS65002 | router (`ans-play-network`) | `e1-1` `192.168.0.2/24` |

## Concepts for this lab

### What Vault encrypts, and with what

Ansible Vault encrypts data with a password of your choosing, the **vault password**, using the Advanced Encryption Standard (AES) with a 256-bit key; AES256 is the only cipher Vault has (Ansible docs, "Format of files encrypted with Ansible Vault"). Ansible decrypts the data in memory when a run needs it, so the playbook reads the secret like any other variable, and the file on disk stays encrypted.

Vault works at two sizes:

| What | Command | Use it for |
|---|---|---|
| a whole file | `ansible-vault encrypt <file>` | a file of secrets only: nobody can read even the variable names |
| one variable | `ansible-vault encrypt_string` | a secret inside an ordinary file, whose other variables stay readable |

An encrypted file starts with a header line, then the encrypted data as hexadecimal text:

```text
$ANSIBLE_VAULT;1.2;AES256;lab
```

`1.2` is the format version, `AES256` the cipher, and `lab` the **vault ID**: a label saying which vault password opens it. Format `1.1` has no label.

The problem Vault solves is the one in this lab's Scenario: a repository is copied whole to everyone who clones it, so a secret in it must be unreadable to anyone without the password.

<details class="deeper"><summary>Going deeper: three standards inside one vault file, and who made them</summary>

A vault password is something a person chooses, not a random key. Vault's file format, as Ansible documents it, turns it into a protected file with three published standards, each with its own history (Ansible docs, "Format of files encrypted with Ansible Vault").

**From a password to keys: PBKDF2.** Vault runs the Password-Based Key Derivation Function 2 (PBKDF2) over the password and a random *salt*, with "10000 iterations" of the SHA256 hash, and cuts the result into a cipher key, a key for the integrity check, and the cipher's starting value. PBKDF2 belongs to the Public-Key Cryptography Standards (PKCS) series. Request for Comments (RFC) 8018, of January 2017, by K. Moriarty, B. Kaliski and A. Rusch, is "a republication of PKCS #5 v2.1" and obsoletes the earlier RFC 2898 ([RFC 8018, Abstract](https://www.rfc-editor.org/rfc/rfc8018.html)).

The RFC explains both ingredients. The salt serves "the purpose of producing a large set of keys corresponding to a given password", which makes it hard for an attacker to work out keys for a list of common passwords in advance ([RFC 8018 §4.1](https://www.rfc-editor.org/rfc/rfc8018.html#section-4.1)).

The iteration count serves "the purpose of increasing the cost of producing keys from a password", so every guess an attacker tries costs that many rounds of work. The RFC recommends "a minimum iteration count of 1,000", and says that for especially critical keys "an iteration count of 10,000,000 may be appropriate" ([RFC 8018 §4.2](https://www.rfc-editor.org/rfc/rfc8018.html#section-4.2)). Vault's 10000 is above the minimum and far below that upper figure: it slows guessing, and a long random vault password is still what really protects the file.

**The cipher: AES.** The data is encrypted with the Advanced Encryption Standard, 256-bit, as a stream cipher in counter mode. The National Institute of Standards and Technology (NIST) says that "on January 2, 1997, NIST announced the initiation of the AES development effort", that on October 2, 2000 it selected the Rijndael algorithm, and that the standard was published as FIPS 197, a Federal Information Processing Standard, on November 26, 2001 ([NIST, AES Development](https://csrc.nist.gov/projects/cryptographic-standards-and-guidelines/archived-crypto-projects/aes-development)).

**The integrity check.** Encryption alone doesn't tell Ansible whether it used the right password, or whether someone altered the file. So Vault computes a Hash-based Message Authentication Code (HMAC), in the documentation's words an "RFC2104 style HMAC", over the ciphertext with the second key. A wrong vault password gives a different HMAC key, so the HMAC Ansible computes no longer matches the one stored in the file.

RFC 2104, of February 1997, by H. Krawczyk and R. Canetti of International Business Machines (IBM) and M. Bellare of the University of California, San Diego, defines HMAC, a mechanism that "uses a secret key for calculation and verification" ([RFC 2104 §1](https://www.rfc-editor.org/rfc/rfc2104.html#section-1)). Its authors' goals included "to use, without modifications, available hash functions" and "to allow for easy replaceability of the underlying hash function".

</details>

### Vault IDs and where the password comes from

A project can have several vault passwords, one per vault ID: one for the servers' secrets, another for the routers', so each team gets only the password it needs. Ansible needs to know each password without asking for it on every run. `vault_identity_list` in `ansible.cfg` gives it a list of `label@source` pairs, where the source is a file holding the password (Ansible docs, "Managing vault passwords"):

```text
vault_identity_list = lab@~/.ansible/vault/lab, net@~/.ansible/vault/net
```

To decrypt, Ansible uses the passwords it was given; by default the label in a file's header is only a hint, and with `vault_id_match = True` each password is used only for data encrypted under its own label (Ansible configuration, DEFAULT_VAULT_ID_MATCH). To encrypt, `--encrypt-vault-id lab` says which one to use. The password files themselves stay outside the project, in `/root/.ansible/vault/`, so the repository never holds them.

### The vault_ prefix

Ansible's own tips are to keep each secret in a vaulted file under a name starting with `vault_`, and to point the ordinary variable at it from a readable file (Ansible docs, "Tips and tricks", "Keep vaulted variables safely visible"):

```text
group_vars/servers/main.yml   ansible_become_password: "{{ vault_become_password }}"
group_vars/servers/vault.yml  vault_become_password: …          (encrypted)
```

Then `grep -r ansible_become_password` still finds where the setting comes from, and only its value is hidden.

## Part 1 — The sudo password in an encrypted file

### The idea

Move the password into `group_vars/servers/vault.yml`, encrypt that file under the vault ID `lab`, and let `main.yml` point at it. Ansible loads every file in `group_vars/servers/` for the hosts in `servers`, encrypted or not, so nothing else changes.

```show
title: "A vaulted variable, from disk to sudo"
text: "Step through Task 1's proof: sudo works, the file on disk is ciphertext, and only the vault password opens it."
simplifies: "head -3 shows only the header and two of the file's lines of hexadecimal; the decryption happens in memory and prints nothing of its own."
scene: {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-vault, ansible-core 2.19.11 on ctl"}
simulate:
  - caption: "An ad-hoc command with become. ansible.cfg's vault_identity_list told Ansible where the password for the vault ID lab is. Ansible decrypted vault.yml in memory, and sudo got the password through main.yml's vault_become_password."
    run:
      cmd: "ansible servers -b -m ansible.builtin.command -a 'id -un'"
      out: |
        srv2 | CHANGED | rc=0 >>
        root
        srv1 | CHANGED | rc=0 >>
        root
      hl: {root: ok}
  - caption: "On disk the file stays encrypted. The first line is the header: the format version, the cipher and the vault ID. The rest is the encrypted text, in hexadecimal."
    run:
      cmd: head -3 group_vars/servers/vault.yml
      out: |
        $ANSIBLE_VAULT;1.2;AES256;lab
        37303866656237663363393838303635633361323461356361653136326439336365646265373034
        3137386165363131386361326433653732373537616238310a313133386639343034336131663061
      hl: {"$ANSIBLE_VAULT;1.2;AES256;lab": info}
  - caption: "ansible-vault view decrypts it with the same password, for a person to read. The file itself isn't changed."
    run:
      cmd: ansible-vault view group_vars/servers/vault.yml
      out: |
        ---
        vault_become_password: srv-lab-pw
      hl: {"vault_become_password: srv-lab-pw": warn}
```

**Predict.** After Task 1, `grep -r srv-lab-pw /root/ans` searches the whole project for the password. How many files will it find?

**Task 1.** Make a vault password for the ID `lab`, tell Ansible where it is, encrypt the `sudo` password, and point `main.yml` at it:

```bash on:ctl
cd /root/ans
mkdir -p -m 700 /root/.ansible/vault
printf '%s\n' 'lab-vault-pass' > /root/.ansible/vault/lab
chmod 600 /root/.ansible/vault/lab
sed -i '/^\[defaults\]/a vault_identity_list = lab@~/.ansible/vault/lab' ansible.cfg
cat > group_vars/servers/vault.yml <<'YAML'
---
vault_become_password: srv-lab-pw
YAML
ansible-vault encrypt --encrypt-vault-id lab group_vars/servers/vault.yml
cat > group_vars/servers/main.yml <<'YAML'
---
# How ctl logs in to the servers: with ctl's SSH key. sudo's password is in vault.yml, encrypted.
ansible_user: ansible
ansible_become_password: "{{ vault_become_password }}"
YAML
ansible servers -b -m ansible.builtin.command -a 'id -un'
```

| Line | What it does |
|---|---|
| `printf '%s\n' 'lab-vault-pass' > …` | the vault password, a test value for this lab series, in a file only root may read (`chmod 600`) |
| `sed -i '/^\[defaults\]/a …'` | adds the `vault_identity_list` line right after `[defaults]` in `ansible.cfg` |
| `ansible-vault encrypt --encrypt-vault-id lab …` | encrypts the file in place, with the password for the ID `lab` |
| `ansible servers -b … 'id -un'` | an ad-hoc command with become (`-b`): prints the user it runs as |

### What happened

```text
srv2 | CHANGED | rc=0 >>
root
srv1 | CHANGED | rc=0 >>
root
```

`sudo` worked on both servers, so Ansible decrypted the password without asking. Look at the file, then at what it holds:

```bash on:ctl
cd /root/ans
head -3 group_vars/servers/vault.yml
ansible-vault view group_vars/servers/vault.yml
```

```text
$ANSIBLE_VAULT;1.2;AES256;lab
37303866656237663363393838303635633361323461356361653136326439336365646265373034
3137386165363131386361326433653732373537616238310a313133386639343034336131663061
---
vault_become_password: srv-lab-pw
```

The header names the format, the cipher and the vault ID; the rest means nothing without the vault password. `ansible-vault view` decrypts it for you to read, and `ansible-vault edit` opens it decrypted in an editor and encrypts it again on save. The Predict: `grep -r srv-lab-pw /root/ans` finds nothing, because the only copy is encrypted.

```quiz
question: "A colleague clones the project but has no ~/.ansible/vault/lab. What happens when they run site.yml?"
choices:
  - text: "It stops while loading the servers' variables: Ansible can't decrypt vault.yml"
    correct: true
    why: "An encrypted file that no vault password opens is an error, not something Ansible skips. They need the password from whoever keeps it."
  - text: "It runs, without the sudo password, and the become tasks fail"
    why: "Ansible doesn't skip a file it can't decrypt: it stops and says it found no vault secret that decrypts it."
  - text: "Ansible asks them to choose a new vault password"
    why: "A vault password is needed to open what was encrypted with it; there is no way to set a new one without the old."
```

## Part 2 — One secret in a readable file, kept out of the output

### The idea

nginx can serve a small status page, `stub_status`, with its connection counters (nginx docs, `ngx_http_stub_status_module`). Monitoring may read it; nobody else should. Here only a Hypertext Transfer Protocol (HTTP) request with the header `X-Status-Token` carrying the right token gets it, and nginx answers everything else with `403 Forbidden`.

The token sits beside `web_port` and `site_title` in `group_vars/servers/web.yml`, an ordinary file that should stay readable. So encrypt only that one value, with `encrypt_string`. It prints a YAML (YAML Ain't Markup Language) entry with the tag `!vault`, which says "the value below is encrypted" (Ansible docs, "Creating encrypted variables").

Encryption on disk is only half of it. A template task run with `--diff` prints the lines it changes, and the token is one of them: a run in a build job would write it into the job's log. `no_log: true` on a task hides the task's details from the output, its arguments and its result (Ansible docs, "Protecting sensitive data with no_log"). The task still runs, and the recap still counts it.

```show
title: "The same task, with and without no_log"
text: "Step through a --check --diff run of the status token's task, as a build job would log it, with no_log turned off and on."
simplifies: "srv1 only, and the status token's task only. The run without no_log is a throwaway copy of site.yml, made only to show what no_log hides; the temporary file name is trimmed."
scene:
  - {type: terminal, id: without, host: "without no_log", prompt: "#", from: "ans-play-vault run after Task 2, ansible-core 2.19.11 (Dec 21)"}
  - {type: terminal, id: with, host: "with no_log: true", prompt: "#", from: "ans-play-vault run after Task 2, ansible-core 2.19.11 (Dec 21)"}
simulate:
  - caption: "The template task renders status-token.conf with the token given on the command line and compares it with srv1's copy. Without no_log, --diff prints the changed lines, so both tokens go into the log as plain text: the real one on the - line, the test one on the + line."
    run:
      without:
        cmd: ansible-playbook site-no-nolog.yml --check --diff -e status_token=probe-5e2c --limit srv1
        out: |
          TASK [The status token for nginx] **********************************************
          --- before: /etc/nginx/snippets/status-token.conf
          +++ after: /root/.ansible/tmp/…/status-token.conf.j2
          @@ -1,5 +1,5 @@
           # Ansible managed
           # Only a request that carries the status token may read the status page.
          -if ($http_x_status_token != "st-7d41-lab-token") {
          +if ($http_x_status_token != "probe-5e2c") {
               return 403;
           }
        hl: {"st-7d41-lab-token": bad, "probe-5e2c": bad}
  - caption: "With no_log: true, the task's details are hidden: the log gets only the host's status. The task still ran, and the recap still counts it."
    run:
      with:
        cmd: ansible-playbook site.yml --check --diff -e status_token=probe-5e2c --limit srv1
        out: |
          TASK [The status token for nginx] **********************************************
          changed: [srv1]
        hl: {"changed: [srv1]": ok}
```
**Predict.** Task 2 adds the token's task with `no_log: true`. What will a `--diff` run print for the *other* template tasks, such as the home page?

**Task 2.** Encrypt the token as one variable, add the nginx snippet that checks it, add `/status` to the site's configuration, and add the token's task before the configuration task:

```bash on:ctl
cd /root/ans
ansible-vault encrypt_string --encrypt-vault-id lab 'st-7d41-lab-token' --name status_token >> group_vars/servers/web.yml
cat > templates/status-token.conf.j2 <<'J2'
# {{ ansible_managed }}
# Only a request that carries the status token may read the status page.
if ($http_x_status_token != "{{ status_token }}") {
    return 403;
}
J2
cat > templates/site.conf.j2 <<'J2'
# {{ ansible_managed }}
server {
    listen {{ web_port }};
    root /var/www/site;
    index index.html;

    location = /status {
        include /etc/nginx/snippets/status-token.conf;
        stub_status;
    }
}
J2
python3 - <<'PY'
p = "site.yml"
s = open(p).read()
task = """    - name: The status token for nginx
      ansible.builtin.template:
        src: templates/status-token.conf.j2
        dest: /etc/nginx/snippets/status-token.conf
        mode: "0640"
      no_log: true
      notify: Reload nginx

"""
anchor = "    - name: The nginx configuration for the site\n"
s = s.replace(anchor, task + anchor, 1)
open(p, "w").write(s)
PY
ansible-playbook site.yml
```

| Line | What it does |
|---|---|
| `encrypt_string … 'st-7d41-lab-token' --name status_token` | prints `status_token: !vault |` and the encrypted value; `>>` adds it to `web.yml`. The token is a test value |
| `$http_x_status_token` | nginx's variable for the request header `X-Status-Token` |
| `return 403;` | any other request to `/status` gets `403 Forbidden` |
| `location = /status { … }` | `=` matches exactly `/status`; `include` reads the snippet, `stub_status` serves the counters |
| the `python3` block | inserts the new task just before the configuration task, so the snippet exists before nginx is told to use it |
| `mode: "0640"` | the snippet holds the token, so other accounts on the server may not read it |

### What happened

The run reports the snippet and the configuration as changed, and the handler reloads nginx. Look at `web.yml`:

```text
web_port: 8080
site_title: Lab web
status_token: !vault |
          $ANSIBLE_VAULT;1.2;AES256;lab
          33363966306334663436323666323932343031353936393530303761626635306638313361303831
          ...
```

`web_port` and `site_title` are still readable; only the token is encrypted. Ask `srv1` for the page, without and with the token:

```bash on:ctl
curl -si http://srv1:8080/status | head -1
curl -s -H "X-Status-Token: st-7d41-lab-token" http://srv1:8080/status
```

```text
HTTP/1.1 403 Forbidden
Active connections: 1
server accepts handled requests
 3 3 3
Reading: 0 Writing: 1 Waiting: 0
```

Now the leak, and why `no_log` is there. Override the token for one dry run, so a change shows, with `-e`, which beats every other source of a variable (`ans-reading-precedence`):

```bash on:ctl
cd /root/ans
ansible-playbook site.yml --check --diff -e status_token=probe-5e2c | grep -A3 'status token'
```

```text
TASK [The status token for nginx] **********************************************
changed: [srv1]
changed: [srv2]
```

The task would change, and `probe-5e2c` appears nowhere. Without `no_log`, the same run printed the snippet's diff, `+if ($http_x_status_token != "probe-5e2c") {`, and the real token on the line above it. The Predict: the other template tasks show their diffs as before. `no_log` is per task, so it hides only the task that handles the secret.

```quiz
question: "Why encrypt the token with encrypt_string instead of encrypting all of web.yml?"
choices:
  - text: "web.yml's other variables, the port and the title, stay readable for review and grep; only the secret is hidden"
    correct: true
    why: "A whole encrypted file hides every name and value in it. One encrypted variable hides only what needs hiding."
  - text: "encrypt_string uses a stronger cipher"
    why: "Both use AES256, the only cipher Vault has."
  - text: "Encrypted files can't be in group_vars"
    why: "They can: Task 1's vault.yml is one."
```

## Part 3 — A second vault ID for the routers

### The idea

The routers' passwords belong to the network team, who should not need the servers' vault password to work on the routers, nor the other way round. So they get a vault ID of their own, `net`, with its own vault password. `ctl` holds both passwords, so its runs can decrypt both; a person or a job holding only one password can open only that team's secrets.

```show
title: "Two vault IDs, two keys"
text: "Step through who can open which secrets once the routers' passwords are under the ID net."
simplifies: "ANSIBLE_VAULT_IDENTITY_LIST stands in for a person or job that has only one password. The decrypted files are cut to their variable names with cut -d: -f1, so no password is shown. Long lines are cut with …."
scene:
  - {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-vault run after Task 3, ansible-core 2.19.11 (Dec 21)"}
  - {type: table}
tables:
  "who can open what":
    columns: [password, "servers' file (lab)", "routers' file (net)"]
    rows: []
simulate:
  - caption: "Each file's first line names its vault ID: the servers' file was encrypted with the lab password, the routers' file with the net password."
    run:
      cmd: head -1 group_vars/routers/vault.yml; head -1 group_vars/servers/vault.yml
      out: |
        $ANSIBLE_VAULT;1.2;AES256;net
        $ANSIBLE_VAULT;1.2;AES256;lab
      hl: {"AES256;net": info, "AES256;lab": info}
  - caption: "With only the lab password, the servers' file opens."
    run:
      cmd: 'ANSIBLE_VAULT_IDENTITY_LIST=lab@… ansible-vault view group_vars/servers/vault.yml | cut -d: -f1'
      out: |
        ---
        vault_become_password
      hl: {vault_become_password: ok}
    tables: {"who can open what": {set: [["lab only", opens, ""]]}}
  - caption: "The routers' file doesn't: it wasn't encrypted with that password, so no secret Ansible has can decrypt it."
    run:
      cmd: ANSIBLE_VAULT_IDENTITY_LIST=lab@~/.ansible/vault/lab ansible-vault view group_vars/routers/vault.yml
      out: "[ERROR]: Decryption failed (no vault secrets were found that could decrypt). for group_vars/…"
      hl: {"Decryption failed": bad}
    tables: {"who can open what": {set: [["lab only", opens, "Decryption failed"]]}}
    mark: {"who can open what": {"lab only": warn}}
  - caption: "The net password opens the routers' file."
    run:
      cmd: 'ANSIBLE_VAULT_IDENTITY_LIST=net@… ansible-vault view group_vars/routers/vault.yml | cut -d: -f1'
      out: |
        ---
        vault_frr_password
        vault_srl_password
      hl: {vault_frr_password: ok}
    tables: {"who can open what": {set: [["net only", "", opens]]}}
  - caption: "ctl lists both IDs in ansible.cfg, so its own runs open both files; a person or job given only one password opens only that team's."
    run:
      cmd: grep vault_identity_list ansible.cfg
      out: "vault_identity_list = lab@~/.ansible/vault/lab, net@~/.ansible/vault/net"
      hl: {"lab@~/.ansible/vault/lab, net@~/.ansible/vault/net": info}
    tables: {"who can open what": {set: [["ctl, with both", opens, opens]]}}
    mark: {"who can open what": {"ctl, with both": ok}}
```
**Predict.** With both IDs in `vault_identity_list`, Ansible has two passwords. Which one can open `group_vars/routers/vault.yml`, and where does the file say so?

**Task 3.** Make the `net` password, add it to `vault_identity_list`, and encrypt the routers' passwords under it:

```bash on:ctl
cd /root/ans
printf '%s\n' 'net-vault-pass' > /root/.ansible/vault/net
chmod 600 /root/.ansible/vault/net
sed -i 's|^vault_identity_list = lab@~/.ansible/vault/lab$|vault_identity_list = lab@~/.ansible/vault/lab, net@~/.ansible/vault/net|' ansible.cfg
mkdir -p group_vars/routers
cat > group_vars/routers/vault.yml <<'YAML'
---
vault_frr_password: frr-lab-pw
vault_srl_password: NokiaSrl1!
YAML
ansible-vault encrypt --encrypt-vault-id net group_vars/routers/vault.yml
ansible routers -m ansible.builtin.debug -a 'msg="{{ inventory_hostname }} has a password of {{ (vault_frr_password if inventory_hostname == "r1" else vault_srl_password) | length }} characters"'
```

| Line | What it does |
|---|---|
| the `sed -i` line | rewrites the `vault_identity_list` line with both IDs, separated by a comma |
| `group_vars/routers/` | the inventory's `routers` group holds `r1` (in `frr`) and `srl1` (in `srl`), so both get these variables |
| `NokiaSrl1!` | SR Linux's default `admin` password in containerlab, a lab value |
| `ansible.builtin.debug … \| length` | proves the value decrypts, printing only its length, not the password |

### What happened

```text
r1 | SUCCESS => {
    "msg": "r1 has a password of 10 characters"
}
srl1 | SUCCESS => {
    "msg": "srl1 has a password of 10 characters"
}
```

Both decrypt. `head -1 group_vars/routers/vault.yml` shows `$ANSIBLE_VAULT;1.2;AES256;net`: the label is how a person, and Ansible, knows which password belongs to the file. The Predict: only the `net` password can open it, since that is the one it was encrypted with; the header's label records which. Without `vault_id_match` Ansible treats the label as a hint, and the encryption itself is what keeps the `lab` password out.

The debug task printed the length, not the password, on purpose: `debug` of a secret is the commonest way one ends up in a log. `ans-play-network` gives these variables to the network connections.

```quiz
question: "A job should only manage the servers. Which vault password should it get?"
choices:
  - text: "Only lab's: it can decrypt the servers' secrets and nothing of the routers'"
    correct: true
    why: "That is the point of two vault IDs: each password opens one team's secrets, so a leaked job secret exposes only that team's."
  - text: "Both, because site.yml is in the same project as the routers' files"
    why: "A playbook that only targets servers loads only the servers' group_vars; it never needs to decrypt the routers' file."
  - text: "net's, because it was added last and is tried first"
    why: "The order in vault_identity_list doesn't decide what a password can open: a password only opens what was encrypted with it, and this job needs the servers' secrets."
```

## Implementation notes

- **Vault protects files at rest, not a running controller.** On `ctl` the vault passwords are in files beside the project, so anyone who is root on `ctl` can decrypt everything. With `--vault-id label@script`, the source may instead be a client script (saved as executable) that fetches the password from a secrets manager, so the password never sits on disk.
- **`no_log` and debugging.** `-vvv` doesn't show what `no_log` hides. `ANSIBLE_DEBUG=1` writes much more, and Ansible's docs warn it can expose secrets; never turn it on in a shared log.
- **Rekeying.** `ansible-vault rekey --new-vault-id …` re-encrypts a file with a new password. Do it when someone who had the old one leaves; Git still holds the old encrypted copies, which the old password opens.

## Summary

- Ansible Vault encrypts data with a key made from a vault password. Ansible decrypts it in memory when a run needs it, so playbooks use the secret like any other variable while the file on disk stays encrypted.
- You moved the servers' sudo password into an encrypted file. A readable file points at it by name, so a search still shows where the setting comes from, and a search for the password itself finds nothing.
- Encrypt a whole file when it holds only secrets; encrypt a single variable when the rest of the file should stay readable, as you did with the status page's token.
- Encryption on disk doesn't protect the output. A template task run with diff prints the lines it changes, secrets included, unless the task is set to hide its details.
- Hiding is set per task. You showed that the token's task printed nothing about the token while the other template tasks still showed their diffs.
- You put the routers' passwords under a second vault ID with its own vault password, so whoever holds only one password can open only that team's secrets.
- Vault protects files at rest. Anyone who is root on the control node can read the vault passwords there and decrypt everything.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ansible Vault | Ansible's encryption for files and variables | What Vault encrypts, and with what |
| Vault password | the password of your choosing that a vault's encryption keys are made from | What Vault encrypts, and with what |
| Advanced Encryption Standard (AES) | the cipher Vault uses, with a 256-bit key | What Vault encrypts, and with what |
| Encrypted file | a whole file of secrets, in which even the variable names are unreadable | What Vault encrypts, and with what |
| Encrypted variable | one encrypted value inside a file that otherwise stays readable | Part 2 — One secret in a readable file, kept out of the output |
| Vault ID | a label saying which vault password opens a piece of encrypted data | Vault IDs and where the password comes from |
| Vault identity list | the setting that pairs each vault ID with the file holding its password | Vault IDs and where the password comes from |
| Vault prefix | a naming habit: the secret gets a name starting with "vault", and a readable variable points at it | The vault_ prefix |
| No-log setting | a task setting that hides the task's arguments and result from the output | Part 2 — One secret in a readable file, kept out of the output |
| Rekeying | encrypting a file again with a new vault password | Implementation notes |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ans-play-vault
```

## Security lens

- **Where the secret still exists.** After this lab the passwords are encrypted in the project, but still in `ctl`'s vault files, in memory during a run, and in the servers' own `sudo` and nginx configuration. Vault narrows who can read them; it doesn't make them disappear.
- **Git history.** Encrypting a file that was committed in plain text before leaves the plain copy in history. Change the secret itself, not only the file.
- **The output is a document too.** Job logs are often kept longer, and read by more people, than the repository. `no_log` on every task that handles a secret is part of the same job as Vault.
- **A token is a password.** The status token travels as a header over plain HTTP here, readable by anyone on the management local area network (LAN). In production, serve `/status` only on a management address or over Transport Layer Security (TLS).

## Further consideration

1. The vault passwords are files on `ctl`. What changes if `ctl`'s jobs run in a build system instead, and where would the vault password live there?
2. Two teams, two vault IDs. What would a third ID be for in your network, and who would hold its password?
3. `no_log` hides a task's details. What does it make harder when the task fails, and how would you still find out why?

## Reference

- [Ansible docs, Format of files encrypted with Ansible Vault](https://docs.ansible.com/projects/ansible/latest/vault_guide/vault_using_encrypted_content.html#format-of-files-encrypted-with-ansible-vault): the header, format 1.1 and 1.2, AES256; PBKDF2 with 10000 iterations of SHA256, AES in counter mode, the "RFC2104 style HMAC" over the ciphertext (Concepts; Going deeper: three standards)
- [Ansible docs, Managing vault passwords: vault IDs](https://docs.ansible.com/projects/ansible/latest/vault_guide/vault_managing_passwords.html#vault-ids): labels and password sources (Concepts, Part 3)
- [Ansible configuration, DEFAULT_VAULT_IDENTITY_LIST](https://docs.ansible.com/projects/ansible/latest/reference_appendices/config.html#default-vault-identity-list): `vault_identity_list` (Part 1)
- [`ansible-vault encrypt --encrypt-vault-id`](https://docs.ansible.com/projects/ansible/latest/cli/ansible-vault.html#cmdoption-ansible-vault-encrypt-encrypt-vault-id): choosing the ID to encrypt with (Part 1)
- [Ansible docs, Tips and tricks](https://docs.ansible.com/projects/ansible/latest/tips_tricks/ansible_tips_tricks.html): "Keep vaulted variables safely visible", the `vault_` prefix (Concepts)
- [Ansible configuration, DEFAULT_VAULT_ID_MATCH](https://docs.ansible.com/projects/ansible/latest/reference_appendices/config.html#default-vault-id-match): the label as a hint, or as a rule (Concepts, Part 3)
- [Ansible FAQ, keep secret data](https://docs.ansible.com/projects/ansible/latest/reference_appendices/faq.html#keep-secret-data): `no_log` for tasks that handle secrets (Part 2)
- [Ansible docs, Creating encrypted variables](https://docs.ansible.com/projects/ansible/latest/vault_guide/vault_encrypting_content.html#encrypt-string-for-use-in-yaml): `encrypt_string` and the `!vault` tag (Part 2)
- [Ansible docs, Protecting sensitive data with no_log](https://docs.ansible.com/projects/ansible/latest/reference_appendices/logging.html#protecting-sensitive-data-with-no-log): what `no_log` hides, and the `ANSIBLE_DEBUG` caveat (Part 2)
- [nginx `ngx_http_stub_status_module`](https://nginx.org/en/docs/http/ngx_http_stub_status_module.html#example): the status page and its counters (Part 2)
- [Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md), stable-1.9 branch: 1.5 (28 February 2014) introduces ansible-vault (Introduction)
- K. Moriarty, B. Kaliski and A. Rusch, [RFC 8018, PKCS #5: Password-Based Cryptography Specification Version 2.1](https://www.rfc-editor.org/rfc/rfc8018.html), January 2017: Abstract (republication of PKCS #5 v2.1, obsoletes RFC 2898), §4.1 salt, §4.2 iteration count and the 1,000 and 10,000,000 figures (Going deeper: three standards)
- NIST, [AES Development](https://csrc.nist.gov/projects/cryptographic-standards-and-guidelines/archived-crypto-projects/aes-development): the effort announced on January 2, 1997, Rijndael selected on October 2, 2000, FIPS 197 published on November 26, 2001 (Going deeper: three standards)
- H. Krawczyk, M. Bellare and R. Canetti, [RFC 2104, HMAC: Keyed-Hashing for Message Authentication](https://www.rfc-editor.org/rfc/rfc2104.html), February 1997: §1, the secret key, the design objectives (Going deeper: three standards)
