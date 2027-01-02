# Encrypting a disk with LUKS2: keyslots and the header

## Introduction

**What it is and the problem it solves.** The reading `storage-reading-encryption` tells the story of disk encryption on Linux: how dm-crypt, the kernel's encryption layer, took over from earlier projects, and how Linux Unified Key Setup (LUKS) grew out of Clemens Fruhwirth's thesis. The problem is a disk in the wrong hands. File permissions mean nothing to someone who plugs the disk into their own machine, and a mirror that survives a dead disk does nothing against a stolen one. This lab encrypts one disk with Linux Unified Key Setup, version 2 (LUKS2), the second version of the format, so the disk itself holds nothing readable.

**Keyslots and the header.** The data isn't encrypted with your passphrase. It is encrypted with one random volume key, and the header at the start of the disk keeps that key in keyslots, each opened by its own passphrase or key file. So a passphrase can be replaced without touching the data, and the header becomes the one part of the disk you can't afford to lose. This lab works with both.

**Where this lab fits.** It is lab 2, the last, of the series `storage-protect`, on the same server as `storage-protect-raid`, whose mirror it leaves alone. It runs what `storage-reading-encryption` explains. The module then turns to sharing files over the network in `storage-network-nfs`.

## Before you start

- `storage-reading-encryption`: Linux Unified Key Setup, version 2 (LUKS2) and dm-crypt, what encryption at rest protects and what it doesn't, where dm-crypt sits in the stack, and how one volume key sits behind many keyslots. This lab runs what that reading explains.
- `storage-protect-raid`: the mirror `office` on `/dev/sdb`, `/dev/sdc` and `/dev/sdd`, which this lab leaves alone. You use the same steps as there to make and mount a file system.

## Scenario

The office's mirror keeps the ledger safe from a dead disk, but not from a stolen one: anyone who walks off with a member can read it. The payroll needs more.

In this lab you encrypt `srv1`'s fourth disk, `/dev/sde`, with LUKS2, put the payroll on it, and see that the disk itself holds nothing readable. Then you do what an administrator does after setup: replace the passphrase used at setup with a key file for the server and a new recovery passphrase, and keep a copy of the header.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

Open a terminal on `srv1` from the topology; you are `root`.

**Lab values.** These passphrases exist only in this lab; never reuse a passphrase printed in a workbook.

| Value | Used for |
|---|---|
| `Copper-Kettle-1987` | the passphrase you format the disk with (Task 1), removed in Task 3 |
| `Seven-Quiet-Ferns-31` | the new recovery passphrase (Task 3) |
| `/root/officesafe.key` | the key file you make in Task 3 |

> **What's real here.** `cryptsetup` and the kernel's dm-crypt are the real ones.

> **Three things about the devices differ from a real server:**
>
> - **The disk is a file**, as in `storage-protect-raid`, and the kernel calls it `loop3` or similar (`pyite-disks list`).
> - **udev can't make device nodes**, as `storage-protect-raid` explains. cryptsetup builds the device with the device-mapper library, which waits for udev unless `DM_DISABLE_UDEV=1` is set (lvm(8)); `root`'s shell on `srv1` sets it in `/root/.bashrc`, so the library makes `/dev/mapper/officesafe` itself.
> - **Device-mapper is shared.** An open LUKS device is a device-mapper device in the one kernel of the lab's virtual machine (VM), which every lab shares, so its name must be one no other lab uses. This lab opens `/dev/sde` as `officesafe`. `dmsetup ls` on `srv1` lists every device-mapper device on the VM.

> **One thing about the commands differs too:**
>
> - **Passphrases come through a pipe.** On a real server you type a passphrase at cryptsetup's prompt, where it is neither shown nor saved. Here each command gets it from `printf '%s\n' '...' |`, so the paste button and the checks work. cryptsetup(8) says that a passphrase from a pipe is read up to the first newline, exactly as one typed at the prompt, so the two are the same passphrase. The price: the passphrase is now in the shell's history. On a real server, type it.

## Concepts for this lab

### Two layers of keys

LUKS encrypts the disk's data with one random **volume key**, made at format time. Nobody ever types it. The disk starts with a **header**, which stores the settings and the encrypted keys. Each **keyslot** in the header holds a copy of the volume key, encrypted with a key derived from one passphrase or key file. Opening the disk means: derive a key from what you typed, try it on the keyslots, get the volume key from the one that opens, and hand it to dm-crypt.

```mermaid
flowchart TB
  P1["passphrase or key file"] --> K1["keyslot N<br/>(argon2id)"]
  K1 --> VK["volume key"]
  VK --> DM["dm-crypt: /dev/mapper/officesafe"]
  DM --> D["/dev/sde data area<br/>(ciphertext)"]
```

So changing a passphrase never touches the data: it rewrites one keyslot. That is what Part 3 does.

Picture this lab with one layer. The setup passphrase would encrypt the disk directly, so replacing it would mean rewriting every sector, and two people could get in only by sharing one secret. Clemens Fruhwirth, whose design LUKS builds on ([LUKS2 specification, §1](https://gitlab.com/cryptsetup/LUKS2-docs)), wrote in 2004 that this is very unhandy the moment somebody has watched you type, and put a generated key between the passphrase and the data ([Fruhwirth, 2004, §2](https://clemens.endorphin.org/TKS1-draft.pdf)).

The second layer has a limit you should know before you rely on it. Removing a keyslot takes away a way to reach the volume key, but the volume key stays the same. Anyone who already copied that key can read the disk without a passphrase and even without the header, and the only cures are to erase the disk or encrypt it again ([cryptsetup-luksDump(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-luksDump.8.en.html)).

### Why opening the disk is slow on purpose

A passphrase is short, so an attacker with a copy of the header could try millions of guesses. The key derivation function (KDF), **argon2id** in LUKS2, makes each guess expensive: it must run for a set time (cryptsetup's `--iter-time`, 2 seconds by default in this build) and fill a set amount of memory (`--pbkdf-memory`). Memory is what makes guessing on graphics cards and special hardware costly, because each parallel guess needs its own.

The two seconds are a compromise. A longer wait would slow an attacker down more, but the cryptsetup Frequently Asked Questions (FAQ) points out that people who have to wait minutes for their disk will go without encryption instead ([FAQ 5.10](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). You wait once each time you open the disk. The attacker waits for every guess.

It is a brake, not a wall. If the passphrase is one of the first thousand an attacker would try, two seconds each is well under an hour. That is why the lab's passphrases are several words and a number, and why length still matters most.

cryptsetup-luksFormat(8) says the memory cost is a maximum, which cryptsetup lowers to what the benchmark and the machine's physical memory allow; this build's default maximum is 1 GiB (`cryptsetup --help`, below).

This lab's disks share one VM with every other lab, and each `open`, `luksAddKey` and check would fill that much memory for two seconds. So the lab sets `--pbkdf-memory 65536` (KiB, 64 MiB), the lowest value cryptsetup-luksFormat(8) says its benchmark picks. The time cost stays at 2 seconds. On a real server, leave the default.

Is 64 MiB careless, then? It is less than cryptsetup would choose, but it isn't an arbitrary number. Request for Comments (RFC) 9106, which describes Argon2, gives a setting for machines with much less memory to spare: 64 MiB with 3 passes and 4 parallel lanes ([RFC 9106 §4](https://www.rfc-editor.org/rfc/rfc9106.html#section-4)). Part 1 shows how many passes cryptsetup picked for this disk in its two seconds.

## Part 1 — Formatting with LUKS2

### The idea

`cryptsetup luksFormat` writes the LUKS2 header at the start of the disk, makes a random volume key, and puts it in keyslot 0 behind your passphrase. Everything after the header is the **data area**, encrypted with the volume key. `luksFormat` doesn't encrypt what was on the disk before: it is a new, empty encrypted disk. `cryptsetup luksDump` reads the header back.

Take "a new, empty encrypted disk" with care. The header is new, but the sectors behind it still hold whatever was there before, until something is written over them. A disk that held the payroll in plain files last week would still hold it after formatting, and the FAQ says to overwrite such a disk first ([FAQ 5.3](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)).

### See it

```show
title: "What luksFormat wrote"
text: "Step through the header luksDump reads back: the format, where the data starts, keyslot 0 and its key derivation."
simplifies: "Some lines of luksDump are left out (full output below the task); the salts and the UUID differ in every run."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), cryptsetup 2.7.5 on pyite/linux"}
simulate:
  - caption: "LUKS version 2. The header (metadata) and the keyslot area take the first 16 MiB of the disk."
    run:
      cmd: cryptsetup luksDump /dev/sde | head -5
      out: |
        LUKS header information
        Version:        2
        Epoch:          3
        Metadata area:  16384 [bytes]
        Keyslots area:  16744448 [bytes]
      hl: {"Version:        2": info, "Keyslots area:  16744448 [bytes]": info}
  - caption: "The data segment starts at byte 16777216 (16 MiB) and runs to the end of the disk, encrypted with aes-xts-plain64."
    run:
      cmd: cryptsetup luksDump /dev/sde | sed -n '/^Data segments/,/sector/p'
      out: |
        Data segments:
          0: crypt
                offset: 16777216 [bytes]
                length: (whole device)
                cipher: aes-xts-plain64
      hl: {"offset: 16777216 [bytes]": info, "cipher: aes-xts-plain64": ok}
  - caption: "Keyslot 0 holds the volume key behind the passphrase: argon2id, 19 passes (Time cost) over 65536 KiB (Memory) with 4 threads."
    run:
      cmd: cryptsetup luksDump /dev/sde | sed -n '/^Keyslots/,/Threads/p'
      out: |
        Keyslots:
          0: luks2
                Key:        512 bits
                PBKDF:      argon2id
                Time cost:  19
                Memory:     65536
                Threads:    4
      hl: {"PBKDF:      argon2id": ok, "Memory:     65536": warn, "Key:        512 bits": info}
```

**Predict.** Which of these will `luksDump` show: the volume key, the passphrase, or neither?

**Task 1.** Format `/dev/sde` with LUKS2 and the first lab passphrase, and read the header:

```bash on:srv1
printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksFormat --batch-mode --type luks2 --pbkdf-memory 65536 /dev/sde
cryptsetup luksDump /dev/sde
```

| Part of the command | What it does |
|---|---|
| `printf '%s\n' '...' \|` | prints the passphrase and a newline into the pipe; `printf` is a shell builtin, so the passphrase never shows in the process list |
| `cryptsetup luksFormat` | writes a new LUKS header: everything on `/dev/sde` is lost |
| `--batch-mode` | asks no questions: no "Are you sure?" and no second "Verify passphrase" (cryptsetup-luksFormat(8)). On a real server you'd leave it out and answer `YES` |
| `--type luks2` | the LUKS2 format (LUKS version 1, `luks1`, is the older one) |
| `--pbkdf-memory 65536` | the KDF's memory cost, in KiB (Concepts) |
| `cryptsetup luksDump /dev/sde` | prints the header: version, data area, keyslots, digests |

```text
root@srv1:~# printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksFormat --batch-mode --type luks2 --pbkdf-memory 65536 /dev/sde
root@srv1:~# cryptsetup luksDump /dev/sde
LUKS header information
Version:       	2
Epoch:         	3
Metadata area: 	16384 [bytes]
Keyslots area: 	16744448 [bytes]
UUID:          	17c60b08-c1b7-4e02-b533-32a6fa99fb2e
Label:         	(no label)
Subsystem:     	(no subsystem)
Flags:       	(no flags)

Data segments:
  0: crypt
	offset: 16777216 [bytes]
	length: (whole device)
	cipher: aes-xts-plain64
	sector: 512 [bytes]

Keyslots:
  0: luks2
	Key:        512 bits
	Priority:   normal
	Cipher:     aes-xts-plain64
	Cipher key: 512 bits
	PBKDF:      argon2id
	Time cost:  19
	Memory:     65536
	Threads:    4
	Salt:       9f 0b c6 af 34 86 8c 1f 93 3f 68 0b 8b ad e3 7d
	            3e be 7b a3 de 28 7c 2a 87 8d 44 42 29 28 81 47
	AF stripes: 4000
	AF hash:    sha256
	Area offset:32768 [bytes]
	Area length:258048 [bytes]
	Digest ID:  0
Tokens:
Digests:
  0: pbkdf2
	Hash:       sha256
	Iterations: 16838
	Salt:       ef a2 36 64 1c 7f 9c 2e 49 03 5b 13 67 29 ec a7
	            7d 8d 11 9a a7 83 92 03 4c 71 5f 92 13 96 a8 51
	Digest:     f6 39 5b 63 5a d2 4f 86 f0 0e d7 60 0e 18 f2 fd
	            2b c1 f1 00 aa a2 b3 d7 75 4d 28 a1 8f c6 78 19
```

### What happened

`luksFormat` printed nothing: with `--batch-mode` it asks nothing and says nothing when it succeeds. The answer to the Predict is neither: the dump shows no passphrase and no volume key, only what is needed to test a key against each keyslot.

Read it from the top:

| Field | Value | Meaning |
|---|---|---|
| `Version` | `2` | LUKS2 |
| `Metadata area`, `Keyslots area` | 16 KiB, about 16 MiB | the header and the room for keyslots, at the start of the disk |
| `UUID` | `17c60b08-...` | the header's universally unique identifier (UUID); `blkid` reports it as the device's UUID, so `/etc/crypttab` can name the disk by it |
| `Data segments` `offset` | `16777216 [bytes]` | the encrypted data starts 16 MiB in, after the header |
| `cipher` | `aes-xts-plain64` | the data's cipher: Advanced Encryption Standard (AES) in XEX-based tweaked-codebook mode with ciphertext stealing (XTS), this build's LUKS default (`cryptsetup --help`) |
| keyslot `0` `Key` | `512 bits` | the volume key's size: XTS uses two 256-bit keys, which is why the build's default 256 bits is doubled (`cryptsetup --help`) |
| `PBKDF`, `Time cost`, `Memory`, `Threads` | `argon2id`, `19`, `65536`, `4` | the key derivation for this slot: 19 passes over 64 MiB, on 4 threads. cryptsetup chose 19 by timing this processor, to fill about 2 seconds |
| `Salt` | 32 random bytes | mixed into the derivation, so the same passphrase on another disk gives another key |
| `AF stripes` | `4000` | the anti-forensic splitter that spreads the slot's copy of the volume key; 4000 is the only value the LUKS2 specification supports (`storage-reading-encryption`) |
| `Digests` `0: pbkdf2` | | a check value of the volume key: how cryptsetup knows the key a slot gave is the right one |

Anyone holding the disk can read this dump too, so it is worth asking why it may show so much. The settings have to be readable, because without them nobody could begin to open the disk.

The salt isn't a secret either. Its job is to make an attacker start again for each keyslot, so that one table of guesses worked out in advance is no use here ([FAQ 5.8](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). Everything rests on the passphrase, and the header is built so that knowing the rest doesn't help.

<details class="deeper"><summary>Going deeper: adding up the 16 MiB</summary>

The metadata area and the keyslots area in the dump don't quite add up to the data offset: 16384 and 16744448 bytes make 16760832, which is 16384 short of 16777216. The missing piece is a second copy of the metadata. LUKS2 stores it twice, so that a damaged copy can be repaired from the other. The dump shows this in another place as well: the keyslot's area starts at byte 32768, right behind both copies.

The keyslots are stored once, for security reasons ([LUKS2 specification, §1.1](https://gitlab.com/cryptsetup/LUKS2-docs)). The specification gives no more detail; the lesson's own reasoning is that a spare copy of a keyslot would be one more thing to destroy when you remove a passphrase.

The keyslot's own size comes from the splitter. A 512-bit key is 64 bytes, and 4000 stripes of it make 256000 bytes. Rounded up to a multiple of 4096, that is the area length in the dump, 258048. A key that would fit on one line of text is spread over a quarter of a megabyte so that no small leftover is enough to rebuild it.

</details>

The `Memory` line is what `--pbkdf-memory 65536` set. This build's own default would have been up to 1 GiB:

```text
root@srv1:~# cryptsetup --help | tail -12
...
Default PBKDF for LUKS2: argon2id
	Iteration time: 2000, Memory required: 1048576kB, Parallel threads: 4
...
	LUKS: aes-xts-plain64, Key: 256 bits, LUKS header hashing: sha256, RNG: /dev/urandom
	LUKS: Default keysize with XTS mode (two internal keys) will be doubled.
```

The **Experiments** tab's run times argon2id with `cryptsetup benchmark` at the memory cost you choose with its lever, and its **Live** panel shows `/dev/sde`'s tree as you work. In this lab's capture it fit 8 passes in 2 seconds at 131072 KiB and 4 at 262144: the time per guess stays the same, and each guess costs more memory.

```quiz
question: "luksDump shows `PBKDF: argon2id`, `Time cost`, `Memory: 65536` for keyslot 0. What would raising the memory cost to 1 GiB buy, and cost?"
choices:
  - text: "Each guess at the passphrase would need 1 GiB, which makes guessing in parallel far dearer; each open would also need 1 GiB on the server"
    correct: true
    why: "The memory cost applies to every derivation, the owner's as well as an attacker's. That is why the lab lowers it on a shared VM, and why a real server keeps the default."
  - text: "Stronger encryption of the data"
    why: "The data is encrypted with the volume key by aes-xts-plain64 either way; the KDF protects only the keyslot."
  - text: "Faster unlocking"
    why: "The time cost is the same 2 seconds; more memory makes each iteration heavier, not faster."
```

## Part 2 — Opening the device

### The idea

`cryptsetup open` unlocks the header and builds a device-mapper device, `/dev/mapper/NAME`, with the dm-crypt target: every block read through it is decrypted, every block written is encrypted, on the way to `/dev/sde`. You make the file system on `/dev/mapper/officesafe`, never on `/dev/sde`; `/dev/sde` only ever holds ciphertext. While the device is open, anyone allowed to read the files can read them: encryption at rest protects the disk when it is closed (`storage-reading-encryption`).

Doing the work in between has a practical benefit: nothing above it needs to know. In this task you use the same commands to make and mount a file system as on any disk, and only the device name differs. The price is that the protection is all or nothing. The device is either closed for everyone or open for everyone the file permissions let in.

### See it

```show
title: "Opened: one device for plain text, one for ciphertext"
text: "Step through Task 2: cryptsetup makes /dev/mapper/officesafe, and the payroll can be found through it, never on /dev/sde."
simplifies: "The mkfs, mount and printf lines print nothing and are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), cryptsetup 2.7.5 on pyite/linux"}
simulate:
  - caption: "officesafe is active: LUKS2, aes-xts-plain64 with a 512-bit key, built on /dev/sde from sector 32768 (16 MiB) on."
    run:
      cmd: cryptsetup status officesafe
      out: |
        /dev/mapper/officesafe is active.
          type:    LUKS2
          cipher:  aes-xts-plain64
          keysize: 512 bits
          key location: keyring
          device:  /dev/sde
          offset:  32768 sectors
          size:    2064384 sectors
      hl: {"is active": ok, "offset:  32768 sectors": info}
  - caption: "The payroll line: 0 times on the raw disk, 1 time through the mapper device. The disk holds only ciphertext."
    run:
      cmd: "grep -a -c 'payroll December' /dev/sde; grep -a -c 'payroll December' /dev/mapper/officesafe"
      out: |
        0
        1
      hl: {"0": ok, "1": info}
  - caption: "lsblk shows the stack: the disk (loop3), the crypt device on it, and the mount on that."
    run:
      cmd: lsblk /dev/sde
      out: |
        NAME         MAJ:MIN RM  SIZE RO TYPE  MOUNTPOINTS
        loop3          7:3    0    1G  0 loop
        └─officesafe 252:0    0 1008M  0 crypt /srv/vault
      hl: {"└─officesafe 252:0    0 1008M  0 crypt /srv/vault": ok}
```

**Predict.** `grep` will count the lines containing `payroll December` in the raw disk and in the opened device. What will each count be?

**Task 2.** Open `/dev/sde` as `officesafe`, put ext4 labeled `vault` on it, mount it on `/srv/vault`, write the payroll, and look for it in both places:

```bash on:srv1
printf '%s\n' 'Copper-Kettle-1987' | cryptsetup open --type luks2 /dev/sde officesafe
cryptsetup status officesafe
mkfs.ext4 -q -L vault /dev/mapper/officesafe
mkdir -p /srv/vault
mount /dev/mapper/officesafe /srv/vault
printf 'payroll December: Alice 4100, Ben 3900\n' > /srv/vault/payroll.txt
sync
grep -a -c 'payroll December' /dev/sde
grep -a -c 'payroll December' /dev/mapper/officesafe
lsblk /dev/sde
```

| Command | What it does |
|---|---|
| `cryptsetup open --type luks2 /dev/sde officesafe` | unlocks the header with the passphrase and makes `/dev/mapper/officesafe` |
| `cryptsetup status officesafe` | the open device: cipher, key size, where its data area starts, its size |
| `mkfs.ext4 -q -L vault /dev/mapper/officesafe` | the file system, on the decrypted device |
| `sync` | writes what the kernel still holds in memory out to the disk, so the raw disk can be searched |
| `grep -a -c 'TEXT' DEVICE` | reads the whole device as text (`-a`) and counts (`-c`) the lines with that text |

```text
root@srv1:~# printf '%s\n' 'Copper-Kettle-1987' | cryptsetup open --type luks2 /dev/sde officesafe
root@srv1:~# cryptsetup status officesafe
/dev/mapper/officesafe is active.
  type:    LUKS2
  cipher:  aes-xts-plain64
  keysize: 512 bits
  key location: keyring
  device:  /dev/sde
  loop:    /var/lib/pyite-disks/nf-ws4yc--storage-protect-srv1/sde.img
  sector size:  512
  offset:  32768 sectors
  size:    2064384 sectors
  mode:    read/write
root@srv1:~# mkfs.ext4 -q -L vault /dev/mapper/officesafe
root@srv1:~# mkdir -p /srv/vault
root@srv1:~# mount /dev/mapper/officesafe /srv/vault
root@srv1:~# printf 'payroll December: Alice 4100, Ben 3900\n' > /srv/vault/payroll.txt
root@srv1:~# sync
root@srv1:~# grep -a -c 'payroll December' /dev/sde
0
root@srv1:~# grep -a -c 'payroll December' /dev/mapper/officesafe
1
root@srv1:~# lsblk /dev/sde
NAME         MAJ:MIN RM  SIZE RO TYPE  MOUNTPOINTS
loop3          7:3    0    1G  0 loop
└─officesafe 252:0    0 1008M  0 crypt /srv/vault
```

### What happened

`cryptsetup open` took about two seconds, the argon2id derivation, and printed nothing. `cryptsetup status` then describes the new device:

- `type: LUKS2` and `cipher`, `keysize`: as in the header.
- `key location: keyring`: cryptsetup handed the volume key to the kernel through its keyring, so the key doesn't appear in the device-mapper table that `dmsetup table` prints.
- `device: /dev/sde`, and `loop:` its image file: this lab's disk is a file, as What's real here says.
- `offset: 32768 sectors`: 32768 × 512 bytes = 16 MiB, the data segment's offset from luksDump. `size: 2064384 sectors` is what is left, 1008 MiB, the size `lsblk` shows.

The keyring line is there because of a weakness in the older way. cryptsetup used to pass the volume key along with every device-mapper request, and it could be read in the mapping's table. LUKS2 stores it in the kernel's keyring, where programs can't read it back once the device is set up ([cryptsetup 2.0.0 release notes](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.0/v2.0.0-ReleaseNotes)). It is still in the kernel's memory while the device is open, because every read and write needs it.

The answer to the Predict: 0 on `/dev/sde`, 1 through `/dev/mapper/officesafe`. Both `grep` commands read the same blocks of the same disk; only the second read went through dm-crypt, which decrypted it. `sync` mattered: without it the line might still have been in memory, not yet on the disk, and the 0 would prove nothing.

<details class="deeper"><summary>Going deeper: what a count of 0 doesn't prove</summary>

The 0 shows that the disk keeps the text secret. It doesn't show that the disk can't be altered. This cipher mode turns 512 bytes into exactly 512 bytes, so it has nowhere to store a check value, and a changed block simply decrypts to something else. The National Institute of Standards and Technology (NIST) says so where it approves the mode: it gives confidentiality, not authentication ([NIST Special Publication (SP) 800-38E, §3](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-38e.pdf)).

One more thing can show through. When files are deleted, a file system can tell the disk which sectors are free, with a request called a discard. Passed on to the disk, those requests would show how much of the vault is in use, and perhaps which file system it has. So cryptsetup doesn't allow them unless you ask ([cryptsetup-open(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-open.8.en.html)). On a solid-state drive that is a real trade, in the lesson's own reasoning, because the drive can use the information.

</details>

`lsblk` shows the device-mapper device `252:0` under the disk, of type `crypt`, with the file system mounted on it.

```quiz
question: "Why does mkfs go on /dev/mapper/officesafe and not on /dev/sde?"
choices:
  - text: "Writes to /dev/mapper/officesafe are encrypted on their way to /dev/sde; writing to /dev/sde directly would store plain text and overwrite the LUKS header"
    correct: true
    why: "The mapper device is the decrypted view. /dev/sde holds the header and the ciphertext."
  - text: "/dev/sde is read-only once it is LUKS"
    why: "The kernel lets root write anywhere on /dev/sde; that is why the order matters."
  - text: "It makes no difference: dm-crypt encrypts both"
    why: "dm-crypt encrypts only what goes through the mapper device."
```

## Part 3 — Rotating the keyslots

### The idea

The setup passphrase was shared while the server was built: on a ticket, maybe in a chat. Now it should stop working. Because the data is encrypted with the volume key, not with the passphrase, you change who can open the disk by changing keyslots only:

1. `luksAddKey` opens the volume key with a key you have, and stores it again in a free keyslot behind a new key. Here, first a **key file**, 64 random bytes that the server can use to open the disk without a person, then a new **recovery passphrase** for people.
2. `luksRemoveKey` erases the keyslot that a given passphrase opens.

The order matters: add first, then remove. Adding a keyslot needs a key that already opens one, so once the last is gone, there is nothing left to add another with.

A key file and a passphrase are treated the same, but they don't need the same help. The slow derivation exists for secrets that people can remember, which are few enough to guess. The FAQ says a secret with more than about 80 bits of randomness would be safe after a single hash ([FAQ 10.4](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). The 64 random bytes in the key file are far beyond that. For them, what matters is who can read the file.

<details class="deeper"><summary>Going deeper: what it takes to really remove a keyslot</summary>

Forgetting a keyslot isn't enough. If only its entry in the header were deleted, the encrypted copy of the volume key would still be on the disk, and the old passphrase would still open it. So the LUKS2 specification requires the keyslot's area to be physically overwritten first, and only then may the entry go ([LUKS2 specification, §4.4](https://gitlab.com/cryptsetup/LUKS2-docs)).

The splitter from Part 1 supports this (the lesson's own reasoning). A disk may have moved a worn sector elsewhere and kept the old one out of reach. Because every stripe is needed, one surviving sector isn't enough to bring the key back.

Solid-state drives strain this idea. They write each change to a new place and may keep the old one for a long time, so an old keyslot can survive whole. The FAQ's judgment is that this matters only if somebody also has the old passphrase ([FAQ 5.19](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). For the setup passphrase in this scenario, which was shared on a ticket, that is a fair question to ask.

</details>

Keep at least two ways in. cryptsetup-luksRemoveKey(8) warns that removing the last keyslot leaves the device inaccessible for good, and that with the passphrase from a pipe, as here, cryptsetup asks no question first.

### See it

```show
title: "Rotating keys without touching the data"
text: "Step through Task 3: two keyslots in, one out, and each key tested."
simplifies: "luksAddKey and luksRemoveKey print nothing when they succeed and are left out; each took about two seconds per key it derived. The tests also print a line about tokens, shown in the full output below the task."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), cryptsetup 2.7.5 on pyite/linux"}
simulate:
  - caption: "After two luksAddKey and one luksRemoveKey, slots 1 and 2 are in use and slot 0 is gone. (0: crypt and 0: pbkdf2 are the data segment and the digest.)"
    run:
      cmd: "cryptsetup luksDump /dev/sde | grep -E '^  [0-9]+: '"
      out: |2
          0: crypt
          1: luks2
          2: luks2
          0: pbkdf2
      hl: {"1: luks2": ok, "2: luks2": ok}
  - caption: "The setup passphrase opens nothing any more."
    run:
      cmd: "printf '%s\\n' 'Copper-Kettle-1987' | cryptsetup open --test-passphrase -v /dev/sde"
      out: |
        No key available with this passphrase.
        Command failed with code -2 (no permission or bad passphrase).
      hl: {"No key available with this passphrase.": bad}
  - caption: "The key file opens slot 1."
    run:
      cmd: cryptsetup open --test-passphrase -v --key-file /root/officesafe.key /dev/sde
      out: |
        Key slot 1 unlocked.
        Command successful.
      hl: {"Key slot 1 unlocked.": ok}
  - caption: "The recovery passphrase opens slot 2."
    run:
      cmd: "printf '%s\\n' 'Seven-Quiet-Ferns-31' | cryptsetup open --test-passphrase -v /dev/sde"
      out: |
        Key slot 2 unlocked.
        Command successful.
      hl: {"Key slot 2 unlocked.": ok}
```

**Predict.** After the two `luksAddKey` and one `luksRemoveKey`, which keyslot numbers will `luksDump` list?

**Task 3.** Make the key file, add it and the recovery passphrase as keyslots, remove the setup passphrase, and test each:

```bash on:srv1
dd if=/dev/urandom of=/root/officesafe.key bs=64 count=1 status=none
chmod 600 /root/officesafe.key
printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksAddKey --pbkdf-memory 65536 /dev/sde /root/officesafe.key
printf '%s\n' 'Seven-Quiet-Ferns-31' | cryptsetup luksAddKey --pbkdf-memory 65536 --key-file /root/officesafe.key /dev/sde
printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksRemoveKey /dev/sde
cryptsetup luksDump /dev/sde | grep -E '^  [0-9]+: '
printf '%s\n' 'Copper-Kettle-1987' | cryptsetup open --test-passphrase -v /dev/sde
cryptsetup open --test-passphrase -v --key-file /root/officesafe.key /dev/sde
```

| Command | What it does |
|---|---|
| `dd if=/dev/urandom of=FILE bs=64 count=1 status=none` | copies one block of 64 random bytes into the key file, silently |
| `chmod 600 FILE` | only root may read it: the key file opens the disk |
| `luksAddKey --pbkdf-memory 65536 /dev/sde FILE` | the existing passphrase from the pipe opens a keyslot; the new key is read from FILE. The new slot gets its own KDF, so the memory cost is set again |
| `luksAddKey --key-file FILE /dev/sde` | this time the key file opens the volume key, and the new key, the recovery passphrase, comes from the pipe |
| `luksRemoveKey /dev/sde` | erases the keyslot that the piped passphrase opens |
| `grep -E '^  [0-9]+: '` | only the keyslot headings of the dump |
| `open --test-passphrase -v` | checks a key against the keyslots without making a device (cryptsetup-open(8)); `-v` says which slot opened |

```text
root@srv1:~# dd if=/dev/urandom of=/root/officesafe.key bs=64 count=1 status=none
root@srv1:~# chmod 600 /root/officesafe.key
root@srv1:~# printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksAddKey --pbkdf-memory 65536 /dev/sde /root/officesafe.key
root@srv1:~# printf '%s\n' 'Seven-Quiet-Ferns-31' | cryptsetup luksAddKey --pbkdf-memory 65536 --key-file /root/officesafe.key /dev/sde
root@srv1:~# printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksRemoveKey /dev/sde
root@srv1:~# cryptsetup luksDump /dev/sde | grep -E '^  [0-9]+: '
  0: crypt
  1: luks2
  2: luks2
  0: pbkdf2
root@srv1:~# printf '%s\n' 'Copper-Kettle-1987' | cryptsetup open --test-passphrase -v /dev/sde
No key available with this passphrase.
No usable token is available.
Command failed with code -2 (no permission or bad passphrase).
root@srv1:~# cryptsetup open --test-passphrase -v --key-file /root/officesafe.key /dev/sde
No usable token is available.
Key slot 1 unlocked.
Command successful.
```

Test the recovery passphrase the same way: `printf '%s\n' 'Seven-Quiet-Ferns-31' | cryptsetup open --test-passphrase -v /dev/sde` says `Key slot 2 unlocked.`

### What happened

The answer to the Predict: slots 1 and 2. Each `luksAddKey` took the first free slot: the key file went into slot 1, the recovery passphrase into slot 2. `luksRemoveKey` then erased slot 0, the one the setup passphrase opened. The `grep` pattern also catches two lines that are not keyslots: `0: crypt` is the data segment and `0: pbkdf2` the digest, from luksDump's other lists.

The tests prove each change. The setup passphrase gets `No key available with this passphrase.` and exit code 2. The key file unlocks slot 1. `No usable token is available.` is cryptsetup saying that it first looked for a LUKS2 **token** (a stored way to unlock without typing, such as a Trusted Platform Module (TPM) or a Fast IDentity Online 2 (FIDO2) key bound with `systemd-cryptenroll`, see `storage-reading-encryption`), found none, and fell back to the key you gave it.

Through all of it, `/srv/vault` stayed mounted and the payroll readable: the open device uses the volume key, which no keyslot change touches.

```quiz
question: "You removed the setup passphrase's keyslot. Did the data area have to be encrypted again?"
choices:
  - text: "No: the data is encrypted with the volume key, which didn't change; only keyslot 0 was erased"
    correct: true
    why: "Keyslots are copies of the volume key behind different keys. Adding or removing one rewrites part of the header, never the 1 GiB of data."
  - text: "Yes: cryptsetup re-encrypted it in the background"
    why: "Re-encrypting the data with a new volume key is a separate, slow operation (cryptsetup reencrypt), not part of luksRemoveKey."
  - text: "Yes, but only the blocks written since the format"
    why: "The volume key is the same for every block; no block changes."
```

## Part 4 — The header, and closing

### The idea

The header is the one part of the disk that can't be lost: if its keyslots are damaged, by a bad sector or a stray `mkfs` on `/dev/sde`, no passphrase opens the data any more. `luksHeaderBackup` copies the header and its keyslot area to a file, for `luksHeaderRestore` to put back.

Knowing the passphrase doesn't help then, and the reason is the salt. It was random, it went into the key derivation, and it isn't written anywhere else. The FAQ calls overwriting the header the most common reason people lose a LUKS disk for good ([FAQ 5.7](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions)). This is the price of a design where a few megabytes control the whole disk. The same property lets you erase a disk in a moment.

The backup is as sensitive as the disk. cryptsetup-luksHeaderBackup(8) warns that the backup still opens with every passphrase that was valid when it was made, even after one is removed from the disk. So take the backup after rotating the keyslots, as here, and keep it off the server, like the key file, in a safe place.

The backup also takes something away. As long as a copy of the header exists somewhere, overwriting the header on the disk no longer destroys the data. You would have to find and erase every backup too ([cryptsetup-luksHeaderBackup(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-luksHeaderBackup.8.en.html)). So a backup trades one risk for another: less chance of losing the data by accident, more care needed to lose it on purpose. Write down where each copy is kept.

`cryptsetup close` removes the mapper device: the volume key leaves the kernel's memory, and the disk is ciphertext only again. You then open it with the key file, the way the server would at boot from `/etc/crypttab` (`storage-reading-encryption`).

### See it

```show
title: "A header backup, a close, and an open with the key file"
text: "Step through Task 4: the backup is exactly the 16 MiB header, matches the disk, and the key file opens the device again."
simplifies: "chmod, umount and mount print nothing and are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), cryptsetup 2.7.5 on pyite/linux"}
simulate:
  - caption: "luksHeaderBackup wrote the file. It is 16777216 bytes, the 16 MiB before the data segment, readable by root only."
    run:
      cmd: ls -l /root/sde-luks-header.img
      out: "-rw------- 1 root root 16777216 Dec 26 03:19 /root/sde-luks-header.img"
      hl: {"16777216": info, "-rw-------": ok}
  - caption: "The backup and the disk carry the same UUID: it is this disk's header."
    run:
      cmd: cryptsetup luksUUID /root/sde-luks-header.img; cryptsetup luksUUID /dev/sde
      out: |
        17c60b08-c1b7-4e02-b533-32a6fa99fb2e
        17c60b08-c1b7-4e02-b533-32a6fa99fb2e
      hl: {"17c60b08-c1b7-4e02-b533-32a6fa99fb2e": ok}
  - caption: "Closed: the mapper device is gone, and with it the volume key in the kernel. status exits 4."
    run:
      cmd: umount /srv/vault; cryptsetup close officesafe; cryptsetup status officesafe
      out: "/dev/mapper/officesafe is inactive."
      hl: {"is inactive.": warn}
  - caption: "open --key-file /root/officesafe.key opens it with no prompt, as at boot; after mount, the payroll is back."
    run:
      cmd: cat /srv/vault/payroll.txt
      out: "payroll December: Alice 4100, Ben 3900"
      hl: {"payroll December": ok}
```

**Task 4.** Back up the header, close the device, and open it again with the key file:

```bash on:srv1
cryptsetup luksHeaderBackup /dev/sde --header-backup-file /root/sde-luks-header.img
chmod 600 /root/sde-luks-header.img
ls -l /root/sde-luks-header.img
cryptsetup luksUUID /root/sde-luks-header.img
cryptsetup luksUUID /dev/sde
umount /srv/vault
cryptsetup close officesafe
cryptsetup status officesafe
cryptsetup open --type luks2 --key-file /root/officesafe.key /dev/sde officesafe
mount /dev/mapper/officesafe /srv/vault
cat /srv/vault/payroll.txt
```

| Command | What it does |
|---|---|
| `luksHeaderBackup /dev/sde --header-backup-file FILE` | copies the header and keyslot area to FILE; it refuses to overwrite a file that exists |
| `cryptsetup luksUUID` | the header's universally unique identifier (UUID): the backup's must match the disk's |
| `cryptsetup close officesafe` | removes the mapper device; it refuses while the file system is mounted, hence `umount` first |
| `open --key-file /root/officesafe.key` | opens with the key file, with no prompt |

```text
root@srv1:~# cryptsetup luksHeaderBackup /dev/sde --header-backup-file /root/sde-luks-header.img
root@srv1:~# chmod 600 /root/sde-luks-header.img
root@srv1:~# ls -l /root/sde-luks-header.img
-rw------- 1 root root 16777216 Dec 26 03:19 /root/sde-luks-header.img
root@srv1:~# cryptsetup luksUUID /root/sde-luks-header.img
17c60b08-c1b7-4e02-b533-32a6fa99fb2e
root@srv1:~# cryptsetup luksUUID /dev/sde
17c60b08-c1b7-4e02-b533-32a6fa99fb2e
root@srv1:~# umount /srv/vault
root@srv1:~# cryptsetup close officesafe
root@srv1:~# cryptsetup status officesafe
/dev/mapper/officesafe is inactive.
root@srv1:~# cryptsetup open --type luks2 --key-file /root/officesafe.key /dev/sde officesafe
root@srv1:~# mount /dev/mapper/officesafe /srv/vault
root@srv1:~# cat /srv/vault/payroll.txt
payroll December: Alice 4100, Ben 3900
```

### What happened

The backup is 16777216 bytes, 16 MiB: the `Metadata area` and `Keyslots area` that luksDump listed (the metadata is stored twice), which together fill exactly the part before the data segment. It is a header and nothing else, which `cryptsetup luksUUID` confirms: the same UUID as `/dev/sde`. Because it was taken after Task 3, it holds slots 1 and 2 only; the setup passphrase can't open it.

After `close`, `cryptsetup status` says `inactive` and exits with code 4: there is no device to describe. The disk is back to what a thief would get: a header and ciphertext. `open --key-file` needed no prompt and no pipe, which is what lets a server unlock a data disk at boot from `/etc/crypttab`, and also why the key file needs the same care as a passphrase.

```quiz
question: "You removed a passphrase that leaked, but a header backup made last month is on a file share. What is still true?"
choices:
  - text: "Anyone with that backup and the leaked passphrase can recover the volume key and read the disk"
    correct: true
    why: "cryptsetup-luksHeaderBackup(8): a backup keeps every keyslot it had. Destroy old backups after a rotation, and make a new one."
  - text: "Nothing: the passphrase was removed from the disk"
    why: "It was removed from the disk's header, not from copies of it."
  - text: "The backup no longer matches the disk, so it is useless"
    why: "The volume key didn't change, so the old header still decrypts the same data."
```

## Summary

- The data is encrypted with one random volume key. Each keyslot holds a copy of that key behind one passphrase or key file, so changing who can open the disk rewrites keyslots and never the data.
- The key derivation function makes each guess cost about two seconds and a set amount of memory. This lab lowers the memory because every lab shares one VM; on a real server, leave the default.
- Formatting writes a new header at the start of the disk. The sectors behind it keep their old contents until something is written over them.
- The file system goes on the mapper device, never on the raw disk. You found the payroll text through the mapper device and not on the disk beneath it.
- To rotate keys, add the new ones first and then remove the old one. You ended with a key file and a recovery passphrase, and the setup passphrase opened nothing.
- Removing a keyslot doesn't change the volume key. Anyone who already copied that key, or an old header with a passphrase that opens it, can still read the disk.
- A damaged header loses the data even if you know the passphrase, so keep a backup of it off the server. Make it after a rotation, and destroy the older ones.
- Closing the device removes the volume key from the kernel's memory. You opened it again with the key file and no prompt, as a server would at boot.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Volume key | The random key, made at format time, that encrypts the disk's data | Two layers of keys |
| Keyslot | A copy of the volume key, encrypted with a key derived from one passphrase or key file | Two layers of keys |
| Key derivation function | The slow calculation that makes each guess at a passphrase expensive; argon2id here | Why opening the disk is slow on purpose |
| Header | The start of the disk, with the settings and the keyslots | Part 1 — Formatting with LUKS2 |
| Data area | Everything after the header, encrypted with the volume key | Part 1 — Formatting with LUKS2 |
| Salt | Random bytes mixed into the derivation, so the same passphrase gives another key on another disk | Part 1 — Formatting with LUKS2 |
| Digest | A check value that tells cryptsetup the key a slot gave is the right one | Part 1 — Formatting with LUKS2 |
| Mapper device | The decrypted view of the disk that opening it creates | Part 2 — Opening the device |
| Key file | A file of random bytes that opens a keyslot without a person | Part 3 — Rotating the keyslots |
| Token | A stored way to unlock without typing, such as a hardware key | Part 3 — Rotating the keyslots |
| Header backup | A copy of the header and keyslots, as sensitive as the disk | Part 4 — The header, and closing |

## Verify

```console
labctl check storage-protect-luks
```

The **Checks** panel runs the same checks.

## Security lens

- Encryption at rest protects a disk that is closed: stolen, sent back under warranty or thrown away. On the running server, `officesafe` is open, and file permissions are what protect the payroll.
- A key file next to the disk it opens protects nothing once the server itself is taken. Real servers keep it on separate media, or use a TPM or a network unlock (`storage-reading-encryption`).
- Notice changes to the header: `cryptsetup luksDump /dev/sde` lists the keyslots in use; a slot you didn't add means someone added a way in.
- Erasing a LUKS disk quickly means destroying its keyslots (`cryptsetup erase`), and every header backup with them.

## Further consideration

1. The office wants the ledger mirror encrypted too. Would you put LUKS on the md array, or an md array on two LUKS devices? What does each choice cost on every write?
2. Why might you keep the recovery passphrase in a sealed envelope in a safe rather than in the password manager the administrators share?

## Reference

- [cryptsetup(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup.8.en.html): passphrase processing for LUKS (a pipe is read to the first newline), the iteration time (Concepts, What's real here)
- [cryptsetup-luksFormat(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-luksFormat.8.en.html): `--type`, `--batch-mode`, `--pbkdf-memory` as a maximum lowered by the benchmark and physical memory, the benchmark's 64 MiB to 1 GiB range, defaults in `cryptsetup --help` (Concepts, Part 1); `cryptsetup --help`: this build's defaults, measured on `srv1`
- [cryptsetup-luksDump(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-luksDump.8.en.html) (Parts 1 and 3)
- [cryptsetup-open(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-open.8.en.html), [cryptsetup-status(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-status.8.en.html) and [cryptsetup-close(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-close.8.en.html): `/dev/mapper/NAME`, `--test-passphrase`, `--key-file` (Parts 2 to 4)
- [cryptsetup-luksAddKey(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-luksAddKey.8.en.html) and [cryptsetup-luksRemoveKey(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-luksRemoveKey.8.en.html): where the old and new keys come from, 32 keyslots in LUKS2, the warning about the last keyslot (Part 3)
- [cryptsetup-luksHeaderBackup(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-luksHeaderBackup.8.en.html): what the backup holds and why it stays sensitive (Part 4)
- [cryptsetup-erase(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-erase.8.en.html) and [cryptsetup-reencrypt(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-reencrypt.8.en.html): wiping the keyslots, and re-encrypting the data with a new volume key (Part 3 quiz, Security lens)
- [cryptsetup-benchmark(8)](https://manpages.debian.org/trixie/cryptsetup-bin/cryptsetup-benchmark.8.en.html): `--pbkdf`, `--pbkdf-memory`, `--iter-time` (the Experiments tab's run)
- [LUKS2 on-disk format specification](https://gitlab.com/cryptsetup/LUKS2-docs): keyslots, the anti-forensic splitter's stripes, digests and tokens (Parts 1 and 3)
- [An anti-forensic, two level, and iterated key setup scheme](https://clemens.endorphin.org/TKS1-draft.pdf), Clemens Fruhwirth, draft, 2004: §2, why a generated key sits between the passphrase and the data (Concepts)
- [cryptsetup FAQ](https://gitlab.com/cryptsetup/cryptsetup/-/wikis/FrequentlyAskedQuestions): 5.3 old data on a new container, 5.7 a lost header, 5.8 salts, 5.10 the length of the wait, 5.19 solid-state drives, 10.4 secrets that need no slow derivation (Concepts, Parts 1, 3 and 4)
- [RFC 9106](https://www.rfc-editor.org/rfc/rfc9106.html), Argon2, §4: the setting for machines with little memory (Concepts)
- [cryptsetup 2.0.0 release notes](https://cdn.kernel.org/pub/linux/utils/cryptsetup/v2.0/v2.0.0-ReleaseNotes): why the volume key moved to the kernel keyring (Part 2)
- [NIST SP 800-38E](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-38e.pdf), Morris Dworkin, 2010: the cipher mode protects secrecy, not integrity (Part 2)
- [lvm(8)](https://manpages.debian.org/trixie/lvm2/lvm.8.en.html): `DM_DISABLE_UDEV`, the device-mapper library makes its own nodes (What's real here)
- [dd(1)](https://manpages.debian.org/trixie/coreutils/dd.1.en.html), [grep(1)](https://manpages.debian.org/trixie/grep/grep.1.en.html) (`-a`, `-c`) and [sync(1)](https://manpages.debian.org/trixie/coreutils/sync.1.en.html) (Parts 2 and 3)
- Measured on `srv1`: every output above (all Parts)
