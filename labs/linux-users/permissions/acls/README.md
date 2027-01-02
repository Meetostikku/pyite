# Access control lists

## Introduction

**What it is.** A mode has room for one owner, one group and everyone else. An **access control list (ACL)** is a list of extra entries attached to a file, each giving rights to one more named user or group, on top of the mode (acl(5)).

**The problem before ACLs.** Andreas Grünbacher of SuSE Labs, who described the Linux implementation in 2003, calls the owner, group and others model "extremely simple" and enough for most needs. Beyond them, administrators used workarounds, each with a cost: group setups that didn't match how the organization was really arranged, group changes that only root could make, and setuid-root helper programs that a bug could turn against the system ([Grünbacher, 2003](https://www.usenix.org/legacy/events/usenix03/tech/freenix03/full_papers/gruenbacher/gruenbacher_html/main.html)). An ACL lets the owner of a file add an auditor directly.

**Where it came from.** Linux's ACLs follow a draft of the Portable Operating System Interface (POSIX) standard, 1003.1e draft 17 (acl(5)), and that draft never became a standard. Grünbacher's paper tells the story. A working group set out to add security extensions to POSIX: ACLs, auditing, capabilities, mandatory access control and information labels. It later found that standardizing all of these "was too ambitious a goal", and its sponsorship was withdrawn in January 1998. Draft 17 was then made public, and Linux followed it: ACL support entered the kernel in version 2.5.46, in November 2002 ([Grünbacher, 2003](https://www.usenix.org/legacy/events/usenix03/tech/freenix03/full_papers/gruenbacher/gruenbacher_html/main.html)).

**Where this lab fits.** This is the third lab of the series `users-permissions`. It works on the folders of `users-permissions-modes` and `users-permissions-umask-special`, and `users-permissions-limits` comes next. The primer `users-primer` first named the limit of one owner and one group that ACLs get around.

## Before you start

- `users-permissions-umask-special`: setgid on `/srv/finance`, and the umask, which takes bits away from new files.
- `users-permissions-modes`: the three classes, and the `chmod -R` you ran on `/srv/reports`. This lab works on the same folders, so do both labs first.

## Scenario

Two people need access that the owner, group and others of a mode can't give them:

- **Dave**, the auditor, must read the finance team's files for a month. He must not be able to change them, and he must not join the team.
- **Bob**, who isn't in `finance`, was given the right to edit the sales forecast. Since the reports were handed over in lab `users-permissions-modes`, he gets "Permission denied".

In this lab you give Dave his access with an access control list, find out what happened to Bob's, and make new finance files open to Dave by themselves.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

> **What's real here.** The access control lists and every check on them are real: `srv1` is a container, but the kernel making the checks is the real Linux kernel of the lab's virtual machine (VM), and the file system under `srv1` stores the lists. Your terminal on `srv1` is a root shell, so the commands use `su - NAME -c '…'` to act as Dave, Bob or Alice. Bob's entry on the forecast was set up before the lab started, to stand in for "a colleague gave him access last month".

## Concepts for this lab

### One group is not always enough

A mode has room for exactly one owner and one group. Try to write "the finance team may write, the auditor may read, nobody else may do anything" as a mode. The auditor would need a second group with different rights, and a mode has no place for one.

An **access control list (ACL)** has room. It is a list of entries attached to a file, each giving rights to one user or one group, on top of the mode (acl(5)). Think of the mode as a door sign with three lines, and the ACL as extra names added below it.

### The entries of an ACL

Linux's ACLs follow a draft of the POSIX standard, 1003.1e draft 17 (acl(5)). The draft never became a standard (see Introduction).

`getfacl FILE` prints a file's ACL, one entry per line (getfacl(1)):

| Entry | Example | Meaning |
|---|---|---|
| `user::` | `user::rw-` | the owner: the same bits as the mode's owner set |
| `user:NAME:` | `user:dave:r--` | a **named user** |
| `group::` | `group::rw-` | the file's group |
| `group:NAME:` | `group:alpha:r--` | a **named group** |
| `mask::` | `mask::rw-` | the most any named entry or the group entry may give |
| `other::` | `other::---` | everyone else: the mode's others set |

The entries with an empty name (`user::`, `group::`, `other::`) are the mode you already know, written as a list. Named users and named groups are the new part.

Three `setfacl` options change a list (setfacl(1)):

- `setfacl -m u:dave:r FILE` **m**odifies: it adds or changes Dave's entry;
- `setfacl -x u:dave FILE` removes Dave's entry;
- `setfacl -b FILE` removes all extra entries.

In `ls -l`, a `+` after the mode means the file has more than the three classic entries.

### The mask: one limit for every extra entry

**The idea.** The mask is a ceiling for the extra entries. An entry may list `rw-`, but if the mask is `r--`, that entry gives only `r--`.

**The detail.** The mask caps the named users, the named groups and the group entry. Each gets only the bits it lists *and* the mask lists. `getfacl` prints `#effective:` next to an entry the mask cuts.

**The catch.** Once a file has an ACL, `ls -l` and `chmod` show and change the *mask* in the group's place, not the group entry (acl(5), "Correspondence between ACL entries and file permission bits"). So a person or a program that runs `chmod g-w` on such a file lowers the mask, and with it every extra entry. Part 2 meets this.

### How the check changes

With an ACL, the kernel's order from lab `users-permissions-modes` gains steps (acl(5), "Access check algorithm"):

1. the owner: `user::`;
2. a named user entry matching the process: that entry, masked;
3. the file's group or a named group matching any of the process's groups: allowed if any of them, masked, gives the access asked for;
4. otherwise `other::`.

As before, the first step that matches decides.

## Part 1 — A named user entry

### The idea

Dave needs to read every file in `/srv/finance` and to list the folder. That is `r` on the files, and `r` and `x` on the folder (lab `users-permissions-modes`), and nothing more.

### See it

Print the ACLs of the folder and of one file in it, then try to read the file as Dave:

```bash on:srv1
getfacl /srv/finance /srv/finance/budget.ods
su - dave -c 'cat /srv/finance/budget.ods'
```

```text
# file: srv/finance
# owner: root
# group: finance
# flags: -s-
user::rwx
group::rwx
other::---

# file: srv/finance/budget.ods
# owner: alice
# group: finance
user::rw-
group::rw-
other::---
cat: /srv/finance/budget.ods: Permission denied
```

Neither has extra entries yet, so `getfacl` prints just the mode in ACL form:

- the folder is `rwxrwx---` (owner `root`, group `finance`);
- `flags: -s-` is the setgid bit from lab `users-permissions-umask-special`;
- the file is `rw-rw----` (owner `alice`, group `finance`);
- Dave is neither owner nor in `finance`, so he is "others", with `---`, and `cat` is refused.

`getfacl` also prints `Removing leading '/' from absolute path names`. It drops the leading `/` so that its output can be fed back to `setfacl --restore` anywhere; `-p` keeps the slash.

The card shows the check for Dave once Task 1 has given him entries. A file is reached through its folder, so the kernel checks the folder first.

```show
title: "dave reads budget.ods with an ACL entry"
text: "Step through the kernel's check for dave once he has entries on the folder and the file."
simplifies: "The mask is rwx on the folder and rw- on the file here, so it cuts nothing for dave; Part 2 shows it cutting."
stage:
  nodes:
    dave: {at: [60, 130], icon: "🧑", label: "dave"}
    dir: {at: [300, 50], icon: "📁", label: "/srv/finance"}
    file: {at: [300, 210], icon: "📄", label: "budget.ods"}
  links:
    - dave-dir
    - dir-file
tables:
  "the check":
    columns: [object, "owner?", named user entry, result]
    rows: []
simulate:
  - caption: "dave opens /srv/finance/budget.ods. First the folder: he is not the owner, and there is an entry user:dave:r-x. Its x lets him pass through."
    send: [{from: dave, to: dir, label: "search", color: "#1c7ed6"}]
    tables: {"the check": {set: [["/srv/finance", "no", "user:dave:r-x", "x allowed"]]}}
  - caption: "Then the file: not the owner; user:dave:r-- matches, so the group and others entries are never looked at."
    send: [{from: dir, to: file, label: "open for read", color: "#2b8a3e"}]
    tables: {"the check": {set: [["budget.ods", "no", "user:dave:r--", "read allowed"]]}}
  - caption: "Writing would need w in his entry. It has none, so an attempt to change the file is refused."
    ports: {file:dir: {text: "write: denied", tone: bad}}
  - caption: "Outcome: dave may read without joining finance and without changing the mode. His own entry decided both answers."
```

**Predict.** `setfacl -R -m u:dave:rX /srv/finance` gives Dave `X`, as `chmod` would. Which items will get `r-x` and which `r--`?

**Task 1.** Give Dave read access to the folder and everything in it, then check what he can and can't do:

```bash on:srv1
setfacl -R -m u:dave:rX /srv/finance
getfacl /srv/finance/budget.ods
ls -l /srv/finance
su - dave -c 'cat /srv/finance/budget.ods; echo x >> /srv/finance/budget.ods; touch /srv/finance/new'
```

- `-R` applies the change to the folder and everything under it.
- `-m u:dave:rX` adds the entry `user:dave` with `r`, and `X`: execute only on folders (and on files that already have an `x`), as with `chmod`.
- As Dave, the last line tries three things: read the file, append to it, and create a new file.

### What happened

```text
user::rw-
user:dave:r--
group::rw-
mask::rw-
other::---
-rw-rw----+ 1 alice finance 36 Dec 15 16:40 budget.ods
Budget 2026
rent,24000
staff,310000
-bash: line 1: /srv/finance/budget.ods: Permission denied
touch: cannot touch '/srv/finance/new': Permission denied
```

**The ACL.** `X` gave the folder `r-x` and the file `r--`, as with `chmod`. `setfacl` also added a `mask::` entry. It set the mask to the union of the group entry and the named entries (`rw-` and `r--` give `rw-`), so that nothing is cut by surprise.

**The listing.** `ls -l` now shows the `+`.

**Dave's three tries.** He matched his named entry. He could read the file (the three budget lines), but not append to it (the `-bash` line), and couldn't create a file, because his entry on the folder has no `w`.

**His groups.** They didn't change: `id dave` still shows no `finance`. So anything else the team has stays closed to him.

```quiz
question: "dave has user:dave:r-- on a file whose others entry is rw-. Can dave write to it?"
choices:
  - text: "No: his named entry matches first, and it has no w"
    correct: true
    why: "As with the classes, the first matching entry decides; others is used only when nothing else matches."
  - text: "Yes: others has rw-, and that applies to everyone"
    why: "others applies only to those who match no owner, named user or group entry."
  - text: "Only if the mask has w"
    why: "The mask can only cut what his entry gives; his entry gives no w."
```

## Part 2 — The mask

### The idea

Bob's entry on the forecast still says `rw-`, yet he can't write. Something cut it, and `getfacl` says what.

**Predict.** In lab `users-permissions-modes` you ran `chmod -R u=rwX,go=rX /srv/reports`. Which ACL entry did the `go=r` part change on `forecast.ods`?

Print the forecast's ACL and try Bob's change:

```bash on:srv1
getfacl /srv/reports/forecast.ods
su - bob -c 'echo "Forecast 2026: 5600" > /srv/reports/forecast.ods'
```

```text
# file: srv/reports/forecast.ods
# owner: carol
# group: finance
user::rw-
user:bob:rw-	#effective:r--
group::rw-	#effective:r--
mask::r--
other::r--
-bash: line 1: /srv/reports/forecast.ods: Permission denied
```

Read it from the bottom up. The mask is `r--`. Bob's entry lists `rw-`, but the `#effective:r--` beside it says that only `r--` counts. The group entry is cut the same way. So Bob may read but not write, and the write is refused.

```show
title: "How chmod g=r cut bob's entry"
text: "Step through the forecast's access control list (ACL) as lab users-permissions-modes left it, bob's refused write, and the mask raised again."
simplifies: "getfacl's three header lines are shown once; later listings keep only the entries that changed."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-permissions-acls Part 2 and Task 2 on srv1, Debian 13"}
simulate:
  - caption: "The forecast has an ACL, so the group's place in its mode is the ceiling for every extra entry: the mask. The chmod go=rX of lab users-permissions-modes set that mask to r--. Bob's entry still lists rw-, but getfacl adds what it really gives."
    run:
      cmd: getfacl /srv/reports/forecast.ods
      out: |
        # file: srv/reports/forecast.ods
        # owner: carol
        # group: finance
        user::rw-
        user:bob:rw-	#effective:r--
        group::rw-	#effective:r--
        mask::r--
        other::r--
      hl: {"mask::r--": bad, "#effective:r--": warn}
  - caption: "Bob tries to write. His own entry (user:bob) matches him, and the mask cuts its w, so the kernel refuses."
    run:
      cmd: |-
        su - bob -c 'echo "Forecast 2026: 5600" > /srv/reports/forecast.ods'
      out: "-bash: line 1: /srv/reports/forecast.ods: Permission denied"
      hl: {"Permission denied": bad}
  - caption: "Raise the mask to rw-. Nobody touches bob's entry; the #effective: comments are gone because the mask now cuts nothing."
    run:
      cmd: setfacl -m m::rw /srv/reports/forecast.ods; getfacl /srv/reports/forecast.ods
      out: |
        user:bob:rw-
        group::rw-
        mask::rw-
      hl: {"mask::rw-": ok}
  - caption: "ls -l shows rw- in the group's place again: on a file with an ACL, that place is the mask. The + says there are more entries."
    run:
      cmd: ls -l /srv/reports/forecast.ods
      out: "-rw-rw-r--+ 1 carol finance 20 Dec 15 16:40 /srv/reports/forecast.ods"
      hl: {"-rw-rw-r--+": info}
  - caption: "Bob's write goes through, and cat prints the new forecast. His entry gave what it said once the mask allowed it."
    run:
      cmd: |-
        su - bob -c 'echo "Forecast 2026: 5600" > /srv/reports/forecast.ods; cat /srv/reports/forecast.ods'
      out: "Forecast 2026: 5600"
      hl: {"Forecast 2026: 5600": ok}
```

**Task 2.** Raise the mask so that Bob's entry gives what it says, and check. `m::rw` is short for the entry `mask::rw-`:

```bash on:srv1
setfacl -m m::rw /srv/reports/forecast.ods
getfacl /srv/reports/forecast.ods
ls -l /srv/reports/forecast.ods
su - bob -c 'echo "Forecast 2026: 5600" > /srv/reports/forecast.ods; cat /srv/reports/forecast.ods'
```

### What happened

```text
user:bob:rw-
group::rw-
mask::rw-
-rw-rw-r--+ 1 carol finance 20 Dec 15 16:40 /srv/reports/forecast.ods
Forecast 2026: 5600
```

**The ACL.** The `#effective:` comments are gone, because the mask now cuts nothing.

**The listing.** `ls -l` shows `rw-` in the group's place again. On a file with an ACL, that place *is* the mask.

**Bob.** His write went through, and `cat` printed the new forecast.

**Why the mask exists.** It lets old tools, which only know `chmod`, still narrow access. `chmod g-w` takes `w` from everyone with an extra entry at once, without knowing who they are. The price is this lab's surprise: a `chmod -R` that quietly cuts ACL entries. When an entry seems to be ignored, look at `getfacl` and its `#effective:` comments.

Grünbacher's paper gives the designers' reason in the same terms: the mask is "needed to ensure compatibility with legacy POSIX.1 applications" ([Grünbacher, 2003](https://www.usenix.org/legacy/events/usenix03/tech/freenix03/full_papers/gruenbacher/gruenbacher_html/main.html)). Named users and groups may be granted rights the owning group lacks. The paper calls the group class permissions the upper bound of what any entry in that class grants, and says that with an extended ACL the group permission bits map to the mask. That is what chmod and older programs see in the group's place.

This lab's own reading of why that helps: the bits an old program reads never understate what the extra entries allow. The mask also limits entries without deleting them. The paper adds that this ensures traditional tools like compilers, which can create files with restricted permissions and mark them executable later, interact well with ACLs ([Grünbacher, 2003](https://www.usenix.org/legacy/events/usenix03/tech/freenix03/full_papers/gruenbacher/gruenbacher_html/main.html)).

```quiz
question: "A file shows user:bob:rwx #effective:r-x. What do you change so bob gets rwx?"
choices:
  - text: "The mask, with setfacl -m m::rwx"
    correct: true
    why: "The entry already lists rwx; the mask is what removes w."
  - text: "chmod o+w on the file"
    why: "Bob matched his named entry, so others is never used for him, and o+w would let everyone else write."
  - text: "Add bob to the file's group"
    why: "The group entry is cut by the same mask, so he would still get r-x."
```

## Part 3 — Default ACLs

### The idea

Dave's entries are on the files that exist today. A file made tomorrow gets its mode from the umask, and no entry for Dave.

A **default ACL** on a folder fixes that. It is a template: every new file and folder inside gets it as its own ACL, and new folders also inherit the template itself (acl(5), "Object creation and default ACLs"). A folder can carry both kinds: its ordinary ACL, which guards the folder, and a default ACL, which only shapes what is made in it.

```show
title: "A new file in a folder with a default ACL"
text: "Step through alice making a file in /srv/finance before and after setfacl -d gives the folder a default ACL, the entries new files inherit."
simplifies: "getfacl's owner and group header lines are left out of the two file listings."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-permissions-acls Task 3 on srv1, Debian 13"}
simulate:
  - caption: "alice makes march.txt while the folder has no default ACL. Her umask decides its mode."
    run:
      cmd: su - alice -c 'touch /srv/finance/march.txt'
  - caption: "Give the folder a default entry for dave. You named one entry; setfacl -d filled in the rest of the default from the folder's mode."
    run:
      cmd: setfacl -d -m u:dave:rX /srv/finance; getfacl -p /srv/finance | grep default
      out: |
        default:user::rwx
        default:user:dave:r-x
        default:group::rwx
        default:mask::rwx
        default:other::---
      hl: {"default:user:dave:r-x": info}
  - caption: "alice makes april.txt, after the change."
    run:
      cmd: su - alice -c 'touch /srv/finance/april.txt'
  - caption: "march.txt came from alice's umask 027: no entry for dave, and group r--. A default never changes files that already exist."
    run:
      cmd: getfacl -p /srv/finance/march.txt /srv/finance/april.txt
      out: |
        # file: /srv/finance/march.txt
        user::rw-
        group::r--
        other::---
      hl: {"group::r--": warn}
  - caption: "april.txt took the default ACL instead of the umask: dave's entry, and a group that may write. touch asked for 666, so no x survives: the mask is rw-, and dave's r-x gives r--."
    run:
      out: |
        # file: /srv/finance/april.txt
        user::rw-
        user:dave:r-x	#effective:r--
        group::rwx	#effective:rw-
        mask::rw-
        other::---
      hl: {"user:dave:r-x": ok, "mask::rw-": info}
```

**Predict.** Alice's umask is `027`, which would leave the group only `r--`. Which will win for a new file: the umask or the folder's default ACL?

**Task 3.** Make a file as Alice, set a default entry for Dave on `/srv/finance`, make another, and compare:

```bash on:srv1
su - alice -c 'touch /srv/finance/march.txt'
setfacl -d -m u:dave:rX /srv/finance
getfacl -p /srv/finance | grep default
su - alice -c 'touch /srv/finance/april.txt'
getfacl -p /srv/finance/march.txt /srv/finance/april.txt
```

- `setfacl -d` works on the folder's **d**efault ACL instead of its own.
- `getfacl -p` keeps the leading `/`; `grep default` keeps only the default entries.

### What happened

```text
default:user::rwx
default:user:dave:r-x
default:group::rwx
default:mask::rwx
default:other::---
# file: /srv/finance/march.txt
user::rw-
group::r--
other::---
# file: /srv/finance/april.txt
user::rw-
user:dave:r-x	#effective:r--
group::rwx	#effective:rw-
mask::rw-
other::---
```

**The default.** You gave one entry; `setfacl -d` filled in the rest of the default from the folder's mode (`rwx` owner, `rwx` group, `---` others).

**march.txt.** It was made the old way, from Alice's umask: no Dave, and group `r--`.

**april.txt.** It took the default ACL: Dave's entry, and a group that may write (effective `rw-`), although Alice's umask would have removed the group's `w`. When a folder has a default ACL, the umask is not used (acl(5)). The program's requested mode (`666` from `touch`) still is. That is why the mask came out `rw-`, and why Dave's `x` is cut, leaving him `r--`.

**Old files.** `march.txt` still needs Task 1's `setfacl -R` to be readable by Dave: defaults never change existing files.

```quiz
question: "A folder has a default ACL. A program creates a file in it asking for mode 600. Does the file's group get any rights?"
choices:
  - text: "No: the requested 600 caps the result, and the mask becomes ---"
    correct: true
    why: "The default ACL replaces the umask, not the program's own request."
  - text: "Yes: the default ACL's group entry is copied as it is"
    why: "It is copied, but the requested mode limits the mask, which cuts it."
  - text: "Yes: default ACLs override everything"
    why: "They replace the umask only."
```

## Summary

- A mode has room for one owner and one group. An ACL adds entries for more named users and groups.
- The kernel checks the owner first, then a named user entry, then the groups, then others. As with the classes, the first step that matches decides.
- You gave Dave read access to the finance folder without adding him to the team, and proved that he still can't write.
- The mask caps every entry except the owner's and others'. An entry gives only the bits that both it and the mask list.
- On a file with an ACL, the group's place in the mode is the mask, so chmod changes the mask. That is how an earlier chmod cut Bob's entry, and you raised the mask to restore it.
- A default ACL on a folder is a template for what is made in it later. It never changes files that already exist.
- Where a folder has a default ACL, the umask isn't used, but the mode the program asks for still limits the result.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Access control list (ACL) | A list of entries on a file, on top of its mode | One group is not always enough |
| Named user entry | An entry that gives rights to one user | The entries of an ACL |
| Named group entry | An entry that gives rights to one more group | The entries of an ACL |
| Mask | The most that any named entry or the group entry may give | The mask: one limit for every extra entry |
| Effective rights | What an entry really gives once the mask has cut it | The mask: one limit for every extra entry |
| Default ACL | A folder's template for the ACLs of new files and folders inside it | Part 3 |

## Verify

```console
labctl check users-permissions-acls
```

## Security lens

- ACL entries are invisible in a plain `ls -l` except for the `+`. Notice them: `getfacl -R -s -p /srv` prints only the files that have extra entries.
- A forgotten named entry outlives the reason for it, such as an auditor's month. Give temporary access a review date, and remove it with `setfacl -x u:dave`.
- Copies and backups can drop ACLs: `cp` keeps them only with `-a` or `--preserve=all`, and `tar` only with `--acls`. A restore without them silently changes who may read what.
- `chmod` on a file with an ACL changes the mask, which cuts every extra entry at once. Narrowing access in an emergency that way is fine; just know it does.

## Further consideration

1. When would you rather make a group `auditors` and give it a named group entry, than add each auditor as a named user?
2. A file system mounted without ACL support, or copied to one, keeps only the mode. Which of this lab's three fixes would survive, and which would be lost?

## Reference

- [acl(5)](https://man7.org/linux/man-pages/man5/acl.5.html): entry types, the mask, the access check algorithm, the correspondence with the mode bits, and object creation with default ACLs replacing the umask (Concepts, Parts 1 to 3)
- Andreas Grünbacher, ["POSIX Access Control Lists on Linux"](https://www.usenix.org/legacy/events/usenix03/tech/freenix03/full_papers/gruenbacher/gruenbacher_html/main.html), SuSE Labs, USENIX 2003: the limits of the traditional model and its workarounds, the POSIX 1003.1e working group and its withdrawal in January 1998, draft 17, Linux 2.5.46 in November 2002, and why the mask exists (Introduction, Part 2)
- [setfacl(1)](https://man7.org/linux/man-pages/man1/setfacl.1.html): `-m`, `-x`, `-b`, `-d`, `-R`, `X` and the mask being recalculated (Parts 1 to 3)
- [getfacl(1)](https://man7.org/linux/man-pages/man1/getfacl.1.html): the output format, `#effective:`, `-p`, `-s` and `-R` (Parts 1 and 2)
- [cp(1)](https://man7.org/linux/man-pages/man1/cp.1.html) and [GNU tar manual, extended attributes](https://www.gnu.org/software/tar/manual/html_node/Extended-File-Attributes.html): keeping ACLs in copies and archives (Security lens)
