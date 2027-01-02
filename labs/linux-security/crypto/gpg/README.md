# GnuPG: keys, signatures and encrypted files

## Introduction

**What GnuPG is, and the problem it solves.** The Transport Layer Security (TLS) lab, `hardening-crypto-tls-certificates`, protected bytes on the wire. Once `curl` has the page, it is an ordinary file again, with no protection left.

GnuPG, the GNU Privacy Guard, protects the files themselves. It uses the OpenPGP format, defined in Request for Comments (RFC) 4880, which a newer RFC has since replaced (see below). Because the protection is part of the file:

- a signed file can be checked years later;
- an encrypted file stays safe on a shared disk, in an email, or in `/srv/drop`.

The price is that nobody manages the protection for you. A TLS connection makes fresh keys and throws them away without anyone noticing. A protected file may be opened in ten years, so somebody has to keep the right key for ten years, and know whose it is. Most of this lab is about that.

**Where it came from.** All of this began with one person's worry about ordinary mail. In 1991 Phil Zimmermann published Pretty Good Privacy (PGP) for free. He asked why people who send email without encryption don't send all their paper mail on postcards, and a measure in a 1991 United States Senate bill, which would have had equipment makers let the government read encrypted messages, led him to publish that year ([Zimmermann, Why I Wrote PGP](https://www.philzimmermann.com/EN/essays/WhyIWrotePGP.html)).

PGP soon became a company's product, and that raised a question: what happens to your encrypted files if the company stops? In August 1997 Zimmermann and Jon Callas asked the Internet Engineering Task Force (IETF) to standardize the format under the name OpenPGP, mainly so that strong encryption would outlive the company.

GnuPG answered a second problem. PGP wasn't free software, and it depended on patented algorithms. When important patents ran out in 1997, Richard Stallman asked European programmers to write a replacement, because export law kept the GNU project from doing it in the United States. Werner Koch took it up and released the first version on December 20, 1997. Version 1.0.0 followed on September 7, 1999 ([Koch, A Short History of the GNU Privacy Guard, 2007](https://lists.gnupg.org/pipermail/gnupg-announce/2007q4/000268.html)).

The standard has moved on as well. RFC 9580 replaced RFC 4880 in July 2024 ([RFC 9580](https://www.rfc-editor.org/rfc/rfc9580.html)). The packets you'll see in Part 4 use the older layout, which the new document still describes.

**Where this lab fits.** This is lab 2 of the series `hardening-crypto`. Lab 1, `hardening-crypto-tls-certificates`, had a certificate authority vouch for a server's key; here people vouch for each other's keys by comparing fingerprints. The files travel with `scp`, as in `hardening-ssh-transfer-tunnels`.

## Before you start

- `hardening-crypto-tls-certificates`: public and private keys, signatures, fingerprints as hashes.
- `hardening-ssh-transfer-tunnels`: `scp` with a key.
- **Linux accounts**: switching to another user, home folders, and who may read a file.

## Scenario

`srv1` now serves its page over TLS, with a certificate from the office's own certificate authority (CA). But TLS protects a connection only while it lasts.

Two people now want protection that stays with a file:

- **Alice**, on `ws1`, wants to post a notice that anyone can prove came from her.
- **Bob**, on `srv1`, keeps the payroll. He wants to send Alice a file that stays secret wherever it is copied.

In this lab you give each of them a GnuPG key pair. They swap the public halves as plain files, and then use the keys to sign and to encrypt.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server; Bob's account is here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | Alice's workstation | `eth1` `192.168.1.20/24` |

You are `root` on both nodes. You become Alice or Bob with `su - alice` and `su - bob` (`users-accounts-sudo` covers `su`), and `exit` takes you back to root.

Files that are safe to share go through `/srv/drop` on `srv1`, a folder every account may write to. There is no key server and no internet: keys travel only as files.

**What's real here.** `gpg` is the real GnuPG that Debian 13 ships, and every key, signature, encrypted file and message you see is what it really makes. A few things stand in for real life:

- **The phone call.** In Part 2, Alice and Bob should compare fingerprints over a channel an attacker can't touch, such as in person or on the phone. Here you play both of them, so "the phone call" is you reading both terminals side by side.
- **No passphrases.** The keys in this lab have no passphrase, so the checks and **Start solved** can use them without anyone typing. Concepts explains what a real key needs.
- **SSH set up for you.** Alice already has a Secure Shell (SSH) key on `ws1`, made when the lab started, that her account on `srv1` trusts. `ws1` also already knows `srv1`'s host key. `hardening-ssh-keys` showed how both are done by hand; here they only carry files.
- **The cards.** The animated cards are drawings that slow down what gpg does in a moment. They are not captures.

## Concepts for this lab

### Two keys, two jobs

Each person has a **key pair**: a **private key** they keep to themselves, and a **public key** they give to everyone. What you can do depends on which half you hold:

| You want to… | You use… | The other side uses… |
|---|---|---|
| prove a file is from you and unchanged (**sign**) | your private key | your public key, to verify |
| make a file only one person can read (**encrypt**) | their public key | their private key, to decrypt |

**Signing.** A signature is made over a **hash** of the file: a short fingerprint of its contents (RFC 4880 §2.2). Change a single byte of the file and the hash changes, so the signature no longer fits.

**Encrypting.** Public-key encryption is slow, so OpenPGP combines two kinds (RFC 4880 §2.1). It works like a locked box with the key in a sealed envelope:

1. GnuPG picks a random **session key**, used for this one file only.
2. It encrypts the file with that session key, using a fast **symmetric** cipher: one where the same key locks and unlocks.
3. It encrypts only the small session key with the recipient's public key, and puts it in front of the file.

The recipient's private key opens the envelope; the session key inside opens the box.

Speed is the usual reason given for the two steps, and there is a second benefit. Every file gets a new session key. If someone managed to work out one of them, they could read that one file and would have to start again for the next ([GNU Privacy Handbook, Hybrid ciphers](https://www.gnupg.org/gph/en/manual.html)). The handbook adds a sober point: the combination is only as strong as the weaker of its two halves.

### Who says the key is really Bob's?

There is no CA here to vouch for anyone. Anyone can make a key that says "Bob <bob@office.test>".

GnuPG solves this with **certification**. To certify a key is to sign it, saying "I checked: this key belongs to this person". GnuPG trusts a key only when someone you trust has certified it. The person you trust most is yourself.

So before Alice certifies "Bob's" key, she compares its **fingerprint** with Bob. The fingerprint is a hash of the public key, 40 hexadecimal digits long. She compares it over a channel she already trusts, such as in person or on the phone. If it matches, the key is the one Bob made.

Why a fingerprint, and not the key itself? Because two people have to compare it by eye or by voice. Reading 40 hexadecimal digits aloud is a small job. Nobody would read out the whole key.

<details class="deeper"><summary>Going deeper: trusting people you never met</summary>

Checking every key in person works for two people in one office. For a hundred it is a chore. PGP's answer is the **web of trust**: you let people you trust do some of the checking. If Alice has certified Bob's key, and has also told gpg that Bob is careful when he certifies others, then a key that Bob certified counts as valid for her too.

GnuPG's default rule says how much is enough. A key is valid if you certified it yourself, or one fully trusted person did, or three partly trusted people did, and the chain back to you is at most five steps long ([GNU Privacy Handbook, Using trust to validate keys](https://www.gnupg.org/gph/en/manual.html)).

Note the two separate questions. "Is this really Bob's key?" is about the key. "Would I rely on Bob's word about other keys?" is about the person. You can answer yes to the first and no to the second. The lab only asks the first.

The weak spot is effort. GnuPG's own manual says that anecdotal evidence suggests even security-conscious users rarely take the time to do this thoroughly ([gpg(1)](https://manpages.debian.org/trixie/gpg/gpg.1.en.html)).

</details>

### What this lab chose, and why

`gpg --quick-gen-key` with `default` for the algorithm and the usage makes whatever GnuPG 2.4 uses by default (GnuPG manual, "OpenPGP Key Management"). You'll see what that is in Part 1.

- **Algorithms.** The default is a pair of elliptic-curve keys, Ed25519 and Curve25519. Both are designed for about 128 bits of security (RFC 8032 §1, RFC 7748 §4.1 and §7), like the P-256 keys of the TLS lab.
- **Expiry.** Keys expire after a year (`1y`). An expiry date is a safety net if a key is lost, and the owner can extend it.
- **No passphrase.** `--passphrase ''` makes a key without protection; the manual names it as the way to do so.
  - It is here only so that the checks and **Start solved** work without anyone typing.
  - On a real machine, leave that option out, and gpg asks for a passphrase that protects the private key on disk.

Each of these defaults has a reason behind it. GnuPG's developers planned for Curve25519 because many people doubted where the older standard curves came from, among them the P-256 family published by the United States National Institute of Standards and Technology (NIST) ([What's new in GnuPG 2.1](https://www.gnupg.org/faq/whats-new-in-2.1.html)). That is a statement about trust, not a report that those curves were broken.

An expiry date helps in one particular bad case. Suppose you lose control of a key and have no way to revoke it. With a date on it, the key at least falls out of use by itself ([GNU Privacy Handbook, Selecting expiration dates](https://www.gnupg.org/gph/en/manual.html)). The cost is a chore: before the date you extend it, and people who hold your public key need the new copy.

A passphrase gives a thief a second barrier. They must get the key file, and then get past its encryption. The handbook calls the passphrase one of the weakest points, since it is the only protection you have if someone else gets your private key ([same handbook, Protecting your private key](https://www.gnupg.org/gph/en/manual.html)).

## Part 1 — A key pair each

### The idea

Alice's private key will live only in her `~/.gnupg` folder on `ws1`, and Bob's only on `srv1`. The public halves are made to be copied. So each of them exports a text copy of their public key and puts it in `/srv/drop`.

**Predict.** `alice.asc` will sit in a folder anyone can read. Will it hold anything that lets a reader sign or decrypt as Alice? How could you tell by looking at the file?

### How

Three gpg commands do the work:

- `gpg --quick-gen-key USER-ID default default 1y` makes a primary key and an encryption **subkey** (a second key that belongs to the primary one) for one **user ID**: a name and an email address.
- `gpg --list-secret-keys` shows the private keys you hold.
- `gpg --export --armor` writes the public key as text, between `BEGIN PGP PUBLIC KEY BLOCK` lines, safe to copy anywhere.

**Task 1.** On `ws1`, as Alice, make her key pair, look at it, export the public key and copy it to `/srv/drop`. `ws1` already knows `srv1`'s host key (`/etc/ssh/ssh_known_hosts`, `hardening-ssh-keys`), so `scp` doesn't ask:

```bash on:ws1
su - alice
gpg --batch --passphrase '' --quick-gen-key 'Alice <alice@office.test>' default default 1y
gpg --list-secret-keys
gpg --armor --output alice.asc --export alice@office.test
head -3 alice.asc
scp alice.asc alice@192.168.1.10:/srv/drop/
exit
```

What each piece does:

| Piece | Meaning |
|---|---|
| `--batch` | never stop to ask questions; gpg uses `--passphrase` only together with `--batch` |
| `--passphrase ''` | use an empty passphrase (lab only, see Concepts) |
| `--quick-gen-key 'Alice <alice@office.test>'` | make a new key for this user ID |
| `default default` | the algorithm and the usage: whatever this GnuPG version uses by default |
| `1y` | expire one year from today |
| `--list-secret-keys` | list the private keys in Alice's keyring |
| `--armor` | write text instead of binary, so the file can be pasted or read |
| `--output alice.asc` | write to this file instead of the screen |
| `--export alice@office.test` | export the public key whose user ID contains that address |
| `head -3 alice.asc` | print the file's first three lines |
| `scp alice.asc alice@192.168.1.10:/srv/drop/` | copy the file to `srv1`, logging in there as `alice` |

Then on `srv1`, as Bob. He is already on the server, so he exports straight into the drop folder:

```bash on:srv1
su - bob
gpg --batch --passphrase '' --quick-gen-key 'Bob <bob@office.test>' default default 1y
gpg --armor --output /srv/drop/bob.asc --export bob@office.test
exit
ls -l /srv/drop
```

### What happened

```text
gpg: revocation certificate stored as '/home/alice/.gnupg/openpgp-revocs.d/9521699BBB4A446824ECAC9992AB350DD2CD37E2.rev'
/home/alice/.gnupg/pubring.kbx
------------------------------
sec   ed25519 2026-12-16 [SC] [expires: 2027-12-16]
      9521699BBB4A446824ECAC9992AB350DD2CD37E2
uid           [ultimate] Alice <alice@office.test>
ssb   cv25519 2026-12-16 [E]

-----BEGIN PGP PUBLIC KEY BLOCK-----

mDMEayITGRYJKwYBBAHaRw8BAQdAi1Kucy+9OsIH1A+A41qVV1hv9pQEKrXGxUrZ
```

and on `srv1`:

```text
-rw-rw-r-- 1 alice alice 640 Dec 16 04:27 alice.asc
-rw-rw-r-- 1 bob   bob   632 Dec 16 04:27 bob.asc
```

**One key pair is really two keys.** Read the listing line by line:

| Line | What it says |
|---|---|
| `/home/alice/.gnupg/pubring.kbx` | the keyring file gpg read |
| `sec ed25519 2026-12-16 [SC] [expires: 2027-12-16]` | the **primary** private key (`sec`): an Ed25519 key, made today, that may sign (`S`) and certify other keys (`C`), and expires in a year |
| `9521699B…D2CD37E2` | the key's **fingerprint**, 40 hexadecimal digits; its last 16 digits are the shorter **key ID** |
| `uid [ultimate] Alice <alice@office.test>` | the user ID; `[ultimate]` means gpg trusts this key completely, because it is Alice's own |
| `ssb cv25519 2026-12-16 [E]` | the secret **subkey** (`ssb`): a Curve25519 key that may encrypt (`E`) |

One key signs and another encrypts, so each can be replaced on its own. Your fingerprints differ from these: every key is new.

Many designers of security protocols think it is a bad idea to use one key for both encryption and signatures. The RFC says this was one of the motivating forces behind the version 4 key format, which has separate signing and encryption keys ([RFC 4880 §14](https://www.rfc-editor.org/rfc/rfc4880.html#section-14)).

The two keys also live different lives. The primary key collects the certifications that other people gave you, which are hard to get back, so you want to keep it. An encryption key is better changed now and then, because whoever breaks it can read everything ever encrypted to it ([GNU Privacy Handbook, Selecting expiration dates](https://www.gnupg.org/gph/en/manual.html)). The primary key signs each new subkey, so the people who checked your primary key don't have to check again.

The key ID is handy in messages, but don't use it to identify a person's key. It is only a part of the fingerprint, and the standard warns that key IDs are not guaranteed to be unique ([RFC 9580 §3.3](https://www.rfc-editor.org/rfc/rfc9580.html#section-3.3)).

**A revocation certificate came for free.** gpg wrote one into `~/.gnupg/openpgp-revocs.d`. If the private key is ever stolen, publishing that certificate tells everyone to stop trusting the key.

It is made this early for a reason. A revocation normally has to be signed by the key it revokes (GnuPG also lets you name a designated revoker in advance), or any prankster could revoke yours. That is the lesson's own reasoning; the sources cited here don't state why. So on the day you lose the key or forget its passphrase, it is too late to make one.

Older versions left this to you. GnuPG 2.1 began to write one for each new key pair ([What's new in GnuPG 2.1](https://www.gnupg.org/faq/whats-new-in-2.1.html)). Treat it with care: anybody who gets hold of it can publish it and make your key useless.

**The exported file holds only the public key.** `head -3` shows the file starts with `BEGIN PGP PUBLIC KEY BLOCK`, and the lines after it are the key in text form. Nothing in it lets a reader sign or decrypt as Alice.

**The drop folder.** `ls -l` shows each file owned by the account that wrote it: `alice.asc` by `alice`, because `scp` logged in as `alice@srv1`. Each public key is a little over 600 bytes of text (640 and 632).

```show
title: "What each person keeps and what they publish"
text: "Step through Task 1: alice's key pair as gpg lists it on ws1, then the drop folder on srv1 with the two public halves."
simplifies: "Output printed in this lab's README; bob's key pair, made the same way on srv1, isn't listed there."
scene: {type: table, from: "hardening-crypto-gpg Task 1: gpg -K on ws1, ls -l /srv/drop on srv1 (printed in this README)"}
tables:
  "alice's keyring on ws1 (kept)":
    columns: [line, key, may]
    rows:
      - ["sec (primary key)", "…", "…"]
      - ["ssb (subkey)", "…", "…"]
  "/srv/drop on srv1 (published)":
    columns: [file, owner, size]
    rows:
      - [alice.asc, "…", "…"]
      - [bob.asc, "…", "…"]
simulate:
  - caption: "alice makes her key pair. The primary private key (sec) is Ed25519 and may sign and certify other keys [SC]; it expires in a year."
    tables: {"alice's keyring on ws1 (kept)": {set: [["sec (primary key)", "ed25519, 2026-12-16", "sign, certify [SC]"]]}}
    mark: {"alice's keyring on ws1 (kept)": {"sec (primary key)": info}}
  - caption: "With it came a secret subkey (ssb), Curve25519, that may only encrypt [E]. Both private halves stay in /home/alice/.gnupg on ws1 and are never copied."
    tables: {"alice's keyring on ws1 (kept)": {set: [["ssb (subkey)", "cv25519, 2026-12-16", "encrypt [E]"]]}}
    mark: {"alice's keyring on ws1 (kept)": {"sec (primary key)": ok, "ssb (subkey)": ok}}
  - caption: "alice exports the public half as text and copies it with scp, logging in as alice@srv1, so srv1 lists the file as hers: 640 bytes."
    tables: {"/srv/drop on srv1 (published)": {set: [[alice.asc, alice, "640 bytes"]]}}
    mark: {"/srv/drop on srv1 (published)": {alice.asc: info}}
  - caption: "bob exports his straight into the folder: 632 bytes. Anyone may read both files, which is what a public key is for. The private halves never left home."
    tables: {"/srv/drop on srv1 (published)": {set: [[bob.asc, bob, "632 bytes"]]}}
    mark: {"/srv/drop on srv1 (published)": {alice.asc: ok, bob.asc: ok}}
```

```quiz
question: "A key listing shows ssb cv25519 [E]. What may that key do?"
choices:
  - text: "Encrypt: files sent to its owner are encrypted to this subkey"
    correct: true
    why: "The letters in brackets are the key's usage: E is encrypt. Here S (sign) and C (certify) sit on the primary key."
  - text: "Sign its owner's files"
    why: "That would be S; in this lab it is on the ed25519 primary key."
  - text: "Nothing until its owner certifies it"
    why: "Your own keys are trusted ultimately from the start."
```

## Part 2 — Swapping public keys, checked by fingerprint

### The idea

`/srv/drop` is writable by everyone. Suppose someone swapped `bob.asc` for a key of their own. Alice would then encrypt the payroll for the wrong person.

**Importing** a key into your **keyring** (the file where gpg keeps the keys it knows) is harmless: it only stores it. **Certifying** it, saying "I checked: this key is Bob's", is the step that matters. A certification is only as good as the fingerprint check before it.

### How

| Command | What it does |
|---|---|
| `gpg --show-keys FILE` | reads a key file and prints it, without importing it |
| `gpg --import FILE` | adds the key to your keyring |
| `gpg --fingerprint USER-ID` | prints the fingerprint in groups of four, easy to read aloud |
| `gpg --quick-lsign-key FINGERPRINT` | certifies the key with a **local** signature: one that is never exported, so it affects only your own keyring (GnuPG manual, `--quick-lsign-key`) |
| `gpg --list-keys USER-ID` | lists the public key and, after the user ID, how valid gpg thinks it is |

```show
title: "From [ unknown] to [ full ]"
text: "Step through Task 2: bob's view of alice's key before and after he certifies it, then alice doing the same for bob's key."
simplifies: "Output printed in this lab's README; the import messages are left out, and the phone call that checks the fingerprint happens off screen."
scene: {type: terminal, host: "bob@srv1 and alice@ws1", prompt: "$", from: "hardening-crypto-gpg Task 2 on srv1 and ws1 (printed in this README)"}
simulate:
  - caption: "bob has imported alice.asc. gpg stores it but calls it unknown: nobody bob trusts has vouched for it. pub and sub, not sec and ssb: bob holds only the public halves."
    run:
      cmd: gpg --fingerprint alice@office.test
      out: |
        pub   ed25519 2026-12-16 [SC] [expires: 2027-12-16]
              9521 699B BB4A 4468 24EC  AC99 92AB 350D D2CD 37E2
        uid           [ unknown] Alice <alice@office.test>
        sub   cv25519 2026-12-16 [E]
      hl: {"[ unknown]": warn, "9521 699B BB4A 4468 24EC  AC99 92AB 350D D2CD 37E2": info}
  - caption: "bob reads those 40 digits to alice over the phone, a channel nobody in /srv/drop can touch. They match Part 1, so he certifies the key locally. Now it is fully valid."
    run:
      cmd: gpg --quick-lsign-key 9521699BBB4A446824ECAC9992AB350DD2CD37E2; gpg --list-keys alice@office.test
      out: |
        pub   ed25519 2026-12-16 [SC] [expires: 2027-12-16]
              9521699BBB4A446824ECAC9992AB350DD2CD37E2
        uid           [  full  ] Alice <alice@office.test>
        sub   cv25519 2026-12-16 [E]
      hl: {"[  full  ]": ok}
  - caption: "After alice checks the fingerprint and runs --quick-lsign-key, bob's key also shows [  full  ] in her keyring. A certification is only as good as the fingerprint check before it."
```

**Predict.** Before Alice certifies Bob's key, will gpg let her encrypt a file to it with `--batch`?

**Task 2.** On `srv1`, as Bob, import Alice's key, print its fingerprint and certify it. Compare the fingerprint with the one `gpg --fingerprint` shows Alice on `ws1`: you are both of them here, so look at both terminals.

```bash on:srv1
su - bob
gpg --show-keys /srv/drop/alice.asc
gpg --import /srv/drop/alice.asc
gpg --fingerprint alice@office.test
gpg --quick-lsign-key FINGERPRINT
gpg --list-keys alice@office.test
exit
```

Replace `FINGERPRINT` with the 40 digits you compared, spaces removed.

Then on `ws1`, as Alice, do the same with Bob's key. This time try an encryption to Bob before and after `--quick-lsign-key`:

```bash on:ws1
su - alice
scp alice@192.168.1.10:/srv/drop/bob.asc .
gpg --import bob.asc
gpg --fingerprint bob@office.test
gpg --batch --encrypt --recipient bob@office.test --output /tmp/test.gpg notice.txt
gpg --quick-lsign-key FINGERPRINT
gpg --list-keys bob@office.test
exit
```

The encryption line uses `--encrypt` (encrypt a file), `--recipient` (to this person's key) and `--output` (write the result here); `--batch` means gpg may not stop to ask you anything. Part 4 uses the same options.

### What happened

On `srv1`, after the import and after certifying:

```text
pub   ed25519 2026-12-16 [SC] [expires: 2027-12-16]
      9521 699B BB4A 4468 24EC  AC99 92AB 350D D2CD 37E2
uid           [ unknown] Alice <alice@office.test>
sub   cv25519 2026-12-16 [E]

pub   ed25519 2026-12-16 [SC] [expires: 2027-12-16]
      9521699BBB4A446824ECAC9992AB350DD2CD37E2
uid           [  full  ] Alice <alice@office.test>
sub   cv25519 2026-12-16 [E]
```

These listings say `pub` and `sub`, not `sec` and `ssb`: Bob holds only Alice's public keys. The fingerprint is the same 40 digits Alice saw in Part 1, printed in groups by `--fingerprint`.

**Before certifying,** the user ID showed `[ unknown]`. On `ws1`, the encryption to Bob's key at that point failed:

```text
gpg: A43F2A85777BE111: There is no assurance this key belongs to the named user
gpg: notice.txt: encryption failed: Unusable public key
```

In batch mode gpg refused to encrypt to a key nobody had vouched for. Used interactively, it would have asked you instead. `A43F2A85777BE111` is the key ID of Bob's encryption subkey: a subkey has a fingerprint, and so a key ID, of its own.

The refusal may feel unfriendly, but consider the alternative. If gpg had encrypted the file anyway, nothing would have looked wrong. You would have had a file, no error, and perhaps a stranger able to read it. Secrecy has no test you can run afterward, so gpg asks its question before, while the answer can still change something. That is the lesson's own reasoning; the message itself only says what gpg doesn't know.

**After `--quick-lsign-key`,** the same key showed `[  full  ]`. A key Alice trusts ultimately, her own, has certified it, so gpg now treats it as Bob's.

Why the local kind? A normal certification can be exported with the key, and other people may rely on it. It is a public statement that you checked. A local one never leaves your keyring, and its purpose is to make a key valid in your own environment only ([gpg(1)](https://manpages.debian.org/trixie/gpg/gpg.1.en.html)). If you're sure enough for yourself but wouldn't vouch for the key to strangers, local is the honest choice.

If the fingerprint had not matched, the right move was to delete the imported key (`gpg --delete-keys`) and ask Bob for his again.

```quiz
question: "An email from 'Bob' contains a new key and says 'I lost my old one, use this'. What do you do before certifying it?"
choices:
  - text: "Call Bob on a number you already had and compare the fingerprint"
    correct: true
    why: "Only a channel the sender of the email can't control proves the key is Bob's."
  - text: "Check that the user ID says bob@office.test"
    why: "Anyone can put any name and address in a key's user ID."
  - text: "Reply to the email and ask Bob to confirm"
    why: "The reply goes to whoever sent the email, which is the person you can't yet trust."
```

## Part 3 — A signature anyone can check

### The idea

Alice's notice will sit in a shared folder where anyone could edit it. She can't stop that, but she can make any change detectable.

A **detached signature** is a separate small file that goes next to the notice. Anyone who holds her public key can check that `notice.txt` is exactly what she wrote. The notice itself stays unchanged and readable.

**Predict.** Bob changes one character in a copy of the notice and checks the signature against the copy. Which line will gpg print: "BAD signature", or a warning that the key is unknown?

### How

- `gpg --armor --detach-sign notice.txt` signs the file and writes the signature, as text, to `notice.txt.asc`.
- `gpg --verify notice.txt.asc notice.txt` hashes the file again and checks the signature with the signer's public key. It prints `Good signature` or `BAD signature`, followed by how valid it thinks the signer's key is.

```show
title: "Sign with the private key, verify with the public one"
text: "Step through alice signing the notice and bob checking it, then checking a changed copy."
simplifies: "The hash and the signature are shown as one step each; gpg's packets and the hash algorithm's name are left out."
stage:
  nodes:
    alice: {at: [60, 120], icon: "👩", label: "alice (private key)"}
    drop: {at: [260, 120], icon: "📥", label: "/srv/drop"}
    bob: {at: [460, 120], icon: "👨", label: "bob (alice's public key)"}
  links:
    - alice-drop
    - drop-bob
tables:
  "bob's checks":
    columns: [file checked, result]
    rows: []
simulate:
  - caption: "alice hashes notice.txt and signs the hash with her private key: that signature is notice.txt.asc."
    ports: {alice:drop: {text: "signed", tone: ok}}
  - caption: "She copies the notice and the signature to the drop folder."
    send: [{from: alice, to: drop, label: "notice.txt + .asc", color: "#1c7ed6"}]
  - caption: "bob hashes the notice himself and checks the signature against that hash with alice's public key: they match."
    send: [{from: drop, to: bob, label: "notice.txt + .asc", color: "#2b8a3e"}]
    tables: {"bob's checks": {set: [[notice.txt, "Good signature [full]"]]}}
  - caption: "A copy with 08:00 changed to 07:00 hashes differently, so the same signature no longer fits: BAD signature. A Good result therefore means the file is exactly what alice signed."
    tables: {"bob's checks": {set: [["changed copy", "BAD signature"]]}}
    ports: {bob:drop: {text: "BAD", tone: bad}}
```

**Task 3.** On `ws1`, as Alice, sign the notice and copy both files to the drop folder:

```bash on:ws1
su - alice
gpg --armor --detach-sign notice.txt
cat notice.txt.asc
scp notice.txt notice.txt.asc alice@192.168.1.10:/srv/drop/
exit
```

On `srv1`, as Bob, verify it, then verify a changed copy. The `sed` line copies the notice to `/tmp/changed.txt` with `08:00` replaced by `07:00`:

```bash on:srv1
su - bob
gpg --verify /srv/drop/notice.txt.asc /srv/drop/notice.txt
sed 's/08:00/07:00/' /srv/drop/notice.txt > /tmp/changed.txt
gpg --verify /srv/drop/notice.txt.asc /tmp/changed.txt
exit
```

### What happened

```text
gpg: Signature made Wed Dec 16 04:27:16 2026 UTC
gpg:                using EDDSA key 9521699BBB4A446824ECAC9992AB350DD2CD37E2
gpg: Good signature from "Alice <alice@office.test>" [full]
gpg: Signature made Wed Dec 16 04:27:16 2026 UTC
gpg:                using EDDSA key 9521699BBB4A446824ECAC9992AB350DD2CD37E2
gpg: BAD signature from "Alice <alice@office.test>" [full]
```

Each check prints three lines:

| Line | Meaning |
|---|---|
| `Signature made …` | when Alice signed; the time is stored inside the signature |
| `using EDDSA key 9521…37E2` | which key signed: Alice's primary key, by its fingerprint. Ed25519 is a kind of EdDSA, the Edwards-curve Digital Signature Algorithm (RFC 8032) |
| `Good signature from "…" [full]` | the verdict, then the signer's user ID and how valid Bob thinks that key is |

**The real notice** got `Good signature … [full]`. That says two things: the file is unchanged since it was signed, and the key that signed it is one Bob has certified.

**The changed copy** got `BAD signature`, and gpg exited with status 1, which a script can test. One changed character was enough.

A signature proves who signed and that nothing changed. It doesn't hide anything: anyone can still read the notice.

You will meet detached signatures most often when you download software. The Advanced Intrusion Detection Environment (AIDE) project, whose tool the reading on file integrity covers, publishes a signature next to each source archive. Its manual tells you to check the archive, and then to make sure the signing key itself isn't a fake by comparing its fingerprint with one published elsewhere ([AIDE manual, Source Code Verification](https://aide.github.io/doc/)). Those are the two halves of this lab: Part 3, and before it Part 2.

One detail is weaker than it looks. The time in the output is what the signer's computer wrote into the signature. A wrong clock gives a wrong time, and a signer can set the clock. The signature shows that the holder of the key claimed that time, and no more (the lesson's own reasoning).

```quiz
question: "gpg says Good signature from \"Alice <alice@office.test>\" [unknown]. What do you know?"
choices:
  - text: "The file is unchanged since the key in your keyring signed it, but nobody you trust has said that key is Alice's"
    correct: true
    why: "Good means the signature matches; [unknown] means the key isn't certified, so the name is only a claim."
  - text: "The file was signed by Alice"
    why: "Only if the key is really Alice's, which [unknown] doesn't say."
  - text: "The file has been changed"
    why: "A changed file gives BAD signature."
```

## Part 4 — A file only alice can read

### The idea

Bob encrypts the payroll to Alice's public key. From then on the file can sit in `/srv/drop`, be copied, or be backed up. Only the holder of Alice's private key can read it.

**Predict.** After encrypting, Bob runs `gpg --decrypt` on his own encrypted file. What happens?

### How

- `gpg --encrypt --recipient alice@office.test` makes a session key, encrypts the file with it, and encrypts the session key to Alice's encryption subkey.
- `gpg --list-packets FILE` shows the pieces of an OpenPGP file, called **packets**, without writing out the content.
- `gpg --decrypt FILE` reverses the encryption with the private key, and prints the result (or writes it to `--output`).
- `file FILE` is not part of gpg: it guesses what kind of data a file holds.

```show
title: "Hybrid encryption: a session key wrapped for one person"
text: "Step through bob encrypting payroll.csv to alice, and who can open it."
simplifies: "Compression and the integrity check inside the encrypted packet are left out."
stage:
  nodes:
    bob: {at: [60, 120], icon: "👨", label: "bob"}
    drop: {at: [260, 120], icon: "📥", label: "/srv/drop"}
    alice: {at: [460, 120], icon: "👩", label: "alice"}
  links:
    - bob-drop
    - drop-alice
tables:
  "payroll.csv.gpg":
    columns: [packet, holds]
    rows:
      - [pubkey enc, "(not yet)"]
      - [encrypted data, "(not yet)"]
simulate:
  - caption: "gpg picks a random session key and encrypts payroll.csv with it, using a symmetric cipher: the same key locks and unlocks."
    tables: {"payroll.csv.gpg": {set: [[encrypted data, "the file, under the session key"]]}}
  - caption: "It encrypts the session key to alice's Curve25519 subkey, and puts that packet in front of the data: a public-key encrypted packet."
    tables: {"payroll.csv.gpg": {set: [[pubkey enc, "the session key, for alice's subkey only"]]}}
  - caption: "The file goes to the drop folder. Anyone can copy it; without alice's private key it is only noise, to bob too."
    send: [{from: bob, to: drop, label: "payroll.csv.gpg", color: "#1c7ed6"}]
    ports: {drop:bob: {text: "can't open", tone: muted}}
  - caption: "alice's private key unwraps the session key, and the session key opens the file. Only her private key could start that chain."
    send: [{from: drop, to: alice, label: "payroll.csv.gpg", color: "#2b8a3e"}]
    ports: {alice:drop: {text: "decrypted", tone: ok}}
```

**Task 4.** On `srv1`, as Bob, encrypt the payroll for Alice into the drop folder and try to open it yourself:

```bash on:srv1
su - bob
gpg --encrypt --recipient alice@office.test --output /srv/drop/payroll.csv.gpg payroll.csv
file /srv/drop/payroll.csv.gpg
gpg --decrypt /srv/drop/payroll.csv.gpg
exit
```

On `ws1`, as Alice, fetch it, look at its packets and decrypt it:

```bash on:ws1
su - alice
scp alice@192.168.1.10:/srv/drop/payroll.csv.gpg .
gpg --list-packets payroll.csv.gpg
gpg --output payroll.csv --decrypt payroll.csv.gpg
cat payroll.csv
exit
```

### What happened

Bob's side:

```text
/srv/drop/payroll.csv.gpg: data
gpg: encrypted with cv25519 key, ID 62B4BA8E1A74CD9C, created 2026-12-16
      "Alice <alice@office.test>"
gpg: public key decryption failed: No secret key
gpg: decryption failed: No secret key
```

**`file` sees only `data`:** no readable text survives encryption.

**Not even Bob can decrypt it.** The file names only Alice's subkey, by its key ID `62B4BA8E1A74CD9C`. Bob has no private key for it, so gpg stops with `No secret key`.

Alice's side (`--list-packets`, then the decryption):

```text
:pubkey enc packet: version 3, algo 18, keyid 62B4BA8E1A74CD9C
	data: [263 bits]
	data: [392 bits]
:encrypted data packet:
	length: 101
	mdc_method: 2
:compressed packet: algo=2
:literal data packet:
	mode b (62), created 1797395237, name="payroll.csv",
	raw data: 32 bytes
name,salary
alice,4100
bob,3900
```

The `--list-packets` output is shortened here. Read it from the top; it is the card's table, made real:

| Packet | What it holds |
|---|---|
| `pubkey enc packet … keyid 62B4BA8E1A74CD9C` | the wrapped session key, for Alice's subkey only; `algo 18` is the public-key algorithm, by its number in OpenPGP |
| `encrypted data packet` | the file, under the session key |
| `compressed packet` | the content, compressed before it was encrypted |
| `literal data packet … name="payroll.csv"` | the original file: its name and its 32 bytes of data |

Because Alice holds the private key, `--list-packets` could also open the encrypted packet and show the two packets inside it. The 32 bytes are the three lines of `payroll.csv`, newlines included (12 + 11 + 9). `gpg -v --decrypt` also names the cipher: `AES256.CFB encrypted data`.

The order of the packets tells you what gpg did, from the inside out: it wrapped the data with its name, compressed that, and encrypted the result. Compression has to come first. Well-encrypted data looks random, and random data has no patterns left to squeeze out (the lesson's own reasoning; the standard gives the order, and adds only that compression makes some tampering show up as an error, [RFC 4880 §2.3](https://www.rfc-editor.org/rfc/rfc4880.html#section-2.3)).

Encrypting doesn't sign. Alice knows that only she can read the file, but not who sent it. `gpg --sign --encrypt` would do both.

Why doesn't gpg sign every encrypted file on its own? Because a signature is evidence. The authors of the standard note that many people don't want to sign everything they send, and value being able to deny a message as much as they value its integrity ([RFC 9580 §5.13.1](https://www.rfc-editor.org/rfc/rfc9580.html#section-5.13.1)). So the two stay separate, and you decide each time. For a payroll file, you would usually want both.

<details class="deeper"><summary>Going deeper: how a damaged file is noticed without a signature</summary>

The mdc method line in the packet list belongs to a small check called the Modification Detection Code (MDC). It is a hash of the content, stored inside the encrypted part. When the file is decrypted, gpg computes the hash again and compares. Method 2 means the hash is the Secure Hash Algorithm 1 (SHA-1) ([RFC 4880 §9.4](https://www.rfc-editor.org/rfc/rfc4880.html#section-9.4)).

It is there because encryption alone doesn't notice changes. Someone who can't read a file could still cut off its end or alter parts of it. The check is stronger than nothing and weaker than a signature, on purpose, so that people keep deniability ([RFC 9580 §5.13.1](https://www.rfc-editor.org/rfc/rfc9580.html#section-5.13.1)). It also says nothing about the sender, because anyone can make a new encrypted file with a correct check (the lesson's own reasoning).

The rule that goes with it matters more than the check. A program must not hand over the decrypted content before the check has passed, because doing so can leak the content. The newer standard replaces this check with a more rigorous kind of encryption that includes its own ([RFC 9580 §13.7](https://www.rfc-editor.org/rfc/rfc9580.html#section-13.7)).

</details>

```quiz
question: "Bob wants a copy of the payroll file he could decrypt himself later. What is the simplest way?"
choices:
  - text: "Add himself as a second recipient: --recipient alice@office.test --recipient bob@office.test"
    correct: true
    why: "The session key is then wrapped once for each recipient's public key, in the same file."
  - text: "Use his public key to decrypt it"
    why: "Public keys only encrypt and verify; decrypting needs a private key."
  - text: "Nothing: gpg always lets the sender decrypt"
    why: "His decryption just failed with No secret key."
```

## Summary

- TLS protects a connection while it lasts; OpenPGP protection is part of the file, so it lasts as long as the file does.
- Sign with your own private key, and others verify with your public key. Encrypt with the recipient's public key, and only their private key decrypts.
- Encryption uses two steps: a fresh session key locks the file, and the recipient's public key locks the session key.
- You made a key pair for Alice and one for Bob. Each has a primary key that signs and certifies, and a subkey that encrypts.
- Anyone can put any name on a key. You certified each key only after comparing its fingerprint over a channel you already trusted.
- gpg refused, in batch mode, to encrypt to a key that nobody had vouched for.
- One changed character turned a good signature into a bad one. A signature proves who signed and that nothing changed; it hides nothing.
- Even Bob couldn't open the file he encrypted to Alice, and encryption alone didn't tell Alice who sent it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Key pair | A private key you keep and a public key you give to everyone | Two keys, two jobs |
| Session key | A random key used to encrypt one file only | Two keys, two jobs |
| Symmetric cipher | A cipher where the same key locks and unlocks | Two keys, two jobs |
| Fingerprint | A hash of a public key, 40 hexadecimal digits long | Who says the key is really Bob's? |
| Certification | Signing a key to say that it belongs to the person it names | Who says the key is really Bob's? |
| Local signature | A certification that never leaves your own keyring | Part 2 |
| User ID | The name and email address a key claims | Part 1 |
| Subkey | A second key that belongs to a primary key; here it encrypts | Part 1 |
| Revocation certificate | A file you publish to tell everyone to stop trusting a key | Part 1 |
| Detached signature | A signature in a small file of its own, next to the signed file | Part 3 |
| Packet | One piece of an OpenPGP file | Part 4 |

## Verify

```console
labctl check hardening-crypto-gpg
```

The **Checks** panel runs the same checks.

## Security lens

- The private keys here have no passphrase, so anyone who reads `~alice/.gnupg/private-keys-v1.d` can sign and decrypt as Alice. On a real machine, give every key a passphrase (`gpg --change-passphrase alice@office.test`) and keep the home directory mode `700`.
- A swapped public key is the classic attack on a shared folder. Certify only after comparing fingerprints on a channel you already trust. Spot unchecked keys with `gpg --list-keys`, where `[ unknown]` means "not checked".
- Keep the revocation certificate in `openpgp-revocs.d` somewhere safe and offline: it is what you publish if the key is stolen.
- Encryption hides content, not everything. The recipient's key ID sits outside the encrypted part, so anyone holding the file can see whom it is for (Bob's `gpg --decrypt` named Alice). `--throw-keyids` leaves it out if that matters.

Leaving out the key ID has a price. The recipient's gpg no longer knows which private key to use, so it has to try all of them. The manual calls the option a limited countermeasure against somebody studying who writes to whom ([gpg(1)](https://manpages.debian.org/trixie/gpg/gpg.1.en.html)). The file's size, its time and the account that wrote it are still there for anyone to see.

## Further consideration

1. Alice leaves the office. What happens to files encrypted only to her key, and how would you plan so the office can still read them?
2. Both labs used signatures to say "this key belongs to that name": a CA in one, a person's certification in the other. When would you prefer each?

## Reference

- [RFC 4880](https://www.rfc-editor.org/rfc/rfc4880.html): OpenPGP, encryption with a session key (§2.1), signatures over a hash (§2.2), packets (§4–5) (Concepts, Parts 3–4)
- [RFC 8032](https://www.rfc-editor.org/rfc/rfc8032.html) and [RFC 7748](https://www.rfc-editor.org/rfc/rfc7748.html): Ed25519 (an EdDSA scheme) and Curve25519 and their roughly 128-bit security level (Concepts, Part 3)
- [GnuPG manual, OpenPGP Key Management](https://www.gnupg.org/documentation/manuals/gnupg/OpenPGP-Key-Management.html): `--quick-gen-key` and its `default` arguments and expiry, `--passphrase ''` for an unprotected key, `--quick-lsign-key` and non-exportable signatures (Parts 1–2)
- [GnuPG manual, Operational GPG Commands](https://www.gnupg.org/documentation/manuals/gnupg/Operational-GPG-Commands.html): `--sign`, `--detach-sign`, `--encrypt`, `--decrypt`, `--verify`, `--list-keys`, `--list-secret-keys`, `--fingerprint`, `--export`, `--import`, `--show-keys`, `--list-packets` (Parts 1–4)
- [GnuPG manual, GPG Esoteric Options](https://www.gnupg.org/documentation/manuals/gnupg/GPG-Esoteric-Options.html) and [Option Index](https://www.gnupg.org/documentation/manuals/gnupg/Option-Index.html): `--armor`, `--batch`, `--output`, `--recipient`, `--throw-keyids` (Parts 1–4, Security lens)
- [The GNU Privacy Handbook](https://www.gnupg.org/gph/en/manual.html), "Importing a public key" and "Hybrid ciphers": checking a fingerprint with the owner before signing a key (Part 2), the session key (Concepts)
- [scp(1)](https://man.openbsd.org/scp): copying the key files (Parts 1–4)
- [Why I Wrote PGP](https://www.philzimmermann.com/EN/essays/WhyIWrotePGP.html), Philip R. Zimmermann, 1991, updated 1999: the postcard question and the Senate bill (Introduction)
- [A Short History of the GNU Privacy Guard](https://lists.gnupg.org/pipermail/gnupg-announce/2007q4/000268.html), Werner Koch, gnupg-announce, 2007: PGP, the OpenPGP working group, patents and the first GnuPG releases (Introduction)
- [RFC 9580](https://www.rfc-editor.org/rfc/rfc9580.html), OpenPGP, 2024: replaces RFC 4880; §3.3 key IDs, §5.13.1 the modification check and why files aren't always signed, §13.7 releasing content only after the check (Concepts, Parts 1 and 4)
- [RFC 4880, §2.3, §9.4 and §14](https://www.rfc-editor.org/rfc/rfc4880.html#section-14): compression, hash numbers, and why signing and encryption keys are separate (Parts 1 and 4)
- [What's new in GnuPG 2.1](https://www.gnupg.org/faq/whats-new-in-2.1.html): why Curve25519, and automatic revocation certificates (Concepts, Part 1)
- [The GNU Privacy Handbook, full text](https://www.gnupg.org/gph/en/manual.html): session keys, the web of trust, expiry, passphrases, subkeys (Concepts, Part 1)
- [gpg(1), Debian 13](https://manpages.debian.org/trixie/gpg/gpg.1.en.html): the effort the web of trust takes, local certifications, hiding recipients (Concepts, Part 2, Security lens)
- [The AIDE manual](https://aide.github.io/doc/): checking a downloaded archive and its signing key (Part 3)
