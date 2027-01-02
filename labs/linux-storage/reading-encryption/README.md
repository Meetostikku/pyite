# Encrypting disks: LUKS and dm-crypt

## Introduction

**What it is and the problem it solves.** A laptop is stolen from a car. A server's failed disk goes back to the vendor under warranty. An old drive is sold after ten years in a cupboard. In each case, someone you don't trust holds your disk with no operating system guarding it. File permissions mean nothing to them: they plug the disk into their own machine and read every sector.

**Encryption at rest** answers that. Everything written to the disk is encrypted on its way down and decrypted on its way up, so the disk itself holds only random-looking bytes. On Linux the standard way is **dm-crypt**, a device-mapper target in the kernel, managed with the `cryptsetup` tool and its on-disk format, **LUKS** (Linux Unified Key Setup).

The rest of this lesson follows one encrypted disk through its life: where it sits in the stack, what its header holds, how you create and open it, how it unlocks at boot, how you erase it, and what goes wrong.

**How LUKS was born.** Clemens Fruhwirth wrote his thesis at the Vienna University of Technology. He set out to store the settings of an encrypted partition on the disk itself. Writing the standard, he found that he couldn't say what to store without first deciding what a secure key setup is. His answer was a design he called Template Key Setup 1, and LUKS was its sample implementation. The first version came out in the summer of 2004, and version 1.0 in March 2005 ([New Methods in Hard Disk Encryption, chapters 5 and 6](https://clemens.endorphin.org/nmihde/nmihde-A4-ds.pdf)).

**The careful move to LUKS2.** Version 2.0.0 of cryptsetup introduced LUKS2 as an experimental feature, told people not to use it without a proper backup, and promised to keep supporting LUKS1 ([2.0.0 release notes](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.0/v2.0.0-ReleaseNotes)).

**Where this lesson fits.** It is a reading in the module on disks, file systems and mounts, after `storage-reading-raid`. The series `storage-protect` follows: `storage-protect-raid` builds a mirror, and `storage-protect-luks` runs what this lesson explains on one of `srv1`'s disks.

## Before you start

Read `storage-primer` first, for disks, partitions, file systems and mounts. `storage-disks-partitions` and `storage-lvm-volumes` help too: this lesson builds on partitions and on device-mapper, the part of the kernel that `storage-lvm-volumes` uses to turn a logical volume into a block device. You should know what a passphrase and a cipher are; no other cryptography is assumed.

This is a reading, not a lab. PYITE's lab containers share the kernel of the PYITE virtual machine (VM). Making an encrypted device needs that kernel's device-mapper and root access to it, and unlocking a disk at boot needs a boot of its own, which a container never has.

So the commands here are shown and explained, not run. You can try them on your own Debian, Ubuntu or Red Hat Enterprise Linux (RHEL) machine, ideally inside a throwaway virtual machine with a spare virtual disk. The step-through cards are drawn from the manual pages and the format specification, not from a run.

## Concepts for this lesson

- **Encryption at rest**: data stored on disk in encrypted form, readable only while the system is running and the device is unlocked.
- **dm-crypt**: the kernel's device-mapper target that encrypts a block device. It presents a new, decrypted block device under `/dev/mapper/` and encrypts every write to the device beneath it.
- **LUKS**: the standard on-disk format for dm-crypt. A **header** at the start of the device stores the settings and the encrypted keys, so you don't have to remember them. LUKS2 is the current version, LUKS1 the older one.
- **Volume key**: the one random key that actually encrypts the data. You never type it.
- **Keyslot**: a place in the header that holds a copy of the volume key, encrypted with one passphrase, key file or hardware token.
- **Key derivation function (KDF)**: a deliberately slow calculation that turns a passphrase into a key, so that guessing passphrases is expensive.
- **`/etc/crypttab`**: the file that lists encrypted devices to unlock at boot, like `/etc/fstab` does for mounts.

## What encryption at rest protects, and what it doesn't

**The plain idea.** Disk encryption is a safe for data that is lying still. While the safe is locked, the contents are useless to a thief. Once you open it to work, anyone standing next to you can see inside. The Arch Wiki's data-at-rest article puts it simply: the files only become readable "while the system is running and unlocked by a trusted user".

**What it stops.** The Arch Wiki lists the cases it is for: a computer or disk left where untrusted people can reach it while you are away, lost or stolen (laptops and external drives), in the repair shop, or discarded at the end of its life. In each case the attacker gets the disk while it is locked, so they see only **ciphertext**, the data in its encrypted form.

Encrypting the root file system as well stops them reading the names of installed programs, the user accounts and the logs in `/var/log`, and makes it harder to plant a keylogger (a program that records what you type) on a machine they can touch while you are away.

**What it doesn't stop.** The same article warns that you are still exposed to:

- an attacker who breaks into the system over the network while it is running and the disks are unlocked: to them the files look like any other files;
- someone with physical access to the running machine, even behind a screen locker, or very shortly after it ran, who can attempt a cold boot attack that reads the keys out of memory;
- being forced to hand over the passphrase;
- someone simply wiping the disk. Encryption gives you no backup.

This is why the article calls encryption at rest "an adjunct" to the system's other defenses, not a replacement for them. File permissions, firewalls and updates still guard the running system. Encryption guards the powered-off disk.

It helps to ask what the attacker can do with the disk, and when. Clemens Fruhwirth, who created LUKS, sorted the cases this way in his 2005 thesis ([New Methods in Hard Disk Encryption, §4.7](https://clemens.endorphin.org/nmihde/nmihde-A4-ds.pdf)):

- **Cold read**: they have the disk while it isn't in use, for example after a theft.
- **Hot read**: they can read the stored data while the system is using it, like an unreliable operator of a storage server.
- **Hot write**: they can also change it.

Keeping the contents secret is enough against the first. Against the last, you would also need to notice that something had been changed, and that is a different promise. The section on the LUKS header shows why ordinary disk encryption doesn't make it.

The analogy stops at one point. A safe has one key. A LUKS device can have several passphrases, a key file and a hardware token, each able to open it, and you can add and remove them without touching the data. That is the header's job, two sections below.

```mermaid
flowchart TD
  D["disk holds ciphertext only"] --> Q{"device unlocked?"}
  Q -->|"no: powered off, stolen, discarded"| S["thief reads random bytes"]
  Q -->|"yes: running and open"| U["/dev/mapper device is plaintext"]
  U --> P["file permissions and the rest<br/>of the system must protect it"]
```

```quiz
question: "A web server's root disk is encrypted with LUKS. An attacker exploits the web application and gets a shell on the running server. What does the encryption do for you?"
choices:
  - text: "Nothing for files the shell's user can already read: the disk is unlocked and the kernel decrypts for every process"
    correct: true
    why: "While the device is open, dm-crypt decrypts every read for whoever is allowed to read the file. Encryption at rest protects the disk when it is locked."
  - text: "It hides the files, because the attacker doesn't know the passphrase"
    why: "The passphrase was needed once, to open the device at boot. After that, reads are decrypted for any process the file permissions allow."
  - text: "It stops the attacker writing to the disk"
    why: "dm-crypt encrypts writes too, but it encrypts them for the attacker as for anyone else. Permissions decide who may write."
```

## Where dm-crypt sits in the stack

**The plain idea.** Device-mapper builds a new block device out of another one, as you saw with the Logical Volume Manager (LVM) in `storage-lvm-volumes`. dm-crypt is one kind of device-mapper device: the new device looks like an ordinary disk, but every sector you write to it is encrypted before it reaches the disk underneath, and every sector you read is decrypted. The kernel documentation describes it as encryption done below the layers that use the device, so those layers don't need to know about it.

Linux didn't start there. Earlier projects attached encryption to the loopback driver, the part of the kernel that makes a file look like a disk, and that driver came with many unsolved problems ([New Methods in Hard Disk Encryption, preface](https://clemens.endorphin.org/nmihde/nmihde-A4-ds.pdf)). The fold below tells how dm-crypt took over.

<details class="deeper"><summary>Going deeper: from the loopback driver to dm-crypt</summary>

**From the loopback driver to dm-crypt.** Among the earlier projects were cryptoloop and loop-AES. Fruhwirth had brought cryptoloop into Linux 2.6 himself, and he wrote that the loopback driver came with many unsolved problems. Half a year later Jana Saout (named Christophe Saout in the thesis) presented dm-crypt, built on device-mapper, which was new at the time. Fruhwirth judged it superior and moved his own work over to it ([New Methods in Hard Disk Encryption, preface](https://clemens.endorphin.org/nmihde/nmihde-A4-ds.pdf)).

</details>

Encrypting at this level has a gain and a cost. The gain is that everything above it is covered without being changed. The cost is that dm-crypt sees only numbered sectors. It can't tell one user's file from another's, so it can't treat them differently. The comparison with file-level encryption near the end of this lesson follows from that.

That is the whole trick: a file system, a swap area or an LVM physical volume on `/dev/mapper/cryptlvm` has no idea it is encrypted. Because dm-crypt is just one more layer, you can put it at different heights in the stack. The common choices, from the Arch Wiki's "Encrypting an entire system", are:

- **LUKS on a partition**: one partition holds LUKS, the file system goes inside. Simple, but the space to encrypt is fixed in advance.
- **LVM on LUKS**: one large LUKS partition, and LVM builds its volumes inside it.
- **LUKS on LVM**: LVM first, then a separate LUKS container on each logical volume that needs one.

The cryptsetup Frequently Asked Questions (FAQ) adds RAID (a redundant array of independent disks, `storage-reading-raid`): put encryption on top of the RAID device, not under each disk.

The card below mentions the initramfs, the small temporary system that runs early in the boot. The section on unlocking at boot explains it.

```show
title: Building LVM on LUKS, layer by layer
text: The Arch Wiki's LVM-on-LUKS example, built one layer at a time. Watch what is left when the container is closed.
simplifies: "The Arch Wiki example's names and sizes. The firmware partition, the LVM commands' output and the file system creation are left out."
scene:
  type: tree
  layout: outline
  from: "Arch Wiki, dm-crypt/Encrypting an entire system, LVM on LUKS example"
  nodes:
    - {id: srv, label: "the server's two disks"}
    - {id: sda, parent: srv, label: /dev/sda}
    - {id: sda1, parent: sda, label: "sda1: LUKS2 container", hidden: true}
    - {id: map, parent: sda1, label: /dev/mapper/cryptlvm, hidden: true}
    - {id: vg, parent: map, label: "VG MyVolGroup (one PV)", hidden: true}
    - {id: lvswap, parent: vg, label: "LV swap, 4G", hidden: true}
    - {id: lvroot, parent: vg, label: "LV root, 32G: ext4 /", hidden: true}
    - {id: lvhome, parent: vg, label: "LV home: ext4 /home", hidden: true}
    - {id: sdb, parent: srv, label: /dev/sdb}
    - {id: sdb1, parent: sdb, label: "sdb1: /boot", hidden: true}
simulate:
  - caption: "cryptsetup luksFormat /dev/sda1 writes a LUKS2 header at the start of the partition. Old data behind it is not wiped, but everything written through the container from now on is ciphertext."
    add: [sda1]
    mark: {sda1: {text: ciphertext, tone: info}}
  - caption: "cryptsetup open /dev/sda1 cryptlvm asks for the passphrase and creates /dev/mapper/cryptlvm: the decrypted view of the same sectors."
    add: [map]
    mark: {map: {text: plaintext view, tone: ok}}
  - caption: "LVM treats the mapper device like any disk: pvcreate and vgcreate make it the one physical volume (PV) of the volume group (VG) MyVolGroup."
    add: [vg]
  - caption: "Three logical volumes (LVs) for swap, / and /home. All three are encrypted by the one layer below them, unlocked by one passphrase."
    add: [lvswap, lvroot, lvhome]
    mark: {lvswap: {text: encrypted, tone: ok}, lvroot: {text: encrypted, tone: ok}, lvhome: {text: encrypted, tone: ok}}
  - caption: "/boot stays outside, on sdb1. The boot loader must read the kernel and the initramfs before anything can be unlocked."
    add: [sdb1]
    mark: {sdb1: {text: not encrypted, tone: warn}}
  - caption: "Closed again, the LVM layers vanish: a thief sees sda1 as a LUKS header and random bytes, with no volume layout, and a readable /boot."
    del: [map, vg, lvswap, lvroot, lvhome]
    mark: {sda1: {text: "locked: layout hidden", tone: ok}}
```

Which order is right depends on what you need. The Arch Wiki compares them:

| | LVM on LUKS | LUKS on LVM |
|---|---|---|
| Passphrases at boot | one unlocks every volume | one per encrypted volume, each unlocked separately |
| Volume layout while locked | hidden | visible |
| Mix encrypted and plain volumes | no | easy |
| Volumes across several disks | each physical volume needs its own LUKS container | LVM spans the disks as usual |
| Changing volumes | ordinary LVM | the encryption mappings change too |
| Hibernation (suspend to disk) | the Wiki calls it the easiest setup | not listed as an advantage |

For most single-disk servers and laptops, LVM on LUKS is the simple choice: one passphrase, nothing about the layout visible. The cryptsetup FAQ is blunter: add LVM only if you have a really good reason, because every extra layer makes recovery harder.

<details class="deeper"><summary>Going deeper: the dm-crypt table under the mapper device</summary>

Like every device-mapper device, a dm-crypt device is defined by a table line. The kernel's dm-crypt documentation gives its format as `<cipher> <key> <iv_offset> <device path> <offset> [<#opt_params> <opt_params>]`, after the usual start and length, and this example of making one by hand:

```text
dmsetup create crypt1 --table "0 `blockdev --getsz $1` crypt aes-cbc-essiv:sha256 babebabebabebabebabebabebabebabe 0 $1 0"
```

- `0` and `` `blockdev --getsz $1` ``: the new device's first sector and its length, the whole of device `$1`.
- `crypt`: the dm-crypt target.
- `aes-cbc-essiv:sha256`: the cipher, its chaining mode and how each sector's initialization vector (IV) is made.
- `babebabe…`: the key itself, in hexadecimal. This is why nobody writes tables by hand: the key would sit in your shell history.
- `0`, `$1`, `0`: the IV offset, the device holding the ciphertext, and the sector where the ciphertext starts.

The same page says LUKS is now the preferred way to set up dm-crypt, and its third example is simply `cryptsetup luksFormat $1` and `cryptsetup luksOpen $1 crypt1`. cryptsetup reads the cipher and the volume key from the LUKS header and writes this table for you. An optional `allow_discards` passes discard (TRIM) requests through to the disk; it is off by default, and the page warns that it can reveal which blocks are in use.

</details>

<details class="deeper"><summary>Going deeper: why discards are off unless you ask for them</summary>

A solid-state drive has to erase its cells in large blocks before it can write to them again. It works better if the file system tells it which sectors are no longer needed. That message is a discard, or TRIM. It sounds harmless, and on an unencrypted disk it is ordinary housekeeping.

On an encrypted disk it gives something away. Without discards, a disk that was filled with random data beforehand looks the same everywhere: nobody can tell a full one from an empty one. Discarded sectors often read back as zeros, so they stand out from the ciphertext around them. In 2011 Milan Broz, one of cryptsetup's authors, published pictures of such a disk. Without any key, you could see how full it was and even guess the type of file system ([TRIM and dm-crypt](https://asalor.blogspot.com/2011/08/trim-dm-crypt-problems.html)).

The file contents stay secret either way. So this is a choice between helping the drive and hiding how much you store. Broz's advice is to leave discards off if unused space must stay hidden, and he warns that you can't take it back: sectors already discarded stay visible after you turn the option off.

</details>

```quiz
question: "A server has three disks in one volume group, and the team wants /srv/data encrypted but the scratch volume left plain for speed. Which order fits, and why?"
choices:
  - text: "LUKS on LVM: LVM spans the disks as usual, and only the logical volume for /srv/data gets a LUKS container"
    correct: true
    why: "Encrypting individual logical volumes makes mixing encrypted and plain volumes easy, at the cost of one unlock per encrypted volume."
  - text: "LVM on LUKS: one passphrase covers everything"
    why: "With LVM on LUKS, everything in the volume group is inside the encryption, so the scratch volume can't stay plain, and each of the three disks would need its own LUKS container."
  - text: "Neither: dm-crypt can't be used with LVM"
    why: "dm-crypt is a device-mapper target like LVM's own volumes, so it stacks above or below LVM."
```

## The LUKS header: one volume key, many keyslots

**The plain idea.** The data is not encrypted with your passphrase. When you create a LUKS device, cryptsetup picks a random **volume key**, and everything written to the data area is encrypted with it. Your passphrase only unlocks a small, encrypted copy of that volume key, stored in a **keyslot** in the header. A second passphrase is simply a second keyslot holding another copy of the same volume key, locked with a different passphrase.

Think of a building where one master key opens the vault, and the master key sits in a row of small lockboxes at the door. Each person has the code to their own lockbox. Giving a new colleague access means adding a lockbox; firing someone means destroying theirs. The vault's lock never changes. Where the analogy stops: a stolen copy of the master key itself (the volume key) can't be revoked by destroying lockboxes. Only re-encrypting the whole data area with a new volume key helps then.

This explains three behaviors that surprise people:

1. **Changing a passphrase is instant.** The cryptsetup FAQ is explicit: the passphrase "is not used in deriving the volume key". Only one keyslot is rewritten; the data area is untouched.
2. **Formatting again destroys everything.** `luksFormat` on an existing container makes a new random volume key, even with the same passphrase and settings, so the old data can never be read again.
3. **A cloned disk shares its volume key.** The FAQ warns that copying a LUKS image to many machines gives them all the same volume key, whatever passphrases you set on each.

**Why it is built this way.** Fruhwirth's 2004 paper starts from a small, familiar accident: someone stands behind you while you type your passphrase. If the passphrase itself encrypted the disk, the only cure would be to encrypt the whole disk again. With a random key in between, you lock that key with a new passphrase and destroy the old copy ([Fruhwirth, 2004, §2](https://clemens.endorphin.org/TKS1-draft.pdf)).

**Why there is a header at all.** Before LUKS, an encrypted partition carried no label. You had to give the same key size, hash and other options every time, and one different setting produced a different key and an unreadable disk. Distributions also shipped tools that were incompatible with each other, so a partition made on one might not open on another ([New Methods in Hard Disk Encryption, chapter 6](https://clemens.endorphin.org/nmihde/nmihde-A4-ds.pdf)).

LUKS stores those settings on the disk itself.

The label has a price. dm-crypt can still run without one, in what cryptsetup calls plain mode, and there one damaged sector costs you exactly one sector. With LUKS, damage to the header can cost you everything, and anyone can see that the disk is encrypted. The cryptsetup FAQ still tells most people to use LUKS, because it protects them from many common mistakes ([FAQ 2.4](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)).

**How a keyslot is opened.** The LUKS2 on-disk format specification, section 4.3, gives the steps:

1. Your passphrase and the keyslot's **salt** (random bytes stored in the header) go through the keyslot's key derivation function.
2. The result decrypts the keyslot's binary area.
3. The decrypted content is merged by the **anti-forensic splitter**, which had spread the key over many times its size so that destroying a small part of the area destroys the key.
4. A digest of the candidate key is compared with the digest in the header. If they match, this is the volume key; if not, the passphrase is rejected.

Step 3 looks odd until you know what it is for. Changing a passphrase is only safe if the old keyslot is really gone, and disks don't promise that. A key is small: the LUKS1 specification speaks of 16 or 32 bytes. When a hard disk notices that a sector is wearing out, it quietly moves the data elsewhere, and the old sector can no longer be reached or overwritten.

An old copy of the key could sit there for good. So LUKS blows the key up to many times its size, in such a way that all of it is needed to get the key back. Then it is enough to destroy any small part ([LUKS1 specification, Introduction](https://cdn.kernel.org/pub/linux/utils/cryptsetup/LUKS_docs/on-disk-format.pdf)).

<details class="deeper"><summary>Going deeper: how the anti-forensic splitter works, and what it assumes</summary>

Imagine writing a secret as a sum of many numbers. All of them but the last are random, and the last is chosen so that the total comes out right. Lose any one number and the total tells you nothing. The splitter does this with pieces as long as the key, called stripes, combining them bit by bit. Between stripes it runs a hash, so that one wrong bit in any stripe but the last spoils the whole result.

How many stripes are enough? The paper asks for a set so large that all of it surviving is as unlikely as guessing the key. If an overwrite destroys one bit in a hundred, about 69 stripes will do. If it destroys only one bit in ten thousand, you need about 6,931 ([Fruhwirth, 2004, §3](https://clemens.endorphin.org/TKS1-draft.pdf)). LUKS uses 4,000. The LUKS1 specification lists that number and refers to Fruhwirth's paper for the rationale; the paper's table stops at one bit in ten thousand, so the lesson can't say why 4,000 was chosen.

The assumption is that an overwrite reaches at least a small part of the old copy. That fits a hard disk with a few remapped sectors. It fails on a drive that writes every change somewhere new and leaves the whole old copy behind, which the section on erasing comes back to.

</details>

**The key derivation function.** A passphrase has far less randomness than a key, so the KDF makes each guess cost time and, in LUKS2, memory. LUKS1 uses PBKDF2 (Password-Based Key Derivation Function 2). LUKS2 also offers Argon2i and Argon2id.

The FAQ explains why: graphics cards can try PBKDF2 guesses very fast because it needs almost no memory, while Argon2 slows down hugely when given less memory than it asks for. The Arch Wiki notes that Argon2 uses by default up to 1 gibibyte (GiB) per device being unlocked, which can fail on machines with little memory.

Two ideas are at work here, and they stop different attacks. The salt stops preparation. Without it, an attacker could work out the keys for a whole dictionary once and try the results on every disk they ever meet. With a random salt per keyslot, that table would have to be built again for each one. The repeated calculation stops haste: each guess costs the attacker what it costs you ([FAQ 5.8 and 5.10](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)).

You pay that cost once per boot, and the attacker pays it for every guess. Why not wait a minute, then? The FAQ's answer is about people, not mathematics: if unlocking takes two minutes, most people won't bother and use less secure storage ([FAQ 5.10](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). By default, cryptsetup aims at one second for LUKS1 and two for LUKS2 ([FAQ 3.4](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). None of this rescues a passphrase that is among the first guesses.

Memory became the third idea because time alone stopped being fair. PBKDF2 runs well on the many small processors of a graphics card, so an attacker with one gets far more guesses per second than your server does. A public contest, the Password Hashing Competition, was held to find something better, and it chose Argon2 ([Password Hashing Competition](https://www.password-hashing.net/)).

<details class="deeper"><summary>Going deeper: which Argon2, and how much memory</summary>

**The contest that chose Argon2.** A group of cryptographers ran the Password Hashing Competition from 2013 to 2015. It drew 24 candidates and chose Argon2, by Alex Biryukov, Daniel Dinu and Dmitry Khovratovich of the University of Luxembourg ([Password Hashing Competition](https://www.password-hashing.net/)).

Argon2 comes in variants that differ in how they choose the next piece of memory to read. Argon2i chooses without looking at the password, so somebody watching the timing learns nothing. Argon2d lets the data decide, which makes it harder to run with less memory. Argon2id does the first for half of its first pass and the second after that, to get both kinds of protection. Request for Comments (RFC) 9106 makes it the one variant every implementation must have ([RFC 9106 §1](https://www.rfc-editor.org/rfc/rfc9106.html#section-1)).

cryptsetup followed. LUKS2 began with Argon2i, and version 2.4.0 changed the default to Argon2id because the RFC's draft had made it the primary one. The release notes add that older containers don't need changing ([2.4.0 release notes](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.4/v2.4.0-ReleaseNotes)).

On memory the two disagree. The RFC suggests 6 GiB for unlocking a disk. The FAQ calls that "a bit insane", since many small Linux machines don't have so much, so cryptsetup settles around 1 GiB on a current computer and less where it must ([FAQ 10.5](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). The same number protects you and limits you: a slot made on a large server may be impossible to open on a small one.

</details>

**The defaults.** The `cryptsetup-luksFormat(8)` manual says the default format is LUKS2 and that the other defaults are set when cryptsetup is built: `cryptsetup --help` prints them for your machine. The FAQ says `aes-xts-plain64` has been the LUKS default since cryptsetup 1.6.0. The name stands for the Advanced Encryption Standard (AES) in XTS mode, short for XEX-based tweaked-codebook mode with ciphertext stealing, a mode designed for disk sectors.

The Arch Wiki lists the cryptsetup 2.4.0 defaults as LUKS2, `aes-xts-plain64`, SHA-256 (a Secure Hash Algorithm) and Argon2id. The FAQ gives LUKS2 a maximum of 32 keyslots by default; LUKS1 has 8.

**Why a special mode for disks?** A cipher like AES scrambles 16 bytes at a time. Used naively, it would turn equal blocks into equal ciphertext, and patterns would show through. So the position on the disk is mixed in, and the same data stored in two places looks different in each.

A disk adds a constraint of its own. A sector of 512 bytes must stay 512 bytes, or nothing above it would line up any more. XTS was designed for exactly this kind of storage.

The same constraint explains what XTS leaves out. To prove that a sector wasn't altered, you have to store a check value beside it, and there is no room. The P1619 task group of the Institute of Electrical and Electronics Engineers (IEEE) that designed XTS chose encryption without data expansion, so it gives no authentication ([NIST Special Publication (SP) 800-38E, §3](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-38e.pdf)).

Someone who can write to your locked disk can't read it. They can turn parts of it into garbage, though, and dm-crypt will hand you that garbage without an error.

<details class="deeper"><summary>Going deeper: from CBC to XTS</summary>

The older default was cipher block chaining (CBC), where each block is mixed with the encrypted block before it. The first block of a sector has nothing before it, so it needs a starting value, the initialization vector. The obvious choice was the sector number, and that was the mistake. Everyone can work out a sector number. Somebody could prepare a file so that its sectors begin with matching ciphertext, get you to store it, and later recognize it on your disk without the key ([FAQ 5.14](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)).

Jari Ruusu, the author of loop-AES, demonstrated this watermarking attack in early 2004. Fruhwirth admits that he didn't take it seriously at first. He then designed a fix, which went into Linux 2.6.10: encrypt the sector number with a key derived from the disk's own key, so that outsiders can't predict it ([New Methods in Hard Disk Encryption, preface and §4.1.2](https://clemens.endorphin.org/nmihde/nmihde-A4-ds.pdf)). It is called the Encrypted Salt-Sector Initialization Vector, the "essiv" at the end of the cipher name in the table example above.

CBC had another weakness: flip a bit in one encrypted block, and the same bit flips in the next block's plaintext. XTS came from a different design. It became IEEE standard 1619-2007, and the National Institute of Standards and Technology (NIST) published its approval in January 2010. NIST notes that it resists such manipulation better than the other modes it had approved for secrecy alone, though it doesn't prevent it. cryptsetup made it the LUKS default in version 1.6.0 ([1.6.0 release notes](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v1.6/v1.6.0-ReleaseNotes)).

</details>

```show
title: Four changes to the keyslots, one volume key
text: "Step through a LUKS2 header's life: passphrases come and go, and the data area is never rewritten."
simplifies: "Passphrases are named A and B instead of shown. Keyslot contents, salts and KDF costs are left out; slots are numbered from 0, as cryptsetup numbers them."
scene:
  type: table
  from: "cryptsetup(8), cryptsetup FAQ 1.2, LUKS2 on-disk format spec §4.2–4.4, systemd-cryptenroll(1)"
tables:
  "header: keyslots":
    columns: [slot, holds, unlocked by]
    rows: []
  "data area":
    columns: [item, state]
    rows:
      - [volume key, not yet made]
      - [data sectors, empty]
simulate:
  - caption: "luksFormat makes a random volume key and stores one encrypted copy in keyslot 0, locked with passphrase A. The data sectors are not touched yet; what is written to them from now on is encrypted with that key."
    tables:
      "header: keyslots": {set: [["0", volume key copy, passphrase A]]}
      "data area": {set: [[volume key, "made at random, kept secret"], [data sectors, new writes encrypted with it]]}
    mark: {"header: keyslots": {"0": ok}}
  - caption: "luksAddKey asks for an existing passphrase first (A), recovers the volume key, and stores a second copy in keyslot 1, locked with passphrase B for a colleague."
    tables: {"header: keyslots": {set: [["1", volume key copy, passphrase B]]}}
    mark: {"header: keyslots": {"1": ok}, "data area": {volume key: {state: muted}}}
  - caption: "systemd-cryptenroll --recovery-key adds keyslot 2 with a long key generated on the machine, to keep somewhere safe offline."
    tables: {"header: keyslots": {set: [["2", volume key copy, recovery key]]}}
    mark: {"header: keyslots": {"2": ok}}
  - caption: "The colleague leaves. luksKillSlot 1 wipes keyslot 1; it needs another valid passphrase, so A authorizes it. Passphrase B now opens nothing."
    tables: {"header: keyslots": {del: ["1"]}}
  - caption: "In the end, A and the recovery key still open the device, B doesn't, and no data sector was rewritten: the volume key is the one luksFormat made."
    mark: {"data area": {volume key: ok, data sectors: ok}}
```

**Why a second version of LUKS?** LUKS1 kept its settings in a small table of fixed fields, with room for eight keyslots and one derivation function. The LUKS2 specification's design goals include configurable memory-hard key derivation and room for metadata for external tools, which a fixed table of fields doesn't offer. LUKS1 also kept only one copy, and the specification calls it a common issue that a partitioning tool which doesn't recognize LUKS corrupts the metadata ([LUKS2 specification, §1.1](https://gitlab.com/cryptsetup/LUKS2-docs)).

LUKS2 answers both. Its settings are text that can grow new entries without a new format, they are stored twice, and a damaged copy is repaired from the good one. The start of the header still looks enough like LUKS1 that older tools recognize the partition.

<details class="deeper"><summary>Going deeper: what the LUKS2 header looks like on disk</summary>

The LUKS2 specification describes three areas at the start of the device: a binary header (one 4096-byte sector, which tools like `blkid` read to recognize LUKS), an area of metadata in JSON (JavaScript Object Notation), and the keyslot area holding the encrypted key material. The binary header and the JSON area are stored twice, a primary and a secondary copy, so the header can recover from random corruption. The keyslot area is stored only once, on purpose: a second copy would be a second place an old passphrase could survive. The FAQ gives 16 megabytes as the default LUKS2 header size.

The JSON area has five objects: `keyslots`, `digests` (which check that a recovered key is correct), `segments` (where the encrypted data starts and how it is encrypted), `tokens` (how to get a passphrase, for example from a hardware device) and `config`. The specification also says that its checksums catch random corruption only: someone with the disk can still change or replace the header, which can deny you access.

Version 2.0.0 of cryptsetup, which introduced LUKS2, also brought an experimental answer to the missing check value. LUKS2 can put a second device-mapper layer underneath, which keeps extra bytes for every sector, and use them to detect changes. The release notes are open about the cost: less usable space, and every write done twice because of a journal. They also name a gap that remains. An attacker can put back an older copy of the disk, and nothing will notice ([2.0.0 release notes](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.0/v2.0.0-ReleaseNotes)).

</details>

```quiz
question: "A laptop's passphrase was seen by a shoulder-surfer. You change it with cryptsetup, which takes a second. A colleague says the data is still at risk. When are they right?"
choices:
  - text: "If the shoulder-surfer could also have copied the disk or a header backup while the old passphrase was in it"
    correct: true
    why: "An old header copy still has the old keyslot, which yields the same volume key. Changing a passphrase rewrites one keyslot on this disk, not on copies."
  - text: "Always, because the data is still encrypted with the old passphrase"
    why: "The data is encrypted with the random volume key, never with a passphrase, so changing the passphrase doesn't need to touch the data."
  - text: "Never: a new passphrase makes a new volume key"
    why: "Only luksFormat or a full re-encryption makes a new volume key. A passphrase change keeps it."
```

## Working with cryptsetup

Each command below acts on a block device that holds, or will hold, LUKS. You would run them as root on your own machine, on a spare disk or a virtual machine's extra disk: `luksFormat` destroys whatever the device held.

**Create the container.**

```text
cryptsetup luksFormat /dev/sda1
```

- `luksFormat`: writes a new LUKS header and sets the first passphrase, in keyslot 0. The manual notes it does not wipe the old data area, and warns that running it on an existing container makes all its old data "permanently irretrievable" without a header backup.
- `/dev/sda1`: the device to encrypt. It must not be mounted or in use.

Options such as `--type luks2`, `--cipher`, `--key-size`, `--pbkdf argon2id` and `--label` override the built-in defaults; most people should leave them alone.

That the old data area isn't wiped is easy to overlook. If the disk held plain files yesterday, most of them are still there today, readable until something new is written on top. The header only changes what happens from now on. For a disk that once held anything sensitive, the FAQ says to overwrite it first ([FAQ 5.3](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)).

Filling the opened device with zeros does this neatly, since dm-crypt turns them into random-looking bytes on the way down. It also hides how much of the disk you use.

**Open and close it.**

```text
cryptsetup open /dev/sda1 cryptlvm
cryptsetup close cryptlvm
```

- `open`: asks for a passphrase, recovers the volume key and creates the dm-crypt mapping. The manual's full form is `open --type luks <device> <name>`; the kernel documentation's example uses the older spelling, `luksOpen`.
- `/dev/sda1`: the LUKS device.
- `cryptlvm`: the name you choose. The decrypted device appears as `/dev/mapper/cryptlvm`, and you format or mount that, never `/dev/sda1`.
- `close cryptlvm`: removes the mapping and, in the manual's words, "wipes the key from kernel memory". Unmount first.

**Read the header.**

```text
cryptsetup luksDump /dev/sda1
```

- `luksDump`: prints the header's information; by default that is the keyslots, not any secret. With `--dump-json-metadata` (LUKS2 only), it prints the JSON metadata itself.

The Arch Wiki shows one keyslot from a LUKS2 dump, the part that matters most:

```text
Keyslots:
...
6: luks2
      Key:      512 bits
      Priority: normal
```

- `6:` is the keyslot number, and `luks2` its type.
- `Key: 512 bits` is the size of the key this slot stores, the volume key.
- `Priority: normal` means cryptsetup tries this slot in the usual order. The specification also allows a high priority and an "ignore" priority, for a recovery slot that should be used only when you name it.

The LUKS2 specification prints the JSON behind such a dump. Here is its first keyslot, trimmed:

```text
"0": {
  "type": "luks2",
  "key_size": 32,
  "af": { "type": "luks1", "stripes": 4000, "hash": "sha256" },
  "area": { "type": "raw", "encryption": "aes-xts-plain64",
            "key_size": 32, "offset": "32768", "size": "131072" },
  "kdf": { "type": "argon2i", "time": 4, "memory": 235980, "cpus": 2,
           "salt": "z6vz4xK7cjan92rDA5JF8O6Jk2HouV0O8DMB6GlztVk=" }
}
```

- `key_size: 32`: the stored key is 32 bytes, 256 bits.
- `af`: the anti-forensic splitter; `stripes: 4000` is the only value the specification supports.
- `area`: where the encrypted key material sits: 131072 bytes starting at byte 32768, itself encrypted with `aes-xts-plain64`.
- `kdf`: Argon2i with a time cost of 4, a memory cost of 235980 kilobytes and 2 threads, plus the salt. The specification warns that a keyslot can't be unlocked on a machine that can't provide that memory.

**Add and remove passphrases.**

```text
cryptsetup luksAddKey /dev/sda1
cryptsetup luksKillSlot /dev/sda1 1
```

- `luksAddKey /dev/sda1`: asks for any existing passphrase, then a new one, and stores it in the next free keyslot. `-S 6` (`--key-slot`) picks the slot; a key file name after the device adds a key file instead of a typed passphrase.
- `luksKillSlot /dev/sda1 1`: wipes keyslot 1. It asks for another valid passphrase, which makes it the tool for a passphrase you no longer know. `luksRemoveKey` instead removes the slot matching the passphrase you type.

The Arch Wiki warns that both can delete the last working keyslot, with no confirmation. Before removing one, check which slot your remaining passphrase opens: `cryptsetup --test-passphrase -v open /dev/sda1` reports the slot it unlocked.

**Back up the header.**

```text
cryptsetup luksHeaderBackup /dev/sda1 --header-backup-file /mnt/backup/sda1-header.img
```

- `luksHeaderBackup`: "Stores a binary backup of the LUKS header and keyslot area", in the manual's words.
- `--header-backup-file`: the file to write. Put it on a different disk.

Why it matters: the manual says that if the header is damaged, "all data is permanently lost unless you have a header backup". `luksHeaderRestore` with the same option writes it back. Treat the file like a key: it still contains every keyslot that existed when you made it, so the Arch Wiki advises encrypting it, for example with GNU Privacy Guard (GPG) as in `hardening-crypto-gpg`, and revoking a compromised passphrase on every copy.

```quiz
question: "You must remove a departed admin's passphrase from a server's LUKS disk, and nobody knows it. How do you do it safely?"
choices:
  - text: "Take a header backup, find the slot your own passphrase opens with --test-passphrase -v, then luksKillSlot the other slot"
    correct: true
    why: "luksKillSlot works by slot number and only needs a passphrase that still works. Checking your own slot first keeps you from wiping it."
  - text: "Run luksRemoveKey and press Enter at the prompt"
    why: "luksRemoveKey deletes the slot matching the passphrase you type, so it can't remove one nobody knows."
  - text: "Run luksFormat again with your passphrase"
    why: "That makes a new volume key, and every byte of data on the disk becomes unreadable."
```

## Unlocking at boot

**The plain idea.** At boot, something has to ask for the passphrase before the root file system can be mounted. That happens inside the initial random access memory (RAM) file system (initramfs), the small temporary system that `systemd-reading-boot` describes. A list in `/etc/crypttab` says which devices to unlock and how. `/boot` holding the kernel and initramfs stays unencrypted, as the stack card showed, so the boot loader can read it.

**`/etc/crypttab`.** Each line has up to four fields separated by spaces, as `crypttab(5)` defines them. The manual's first example line is:

```text
luks       UUID=2505567a-9e27-4efe-a4d5-15ad146c258b
```

| Field | Here | Meaning |
|---|---|---|
| volume name | `luks` | the name of the decrypted device: `/dev/mapper/luks` |
| encrypted device | `UUID=2505567a-…` | the LUKS device, best named by its universally unique identifier (UUID), which doesn't change when disks are renumbered |
| key file | (empty) | empty, `none` or `-` means none: systemd looks for `/etc/cryptsetup-keys.d/luks.key`, and otherwise asks for a passphrase |
| options | (empty) | comma-separated, such as `luks`, `discard`, `nofail`, `tpm2-device=auto` |

Some options you'll meet: `nofail` lets the boot continue if this device fails to unlock (its mount needs `nofail` too); `noauto` leaves it locked until something asks for it; `discard` passes TRIM through, with the security cost the kernel documentation warns of; `x-initrd.attach` unlocks it inside the initramfs, which the manual recommends for the device holding the root file system.

**Who reads it.** `systemd-cryptsetup-generator(8)` turns each crypttab line into a `systemd-cryptsetup@.service` unit early at boot. That unit tries, in order: a key file from the third field, then one in `/etc/cryptsetup-keys.d/` or `/run/cryptsetup-keys.d/`, then a cached password, and last it asks you, through systemd's password agents, possibly several times. Kernel command-line options such as `rd.luks.uuid=` and `rd.luks.name=` can name devices instead; the generator's manual warns that when `/etc/crypttab` exists, only the UUIDs named on the command line are then activated.

```show
title: The root disk unlocks at boot
text: "One crypttab line, from the manual's example, turned into an unlocked device inside the initramfs."
simplifies: "The unit's full name, the password agent's own process and the timeouts are left out; the mount and switch to the real root are one message."
scene:
  type: ladder
  from: "crypttab(5), systemd-cryptsetup-generator(8), systemd-cryptsetup@.service(8), LUKS2 spec §4.3"
  parties: [{initrd: initramfs systemd}, {gen: cryptsetup-generator}, {unit: systemd-cryptsetup@}, {you: "you, at the console"}, {kernel: "kernel: dm-crypt"}]
simulate:
  - caption: "Early in the initramfs, systemd runs systemd-cryptsetup-generator, which reads the line luks UUID=2505567a-… from crypttab."
    send: [{from: initrd, to: gen, label: run generators}]
    mark: {gen: "reads /etc/crypttab"}
  - caption: "The generator writes a systemd-cryptsetup@ unit for volume luks, and systemd starts it."
    send: [{from: gen, to: unit, label: "unit for volume luks"}]
  - caption: "The line's third field is empty, and there is no /etc/cryptsetup-keys.d/luks.key, so the unit has no key file to try."
    mark: {unit: {text: no key file, tone: warn}}
  - caption: "So it asks for a passphrase through the password agent, and you type it at the console."
    send: [{from: unit, to: you, label: asks for the passphrase}, {from: you, to: unit, label: passphrase, at: 1}]
  - caption: "The passphrase goes through the keyslot's KDF and opens a keyslot; the digest matches, so the unit hands the volume key to dm-crypt."
    send: [{from: unit, to: kernel, label: "create mapping with volume key"}]
    mark: {unit: {text: keyslot opened, tone: ok}}
  - caption: "/dev/mapper/luks appears. The initramfs mounts the root file system from it and switches to it, as systemd-reading-boot describes."
    send: [{from: kernel, to: initrd, label: /dev/mapper/luks is ready}]
    mark: {initrd: {text: root mounted, tone: ok}}
```

**Unlocking without typing.** A server in a rack has nobody at the console, and a laptop owner may prefer a security key. `systemd-cryptenroll(1)` adds such unlock methods to a LUKS2 device as extra keyslots, with their details in the header's JSON tokens:

- `--tpm2-device=auto`: the Trusted Platform Module 2.0 (TPM2) chip on the motherboard holds the key and releases it only when the boot measurements in its platform configuration registers (PCRs), chosen with `--tpm2-pcrs=`, match. The disk then unlocks only in this machine, booted this way.
- `--fido2-device=auto`: a Fast IDentity Online 2 (FIDO2) security key that supports the "hmac-secret" extension must be plugged in and touched.
- `--recovery-key`: a long key generated on the machine, easy to type, meant as the fallback when the hardware is lost.
- `--wipe-slot=`: removes slots by number or by kind (`tpm2`, `fido2`, `empty`); the tool refuses to wipe every slot.

The matching crypttab option, such as `tpm2-device=auto` or `fido2-device=auto`, tells the boot to use it. The tool needs an existing way to unlock first, and works only with LUKS2.

All of these fit into the same header because a LUKS2 **token** doesn't unlock anything itself. It is a note that says where the passphrase for a certain keyslot can be found. cryptsetup doesn't have to understand each device: since version 2.4.0 it can load a small plugin for a token type it doesn't know, written by another project ([2.4.0 release notes](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.4/v2.4.0-ReleaseNotes)). The header can be read by anyone, though, so the specification says extensions should store sensitive attributes in encrypted form.

<details class="deeper"><summary>Going deeper: which PCRs to bind a TPM2 key to</summary>

Binding is a trade-off. The Arch Wiki's systemd-cryptenroll page uses `--tpm2-pcrs=7`, the Secure Boot state, as its example, and warns that it only protects you if Secure Boot is on, and that firmware certificate updates can change PCR 7 and lock you out until you use the recovery key.

It also warns that binding only to measurements taken before the operating system starts can let a rogue system that copies your partition's identifiers receive the key. This is why a recovery keyslot is part of every TPM2 setup.

</details>

```quiz
question: "After adding nofail to a data disk's crypttab line, the server still drops to an emergency shell when that disk is missing. Where would you look first?"
choices:
  - text: "The disk's line in /etc/fstab: its mount needs nofail too, or the missing mount still stops the boot"
    correct: true
    why: "crypttab(5) says nofail keeps the unlock from being a hard dependency, but a mount point on the device needs nofail as well."
  - text: "The LUKS header, which must be damaged"
    why: "A missing disk has no header to read at all. The question is whether the boot is allowed to go on without it."
  - text: "The TPM2 chip"
    why: "This line uses a passphrase or key file. TPM2 only matters with a tpm2-device option."
```

## Swap, /tmp and file-level encryption

**The plain idea.** Encrypting `/home` alone leaves gaps, because the system copies your data into other places on its own. The Arch Wiki names the usual three: swap, where the kernel moves memory pages out of RAM (`storage-disks-swap`); `/tmp`, where programs write temporary files; and `/var`, with logs and file indexes. A secret that was only ever in memory can end up in swap, on disk, in plain text.

This isn't a side issue in the history of disk encryption; it is where Fruhwirth's 2004 paper begins. It opens with operating systems that write to swap and temporary files whenever they like. Rather than fight that, he suggests encrypting the whole disk ([Fruhwirth, 2004, abstract](https://clemens.endorphin.org/TKS1-draft.pdf)). It is still the simplest answer: if everything is inside, you don't need to find every place a copy might land.

**Swap.** If you don't hibernate, swap needs no lasting key: crypttab can give it a fresh random key at every boot. The manual's example line is:

```text
swap       /dev/sda7       /dev/urandom       swap
```

- `swap`: the volume name, so the swap area is `/dev/mapper/swap`, which `/etc/fstab` then uses.
- `/dev/sda7`: the partition used for swap.
- `/dev/urandom`: the key file, read as a random key each boot and never stored.
- `swap`: run `mkswap` on the device at every boot, in plain dm-crypt mode. The manual warns this destroys the partition's contents each time.

Last boot's swap becomes unreadable at shutdown. There are two catches:

- Hibernation needs the swap to survive a reboot, which a throwaway key prevents, so the Arch Wiki points hibernating machines to swap inside LVM on LUKS.
- The device can't be named by a UUID, since the swap signature, UUID included, is re-created encrypted every boot; the FAQ and Arch Wiki use stable names such as `/dev/disk/by-id/…`, because `/dev/sda7` might be a different disk next boot.

The `tmp=` option does the same for a `/tmp` device; the Arch Wiki's other remedy is `/tmp` in memory.

**Block level against file level.** dm-crypt encrypts a whole device. **fscrypt**, built into ext4, the Flash-Friendly File System (F2FS), the Unsorted Block Image File System (UBIFS) and CephFS, encrypts chosen directories, each with its own key. The kernel's fscrypt documentation and the Arch Wiki compare them:

| | dm-crypt and LUKS | fscrypt |
|---|---|---|
| Encrypts | the whole block device | chosen directories' file contents and names |
| File sizes, permissions, times | hidden | visible |
| Different keys for different users | no: one volume key for the device | yes, per directory |
| Can hold swap | yes | no |
| Once unlocked | readable by any process the permissions allow | the same: fscrypt "does not hide the plaintext" from other users |

The fscrypt documentation itself says that anyone wanting a whole file system under one key "should consider using dm-crypt instead". The Arch Wiki adds that combining both covers each one's gap: full-disk encryption against a stolen machine, per-user keys so one user's key doesn't open another's files.

```quiz
question: "A laptop has LUKS on /home only. Its owner worries a stolen laptop still leaks secrets. Which leak is real?"
choices:
  - text: "Pages of a program's memory written to the unencrypted swap partition"
    correct: true
    why: "The kernel can swap out any idle memory page, including a decrypted document, to swap, which here lies outside the encryption."
  - text: "The files in /home, read straight off the disk"
    why: "/home is inside LUKS: the stolen disk holds only ciphertext there."
  - text: "None, as long as the laptop is powered off"
    why: "Powering off locks /home, but whatever reached the plain swap partition or /tmp stays on the disk in plain text."
```

## Erasing by destroying the keyslots

**The plain idea.** Overwriting a whole multi-terabyte disk takes hours. With LUKS you can destroy the few megabytes of keyslots instead: without them, nobody can recover the volume key, and the data area is random bytes forever. The cryptsetup manual says LUKS is "designed for fast and secure wiping by just overwriting the header and keyslot area". It is like burning every lockbox: the vault is still there, but no key to it exists.

```text
cryptsetup erase /dev/sda1
```

- `erase` (also `luksErase`): erases all keyslots, making the container, in the manual's words, "permanently inaccessible". The Arch Wiki warns it doesn't even ask for a passphrase.
- `/dev/sda1`: the LUKS device.

**Its limits.** The trick has three, and the FAQ spells them out:

- **Every header copy counts.** A header backup, or an image of the disk, still opens the data with any passphrase it held.
- **Solid-state drives (SSDs) may keep old copies.** An SSD's wear-leveling writes each change to a fresh place inside the drive and keeps the old one for an unknown time; shingled magnetic recording (SMR) and hybrid hard disks can delay writes too. So the overwritten keyslots, and old passphrases, may survive in the drive's spare area.
- **Physical destruction is the only certainty.** For a drive leaving your hands with sensitive data, the FAQ advises overwriting and destroying it.

Compare the SSD case with what the splitter was built for. It counts on losing a small part of each old keyslot. The FAQ gives an example of a 240 GB SSD with about 16 GB of spare area. A keyslot is far smaller than that, so a whole old copy can survive in there untouched, and spreading the key out no longer helps.

Someone who needs dependable erasure on such a drive can keep the LUKS header on a separate device, such as a conventional hard disk ([FAQ 5.19](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). Then the part that must be destroyed sits on a medium that overwrites in place, provided it isn't one of the SMR disks above.

The same section is reassuring about theft: on an SSD, an attacker would need an old passphrase and its old keyslot still in the drive's spare area.

```show
title: Retiring a drive by erasing its keyslots
text: "A server disk with two keyslots goes back to the vendor. One forgotten header backup decides whether the erase worked."
simplifies: "Passphrases are named instead of shown. The binary header, JSON area and digests are left out."
scene:
  type: table
  from: "cryptsetup(8) erase, cryptsetup FAQ 5.4, 5.7 and 5.19"
tables:
  "sda1 on the drive":
    columns: [slot, unlocked by]
    rows:
      - ["0", passphrase A]
      - ["2", recovery key]
  "old header backup":
    columns: [slot, unlocked by]
    rows:
      - ["0", passphrase A]
      - ["1", passphrase B]
      - ["2", recovery key]
simulate:
  - caption: "cryptsetup erase /dev/sda1 wipes both keyslots. The data area is untouched, but no keyslot on the drive can give the volume key."
    tables: {"sda1 on the drive": {del: ["0", "2"]}}
  - caption: "The salts went with the keyslots, and the FAQ calls rebuilding them a cryptographically strong cannot. The drive alone is now random bytes."
  - caption: "But last year's header backup still sits on a file server, with all three keyslots: any of its passphrases opens a copy of the drive's data."
    mark: {"old header backup": {"0": bad, "1": bad, "2": bad}}
  - caption: "If the drive is an SSD, the overwritten keyslots may also survive in its spare area, out of reach of any overwrite."
    mark: {"old header backup": {"0": muted, "1": muted, "2": muted}}
  - caption: "So the erase works only with every header copy destroyed too, and for an SSD with sensitive data, the FAQ's answer is physical destruction."
    tables: {"old header backup": {del: ["0", "1", "2"]}}
```

```quiz
question: "A team plans to retire 40 SSD-based laptops by running cryptsetup erase on each. What should they check before calling the data gone?"
choices:
  - text: "That no header backups or disk images of those laptops remain, and whether the data needs physical destruction because SSDs may keep old keyslots"
    correct: true
    why: "Any header copy reopens the data, and SSD wear-leveling can keep overwritten keyslots, so erase is only as good as those two answers."
  - text: "That each erase took several hours"
    why: "Erasing keyslots takes moments; that speed is the point. A long run would mean something else was being overwritten."
  - text: "Nothing: erase overwrites the whole SSD"
    why: "erase only wipes the keyslots; the data area is left as ciphertext."
```

## What goes wrong and how you'd see it

**The plain idea.** Encryption removes the second chances an unencrypted disk gives you. With a plain file system, a damaged first megabyte loses one file system's metadata, and recovery tools can still find files. With LUKS, a damaged keyslot area loses everything. The FAQ says most questions on the cryptsetup mailing list come from people who damaged their header, and that in most cases nothing can be done.

**A lost or damaged header.** The usual causes, from the FAQ: making a new file system or a partition table on the raw LUKS partition instead of on `/dev/mapper/…`, adding the raw partition to a RAID array, firmware RAID writing its own signature, a distribution installer formatting a container it took for empty, or running `fsck` on the encrypted device, which the Arch Wiki warns destroys the means to recover the key.

You'd see it as `cryptsetup luksDump` no longer finding a LUKS header, and `blkid` reporting a file system where LUKS used to be. The fix is `luksHeaderRestore` from a backup, and there is no other. LUKS2's second metadata copy helps with the JSON metadata, but the keyslot area is stored only once.

**A wrong keymap at boot.** The passphrase works in a terminal but fails at the boot prompt. The initramfs may not have your keyboard layout: if a non-US keymap isn't loaded before the unlock, the Arch Wiki warns, you must type the passphrase on the default US layout, where some letters and symbols sit on other keys.

On Arch the fix is the `sd-vconsole` (or `keymap`) hook in the initramfs before the encryption hook, then rebuilding it. The FAQ adds two more traps: digits typed on the numeric keypad in some pre-boot environments, and characters outside the 95 printable characters of the American Standard Code for Information Interchange (ASCII), whose encoding can change after an upgrade. Its advice: stick to those 95.

**A forgotten passphrase.** There is no back door: the FAQ's answer to "I cannot unlock" is to check the passphrase, the keymap and the encoding, and then a damaged keyslot, which only a header backup fixes. What saves you is planned beforehand: a second keyslot for a recovery passphrase or a `systemd-cryptenroll` recovery key kept offline.

One more escape exists while a container is still open, for example on a long-running server: the FAQ describes recovering the volume key from the mapped device and adding a new passphrase with it. That is delicate work, and a reason to add the recovery key today.

```mermaid
flowchart TD
  F["cryptsetup open fails"] --> H{"is it still a LUKS device?"}
  H -->|"no: blkid shows another type"| R["header overwritten:<br/>luksHeaderRestore from backup"]
  H -->|"yes"| K{"passphrase works in another terminal?"}
  K -->|"yes, fails only at boot"| M["keymap or encoding<br/>in the initramfs"]
  K -->|"no"| S["forgotten passphrase or damaged slot:<br/>another keyslot or a header backup"]
```

```quiz
question: "A colleague ran mkfs.ext4 /dev/sdb1 on a LUKS partition by mistake, then stopped. blkid now shows ext4. What is the honest answer?"
choices:
  - text: "Without a header backup the data is gone; with one, restore it with luksHeaderRestore and open the device as before"
    correct: true
    why: "mkfs wrote over the header and keyslots, whose salts can't be rebuilt. The volume key exists only in a backup's keyslots."
  - text: "Run fsck on /dev/sdb1 to repair it"
    why: "fsck on the encrypted device can only damage more of what is left; it knows nothing of LUKS."
  - text: "Open it with the old passphrase; mkfs doesn't touch the header"
    why: "The header sits at the very start of the partition, exactly where mkfs writes first."
```

## Summary

- Encryption at rest protects a disk that is locked: stolen, sent for repair or thrown away. While the system runs with the disk open, file permissions are what guard the files.
- dm-crypt is a layer in the block-device stack. It presents a decrypted device and encrypts every write on its way to the disk beneath, so the layers above need no change.
- LVM on LUKS unlocks every volume with one passphrase and hides the layout. LUKS on LVM lets you mix encrypted and plain volumes, at the cost of one unlock for each encrypted volume.
- One random volume key encrypts the data, and each keyslot holds a copy of it locked with a different secret. That is why changing a passphrase is instant, and why an old header copy still opens the disk with an old passphrase.
- The key derivation function makes every guess cost time and, with Argon2, memory. It doesn't rescue a passphrase that is among the first guesses.
- A new header doesn't wipe the old data behind it. Overwrite a disk that once held anything sensitive.
- At boot, one line per device says what to unlock and how. The root disk is unlocked inside the initramfs, by a passphrase, a key file, a TPM2 chip or a FIDO2 key.
- Without a working keyslot or a header backup the data is gone. That makes destroying the keyslots a fast way to erase a disk, except where a backup or a solid-state drive has kept a copy.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Encryption at rest | Data stored on disk in encrypted form, readable only while the device is unlocked | What encryption at rest protects, and what it doesn't |
| dm-crypt | The kernel's device-mapper target that encrypts a block device | Where dm-crypt sits in the stack |
| LUKS | The standard on-disk format for dm-crypt, with a header that stores the settings and the encrypted keys | The LUKS header: one volume key, many keyslots |
| Volume key | The one random key that encrypts the data | The LUKS header: one volume key, many keyslots |
| Keyslot | A place in the header holding a copy of the volume key, locked with one secret | The LUKS header: one volume key, many keyslots |
| Salt | Random bytes in the header that stop an attacker from preparing guesses in advance | The LUKS header: one volume key, many keyslots |
| Key derivation function | A deliberately slow calculation that turns a passphrase into a key | The LUKS header: one volume key, many keyslots |
| Anti-forensic splitter | The step that spreads a key over many times its size, so destroying a small part destroys the key | The LUKS header: one volume key, many keyslots |
| Header backup | A copy of the header and keyslot area, as sensitive as a key | Working with cryptsetup |
| crypttab | The file that lists the encrypted devices to unlock at boot | Unlocking at boot |
| Token | A note in a LUKS2 header saying where a keyslot's passphrase can be found | Unlocking at boot |
| fscrypt | File-level encryption of chosen directories, each with its own key | Swap, /tmp and file-level encryption |

## Check your understanding

1. A stolen laptop and a hacked running server both have LUKS disks. Why does encryption help with one and not the other?

   <details class="deeper"><summary>Answer</summary>

   The laptop's disk is locked when it is taken, so the thief reads only ciphertext. The running server's device is open, and dm-crypt decrypts every read for any process that the file permissions allow, the attacker's included.

   </details>

2. Why can you change a LUKS passphrase in a second, but a leaked volume key forces you to re-encrypt the whole disk?

   <details class="deeper"><summary>Answer</summary>

   The data is encrypted with the random volume key; a passphrase only unlocks one keyslot's copy of it. Changing a passphrase rewrites one keyslot. If the volume key itself leaks, every keyslot still leads to the same key, so only re-encrypting with a new volume key helps.

   </details>

3. You set up LVM on LUKS on a laptop. What does a thief see on the disk, and what stays readable?

   <details class="deeper"><summary>Answer</summary>

   A LUKS header and random-looking bytes, with no visible volume layout, since LVM lives inside the container. The unencrypted `/boot` partition, with the kernel and initramfs, stays readable.

   </details>

4. A server boots to a passphrase prompt that always rejects a passphrase that works over Secure Shell (SSH) on its twin server. How do you narrow it down?

   <details class="deeper"><summary>Answer</summary>

   Check whether the device still shows as LUKS (`blkid`, `cryptsetup luksDump`). If it does, check the keymap and character encoding in the initramfs: type it on a US layout, avoid the numeric keypad. If a known-good passphrase still fails, suspect a damaged keyslot and try another slot or a header backup.

   </details>

5. Before handing a decommissioned SSD to a recycler, what must you know besides "cryptsetup erase ran"?

   <details class="deeper"><summary>Answer</summary>

   Whether any header backups or disk images still exist, since each one reopens the data, and whether the data's sensitivity calls for physical destruction, since an SSD may keep the old keyslots in its spare area.

   </details>

## Where you'll see this

- `storage-primer`: block devices, partitions, file systems and mounts, the layers dm-crypt slots in between.
- `storage-disks-partitions`: the partitions a LUKS container usually lives on.
- `storage-disks-mounts`: `/etc/fstab`, which mounts the `/dev/mapper/…` devices crypttab creates.
- `storage-lvm-volumes`: device-mapper and the volumes behind LVM on LUKS and LUKS on LVM.
- `storage-disks-swap`: swap partitions and files, the ones worth encrypting with a random key.
- `storage-reading-raid`: the RAID devices you encrypt on top of, not underneath.
- `systemd-reading-boot`: the initramfs where the root disk is unlocked before the switch to the real root.
- `hardening-crypto-gpg`: encrypting files such as a LUKS header backup with GnuPG.

## Reference

- [cryptsetup(8)](https://man7.org/linux/man-pages/man8/cryptsetup.8.html): LUKS header, keyslot area and data area, one keyslot per passphrase, `open`, `close` wiping the key, `luksAddKey`, `luksKillSlot`, `luksRemoveKey`, `erase`, `luksHeaderBackup`, header damage and fast wiping, PBKDF2 for LUKS1 and Argon2 for LUKS2 (The LUKS header, Working with cryptsetup, Erasing, What goes wrong)
- [cryptsetup-luksFormat(8)](https://man7.org/linux/man-pages/man8/cryptsetup-luksFormat.8.html): LUKS2 as default, compiled-in defaults in `cryptsetup --help`, a new volume key on reformat, the data area not wiped, `--pbkdf`, `--cipher`, `--label` (The LUKS header, Working with cryptsetup)
- [cryptsetup-luksDump(8)](https://man7.org/linux/man-pages/man8/cryptsetup-luksDump.8.html): what the dump shows, `--dump-json-metadata`, keyslot numbers 0–31 for LUKS2 and 0–7 for LUKS1 (Working with cryptsetup)
- [cryptsetup FAQ](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions) (also in the project repository as `FAQ.md`): 1.2 warnings (passphrase is not the volume key, cloning, installers, character set, numeric keypad), 2.2 and 2.8 layering with RAID and LVM, 2.3 encrypted swap, 4.2 cannot unlock, 5.4 secure erase, 5.7 and 6.8 header damage, 5.16 the `aes-xts-plain64` default, 5.19 SSDs, 6.2 header backup, 6.10 recovering a volume key from a mapped container, 10.1–10.4 and 10.10 LUKS2, Argon2, 32 keyslots, header size (every section)
- [LUKS2 on-disk format specification](https://gitlab.com/cryptsetup/LUKS2-docs): binary header, two metadata copies, single keyslot area, JSON objects, the JSON example, keyslot opening (§4.3) and revocation (§4.4), security goals (The LUKS header, Working with cryptsetup)
- [Linux kernel documentation, dm-crypt](https://docs.kernel.org/admin-guide/device-mapper/dm-crypt.html): dm-crypt as a device-mapper target, the table format and examples, LUKS as the preferred setup, `allow_discards` and its risk (Where dm-crypt sits, Unlocking at boot)
- [crypttab(5)](https://man7.org/linux/man-pages/man5/crypttab.5.html): the four fields, key file lookup, `nofail`, `noauto`, `discard`, `swap`, `tmp=`, `tpm2-device=`, `fido2-device=`, `x-initrd.attach`, the example lines (Unlocking at boot, Swap)
- [systemd-cryptsetup-generator(8)](https://man7.org/linux/man-pages/man8/systemd-cryptsetup-generator.8.html): crypttab into units early at boot, `rd.luks.uuid=`, `rd.luks.name=`, `rd.luks.options=` (Unlocking at boot)
- [systemd-cryptsetup@.service(8)](https://man7.org/linux/man-pages/man8/systemd-cryptsetup@.service.8.html): the order in which a key is sought, the password agent prompt (Unlocking at boot)
- [systemd-cryptenroll(1)](https://man7.org/linux/man-pages/man1/systemd-cryptenroll.1.html): TPM2, FIDO2, PKCS#11 and recovery-key enrollment, `--wipe-slot=`, LUKS2 tokens, LUKS2 only (Unlocking at boot)
- [Linux kernel documentation, fscrypt](https://docs.kernel.org/filesystems/fscrypt.html): file-level encryption against dm-crypt, its threat model, supported file systems, swap (Swap, /tmp and file-level encryption)
- [Arch Wiki, Data-at-rest encryption](https://wiki.archlinux.org/title/Data-at-rest_encryption): what encryption at rest does and doesn't protect against, system data leaks in swap, `/tmp` and `/var`, block against stacked encryption (What it protects, Swap)
- [Arch Wiki, dm-crypt/Encrypting an entire system](https://wiki.archlinux.org/title/Dm-crypt/Encrypting_an_entire_system): the scenarios compared, the LVM-on-LUKS example, the initramfs hooks, the `fsck` and Argon2 memory warnings (Where dm-crypt sits, The LUKS header, What goes wrong)
- [Arch Wiki, dm-crypt/Device encryption](https://wiki.archlinux.org/title/Dm-crypt/Device_encryption): defaults as of cryptsetup 2.4.0, key management with luksDump output, removing keys, header backup and restore, revoking passphrases on backups (The LUKS header, Working with cryptsetup)
- [Arch Wiki, dm-crypt/System configuration](https://wiki.archlinux.org/title/Dm-crypt/System_configuration): the `keymap` and `sd-vconsole` hooks before the encryption hook, `rd.luks` parameters (What goes wrong, Unlocking at boot)
- [Arch Wiki, dm-crypt/Swap encryption](https://wiki.archlinux.org/title/Dm-crypt/Swap_encryption): random-key swap, no hibernation, stable device names (Swap)
- [Arch Wiki, systemd-cryptenroll](https://wiki.archlinux.org/title/Systemd-cryptenroll): TPM2 PCR binding and its warnings, recovery keys (Unlocking at boot)
- [New Methods in Hard Disk Encryption](https://clemens.endorphin.org/nmihde/nmihde-A4-ds.pdf), Clemens Fruhwirth, Vienna University of Technology, 2005: the preface and chapter 6 on cryptoloop, loop-AES, dm-crypt and the origin of LUKS, §4.1.2 on the encrypted sector number, §4.5 on changing CBC ciphertext, §4.7 threat models (Introduction, What it protects, Where dm-crypt sits, The LUKS header)
- [An anti-forensic, two level, and iterated key setup scheme](https://clemens.endorphin.org/TKS1-draft.pdf), Clemens Fruhwirth, draft, 2004: why a master key sits behind the passphrase, the anti-forensic splitter and its numbers, swap as a reason to encrypt the whole disk (The LUKS header, Swap)
- [LUKS1 On-Disk Format Specification](https://cdn.kernel.org/pub/linux/utils/cryptsetup/LUKS_docs/on-disk-format.pdf), version 1.2.3: why the key is inflated before it is stored, the 4000 stripes (The LUKS header)
- [cryptsetup, AUTHORS](https://gitlab.com/cryptsetup/cryptsetup/-/raw/main/AUTHORS): Jana Saout, Clemens Fruhwirth and Milan Broz among the authors (Where dm-crypt sits)
- cryptsetup release notes: [1.6.0](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v1.6/v1.6.0-ReleaseNotes), XTS as the LUKS default; [2.0.0](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.0/v2.0.0-ReleaseNotes), LUKS2, Argon2 and experimental authenticated encryption; [2.4.0](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.4/v2.4.0-ReleaseNotes), Argon2id as default and token plugins (Introduction, The LUKS header, Unlocking at boot)
- [Password Hashing Competition](https://www.password-hashing.net/): dates, 24 candidates, Argon2 and its designers (The LUKS header)
- [RFC 9106](https://www.rfc-editor.org/rfc/rfc9106.html), Argon2, §1 and §4: the variants, and the memory suggested for disk encryption (The LUKS header)
- [NIST SP 800-38E](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-38e.pdf), Morris Dworkin, January 2010: XTS-AES approved for storage devices, no authentication because the data can't grow (The LUKS header)
- [TRIM and dm-crypt, problems?](https://asalor.blogspot.com/2011/08/trim-dm-crypt-problems.html), Milan Broz, 2011: what discards reveal on an encrypted disk (Where dm-crypt sits)
