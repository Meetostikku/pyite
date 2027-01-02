# Objects and one atomic reload

## Introduction

**What objects are, and the problem they solve.** A rule that spells out an address works until the
address changes or a second server joins it. Then every rule that holds the number has to be edited,
and the one that is missed opens or breaks a flow nobody notices. An **object** names an address, a
range or a service once, and rules use the name; one edit in one place changes them all, and a
reviewer reads who and what instead of numbers.

**Where it came from.** `firewall-primer` tells how firewalls began and `firewall-policy-zones`
built this lab's six zones. Sets, the objects of nftables, did not start with nftables. Jozsef Kadlecsik's ipset, itself based on an earlier tool, added
sets beside iptables so that one rule could match a whole collection ([ipset
project](https://ipset.netfilter.org/)). nftables put them inside: the commit that added it, by
Patrick McHardy in October 2013, already carried a set infrastructure that works with any type of
data ([kernel commit
96518518cc41](https://github.com/torvalds/linux/commit/96518518cc417bb0a8c80b9fb736202e28acdf96)).

**Where this lab fits.** This is the second lab of the `policy` series. It starts from the policy
`firewall-policy-zones` built, rebuilds it from named sets, and keeps it in one file that loads as
one transaction. The next lab, `firewall-policy-order`, changes that file and puts its rules in
order.

## Before you start

- `firewall-policy-zones`: `fw1`'s six zones and its eight zone-pair chains. This lab starts from
  that policy.
- `security-firewalls-zones` used named sets once; here every address and port becomes an object.

## Scenario

`fw1` filters between six zones, among them a demilitarized zone (DMZ) for the public web server.
The application team is adding servers next to `app1`: the business app will run on
`192.168.5.10` to `192.168.5.19`. A second administrator host, `192.168.6.20`, is coming to
the management zone; it logs in with Secure Shell (SSH) on Transmission Control Protocol (TCP) port 22.

In the policy you built, `192.168.5.10` is written into four rules and
`192.168.6.10` into two. Every new server would mean editing four rules, and missing one would
open or break a flow nobody notices until a test fails. You rebuild the policy from objects and keep
it in one file that loads as one transaction.

## Concepts for this lab

### Objects: name it once, use it everywhere

An **object** is a name for an address, a range, a port or a combination of them. Rules then say
*who* and *what* by name: `ip daddr @app_servers` instead of `ip daddr 192.168.5.10`. Adding a
server becomes one edit in one place, and a reviewer reads "staff reach the app servers" instead
of decoding numbers. Commercial firewalls call these address objects, address groups and service
objects; `firewall-primer` maps the names.

nftables has one kind of object for all of them, the **named set**: a list of values of one
**type**, stored once in the table and looked up in a single step however many elements it has.

A set can hold any type of data, so one mechanism here covers addresses, ports and pairs of both. The
type matters, since it is what lets nft refuse a port in a list of addresses. The Introduction tells
where sets came from.

| Set | `type` | Holds | Used as |
|---|---|---|---|
| `dmz_public` | `ipv4_addr` | `192.168.2.10` | `ip daddr @dmz_public` |
| `app_servers` | `ipv4_addr` with `flags interval` | `192.168.5.10-192.168.5.19` | `ip daddr @app_servers` |
| `web_services` | `inet_service` (a port) | `80, 443` | `tcp dport @web_services` |
| `admin_access` | `ipv4_addr . inet_service` | `192.168.6.10 . 22` | `ip saddr . tcp dport @admin_access` |

`flags interval` lets a set hold ranges and prefixes, not only single values. The last one is a
**concatenation**: each element is an address *and* a port joined by `.`, and the rule matches only
when both match the same element. It says "this host may use this service", which two separate sets
can't: a set of hosts and a set of ports would let every host use every port.

### One file, one transaction

`nft -f FILE` reads the whole file and applies it as **one transaction**: either every line takes
effect or none does. `nft -c -f FILE` (`-c` is `--check`) parses and checks it against the kernel
without changing anything. Together they give a safe change routine: edit the file, check it, load
it. If the file has a mistake, the running rule set stays exactly as it was: no window in which
half the old rules are gone and half the new ones aren't there yet.

This matters most at the worst moment. Imagine a script that types rules one by one over a remote
session. If line 40 has a mistake, the firewall is left with 39 rules of a new policy and none of
the old one, and the rule that allowed your own session may be among the missing. With a transaction
there is no such in-between state for a packet, or for you, to fall into.

Think of a printer that checks every page is there before it prints the book. A missing page means no
book, not half a book. Where it stops: a correct file with the *wrong* rules loads just as happily,
so the flow grid still has to run after each change.

<details class="deeper"><summary>Going deeper: how the kernel swaps rule sets in one step</summary>

The kernel doesn't edit the rules packets are using. Instead, every rule carries two small marks:
is it active now, and will it be active in the next generation? Loading a file adds the new rules
marked "next only" and marks the old ones "now only". Packets keep using the current generation
throughout.

The commit at the end of the batch flips a single bit, the generation cursor, and from then on the
second mark is the one that counts. If the batch has an error, or its end message never arrives,
everything is undone and the bit never flips ([kernel commit
0628b123c96d](https://github.com/torvalds/linux/commit/0628b123c96d126e617beb3b4fd63b874d0e4f17),
Pablo Neira Ayuso, October 2013).

</details>

The file starts with `table ip fw` then `delete table ip fw`, so it replaces the whole table and
the file is the single source of truth. A rule typed by hand at the prompt disappears at the next
load, which is what you want: changes go through the file.

## Part 1 — Rules from objects

```show
title: One rule, one set, ten servers
text: Simulated. A set is looked up in one step; the rule doesn't grow as servers are added.
start:
  ports:
    fw1:eth3: {text: staff, tone: info}
    fw1:eth5: {text: servers, tone: info}
tables:
  "fw1: set app_servers":
    columns: [element]
    rows:
      - ["192.168.5.10-192.168.5.19"]
  "fw1: chain staff_to_servers":
    columns: [rule]
    rows:
      - ["ip daddr @app_servers tcp dport 443 accept"]
simulate:
  - caption: staff1 opens app1 (192.168.5.10) on TCP 443. The destination is inside the range in app_servers, so the one rule accepts it.
    send:
      - {path: [staff1, fw1, app1], label: "SYN :443", color: "#e8590c"}
  - caption: staff1 tries app1 on TCP 22. The address matches the set but the port doesn't match the rule, so the chain returns and the drop policy ends it.
    send:
      - {from: staff1, to: fw1, label: "SYN :22", color: "#c92a2a", drop: "no rule accepts TCP 22"}
```

**Predict.** How many rules mention `192.168.5.10` today? Find them:

```bash on:fw1
nft list table ip fw | grep -c 192.168.5.10
```

```text
4
```

**Task 1.** Write the whole policy to `/root/policy/fw1.nft` with objects, check it and load it:

```bash on:fw1
mkdir -p /root/policy
cat > /root/policy/fw1.nft <<'NFT'
#!/usr/sbin/nft -f
# fw1's policy: the whole of table ip fw. Load with: nft -f /root/policy/fw1.nft
table ip fw
delete table ip fw
table ip fw {
  # Objects: who and what, named once
  set dmz_public {
    type ipv4_addr
    elements = { 192.168.2.10 }
  }
  set app_servers {
    type ipv4_addr
    flags interval
    elements = { 192.168.5.10-192.168.5.19 }
  }
  set web_services {
    type inet_service
    elements = { 80, 443 }
  }
  set admin_access {
    type ipv4_addr . inet_service
    elements = { 192.168.6.10 . 22 }
  }

  # One chain per allowed zone pair
  chain outside_to_dmz {
    ip daddr @dmz_public tcp dport @web_services accept
    ip daddr @dmz_public udp dport 53 accept
  }
  chain dmz_to_servers {
    ip saddr @dmz_public ip daddr @app_servers tcp dport 443 accept
  }
  chain staff_to_outside {
    tcp dport 443 accept
    icmp type echo-request accept
  }
  chain staff_to_servers {
    ip daddr @app_servers tcp dport 443 accept
  }
  chain guest_to_outside {
    tcp dport @web_services accept
  }
  chain servers_to_outside {
    ip saddr @app_servers tcp dport 443 accept
  }
  chain mgmt_to_dmz {
    ip saddr . tcp dport @admin_access accept
  }
  chain mgmt_to_servers {
    ip saddr . tcp dport @admin_access accept
  }
  map zones {
    type devgroup . devgroup : verdict
    elements = {
      "outside" . "dmz" : jump outside_to_dmz,
      "dmz" . "servers" : jump dmz_to_servers,
      "staff" . "outside" : jump staff_to_outside,
      "staff" . "servers" : jump staff_to_servers,
      "guest" . "outside" : jump guest_to_outside,
      "servers" . "outside" : jump servers_to_outside,
      "mgmt" . "dmz" : jump mgmt_to_dmz,
      "mgmt" . "servers" : jump mgmt_to_servers
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid drop
    ct state established,related accept
    iifgroup . oifgroup vmap @zones
  }
}
NFT
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
nft list set ip fw app_servers
```

```text
table ip fw {
	set app_servers {
		type ipv4_addr
		flags interval
		elements = { 192.168.5.10-192.168.5.19 }
	}
}
```

`&&` runs the load only if the check passed. `nft list set ip fw NAME` prints one set. To ask
whether one value is in a set, `nft get element ip fw app_servers { 192.168.5.12 }` prints the
element that contains it, or `Error: Could not process rule: No such file or directory` if none
does. Run every grid from **Tests**: each should still end `0 mismatches`.

### What happened

The policy does what it did before, and `nft list table ip fw | grep -c 192.168.5.10` now prints
`1`: the address is written once, in the set. The guest rule reuses `web_services`, so if the business ever drops
plain Hypertext Transfer Protocol (HTTP), one element changes for the DMZ and the guests together. That can be a trap as well as
a help: share an object only when the things it serves really must change together.

```quiz
question: "A rule says ip saddr @mgmt_hosts tcp dport @admin_ports accept, with two hosts and two ports in the sets. Why is that weaker than one concatenated set?"
choices:
  - text: "Every host in the first set may use every port in the second, even pairs nobody asked for"
    correct: true
    why: "Two sets match independently; a concatenated set lists only the host-and-port pairs that are allowed."
  - text: "nftables can't look up two sets in one rule"
    why: "It can; the rule is valid. The problem is what it allows."
  - text: "It is slower, because each set needs its own transaction"
    why: "Lookups are per packet and both are single steps; transactions are about loading rules."
```

## Part 2 — Changing the policy safely

**Predict.** You load a copy of the file with one typo. What is left of the running rule set?

```show
title: A broken file changes nothing
text: "The running set from Part 1, then a check of a copy with one typo in it."
simplifies: "The sed that makes the broken copy is left out (it is the next command block); the error's last words, in table ip ‘fw’?, are cut (…)."
scene: {type: terminal, host: "fw1", prompt: "#", from: "firewall-policy-objects, Tasks 1-2: nft on fw1 (this README)"}
simulate:
  - caption: "The running rule set after Task 1: the ten app servers are one object, a set holding one range of addresses."
    run:
      cmd: nft list set ip fw app_servers
      out: |
        table ip fw {
          set app_servers {
            type ipv4_addr
            flags interval
            elements = { 192.168.5.10-192.168.5.19 }
          }
        }
      hl: {"elements = { 192.168.5.10-192.168.5.19 }": info}
  - caption: "A copy with the set's name misspelled on line 38. nft -c checks the whole file against the kernel without applying it, and names the file, the line and the columns."
    run:
      cmd: 'nft -c -f /tmp/broken.nft; echo "exit status $?"'
      out: |
        /tmp/broken.nft:38:14-24: Error: No such file or directory; did you mean set ‘app_servers’ …
            ip daddr @app_servrs tcp dport 443 accept
                     ^^^^^^^^^^^
      hl: {"/tmp/broken.nft:38:14-24": bad, "did you mean set ‘app_servers’": info}
  - caption: "Exit status 1 means it failed, so nft -c -f … && nft -f … never loads it. Even nft -f run on its own applies a whole file or none of it: the running set above stays."
    run:
      cmd: ""
      out: exit status 1
      hl: {"exit status 1": ok}
```

Make a broken copy and try it:

```bash on:fw1
sed 's/^    ip daddr @app_servers/    ip daddr @app_servrs/' /root/policy/fw1.nft > /tmp/broken.nft
nft -c -f /tmp/broken.nft; echo "exit status $?"
```

```text
/tmp/broken.nft:38:14-24: Error: No such file or directory; did you mean set ‘app_servers’ in table ip ‘fw’?
    ip daddr @app_servrs tcp dport 443 accept
             ^^^^^^^^^^^
exit status 1
```

The error names the file, the line (38) and the columns (14 to 24), then marks them under the
line; nft even suggests the set you meant. Exit status 1 means failure, so `&& nft -f` would never
have run. Even run on its own, `nft -f /tmp/broken.nft` changes nothing.

**Task 2.** Give the new administrator host `192.168.6.20` SSH to the DMZ and the servers: one
element in one object.

```bash on:fw1
sed -i 's/elements = { 192.168.6.10 . 22 }/elements = { 192.168.6.10 . 22, 192.168.6.20 . 22 }/' /root/policy/fw1.nft
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
nft get element ip fw admin_access { 192.168.6.20 . 22 }
```

```vendors
junos:
  cmd: |
    set security address-book global address app-servers range-address 192.168.5.10 to 192.168.5.19
    set security address-book global address-set admins address admin1
    commit check
    commit
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-address-books-sets.html
```

### What happened

Both `mgmt_to_dmz` and `mgmt_to_servers` use `admin_access`, so one element gave `192.168.6.20`
SSH to both zones, and only on TCP 22. `log1`'s grid still passes: the old element is untouched.
Junos works the same way: `commit check` validates the candidate configuration and `commit`
applies it as a whole.

```quiz
question: "Someone adds a rule on fw1 by hand with nft add rule, then loads /root/policy/fw1.nft for a different change. What happens to the hand-made rule?"
choices:
  - text: "It disappears, because the file deletes and rebuilds the whole table"
    correct: true
    why: "table ip fw, then delete table ip fw, then the full table: whatever is not in the file is gone. Changes belong in the file."
  - text: "It stays, because nft -f only adds rules"
    why: "This file starts by deleting the table, so it replaces everything in it."
  - text: "The load fails, because the running rules differ from the file"
    why: "nft doesn't compare; it applies the file as one transaction."
```

## Summary

- An object names an address, a range, a port or a combination, so a rule says who and what by name. One address that was written into four rules is now written once.
- In nftables every object is a named set with one type, and nft refuses a value of the wrong type.
- A concatenation says that this host may use this service. A set of hosts and a separate set of ports would let every host use every port.
- Loading the file is one transaction: either every line takes effect or none does. You loaded a broken copy, and the running rules did not change.
- One new element gave the second administrator host SSH to two zones.
- The check catches mistakes in the text, not wrong intent. A correct file with the wrong rules loads too, so the flow grid runs after every change.
- Share an object only when the things it serves must change together.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Object | A name for an address, a range, a port or a combination of them | Objects: name it once, use it everywhere |
| Named set | nftables' one kind of object: a list of values of one type, stored once in the table | Objects: name it once, use it everywhere |
| Interval | The set flag that lets it hold ranges and prefixes, not only single values | Objects: name it once, use it everywhere |
| Concatenation | A set element made of several values, such as an address and a port, that must all match together | Objects: name it once, use it everywhere |
| Transaction | A load in which either every line takes effect or none does | One file, one transaction |
| Check | Parsing a file and testing it against the kernel without changing anything | One file, one transaction |
| Single source of truth | The one file that replaces the whole table, so a rule typed by hand is gone at the next load | One file, one transaction |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check firewall-policy-objects
```

## Security lens

- An object used in many rules is powerful in both directions: an address wrongly added to
  `app_servers` gains every right the app servers have, in every zone pair. Review object changes
  as carefully as rule changes.
- `nft -c` catches syntax and missing objects, not wrong intent. Run the flow grid after every
  change; it is the test that the rules do what the inventory says.
- Keeping the policy in one file makes the file the thing to protect and version: who can write
  `/root/policy/fw1.nft` can change the firewall. `firewall-policy-order` puts a change ticket in
  front of it.

## Further consideration

1. The `app_servers` range has room for ten servers but only one exists. Is a range that includes
   unused addresses a risk? What would you need to know about how addresses are handed out?
2. Some firewalls let one object be used in many policies on many devices from a central manager.
   What would you want from such a tool before trusting it with a change to `admin_access`?

## Reference

- [nftables wiki: Sets](https://wiki.nftables.org/wiki-nftables/index.php/Sets): named sets, `flags interval` (Concepts, Part 1)
- [nftables wiki: Concatenations](https://wiki.nftables.org/wiki-nftables/index.php/Concatenations): address-and-port sets (Concepts, Part 2)
- [nftables wiki: Atomic rule replacement](https://wiki.nftables.org/wiki-nftables/index.php/Atomic_rule_replacement): one file, one transaction (Concepts, Part 2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `-c`/`--check`, `-f`, `get element` (Part 1, Part 2)
- [Juniper: address books and address sets](https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-address-books-sets.html) (vendor tab)
- [NIST SP 800-41 Rev. 1](https://csrc.nist.gov/pubs/sp/800/41/r1/final) §5.2.2: rulesets as specific as possible, matching the documented policy (Security lens)
- [ipset project page](https://ipset.netfilter.org/): what sets add to iptables, and its authors (Introduction)
- [Kernel commit 96518518cc41, "netfilter: add nftables"](https://github.com/torvalds/linux/commit/96518518cc417bb0a8c80b9fb736202e28acdf96), October 2013: the built-in set infrastructure (Introduction)
- [Kernel commit 0628b123c96d, "netfilter: nfnetlink: add batch support and use it from nf_tables"](https://github.com/torvalds/linux/commit/0628b123c96d126e617beb3b4fd63b874d0e4f17), October 2013: batches, abort, and generations (fold)
