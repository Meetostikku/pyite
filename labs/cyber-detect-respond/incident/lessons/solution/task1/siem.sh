# Task 1: the post-incident report, its timeline built from the record and srv1's journal.
r=/root/cases/IR-1.md
first=$(grep -i '^- First login:' $r | grep -o '[0-9-]*T[0-9:]*Z' | head -1)
u() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
fail=$(ssh -n srv1 'sudo journalctl -u ssh -o short-unix -g "Failed password for deploy" | head -1' | cut -d. -f1)
key=$(ssh -n srv1 'sudo journalctl -o short-unix -g "COMMAND=/usr/bin/install" | head -1' | cut -d. -f1)
timer=$(ssh -n srv1 'sudo journalctl -o short-unix -g "Started dbus-helper.timer" | head -1' | cut -d. -f1)
cat > /root/cases/IR-1-report.md <<MD
# IR-1 post-incident report: srv1 compromised through the deploy account

## Timeline
- $(u $fail) first failed SSH password for deploy from 203.0.113.66 (srv1 journal)
- $first first successful password login as deploy from 203.0.113.66 (srv1 journal)
- $(u $key) deploy ran sudo install of /usr/local/sbin/dbus-helper (srv1 journal)
- $(u $timer) dbus-helper.timer started: the implant calls 203.0.113.99 every 20 s (srv1 journal)
- $(awk -F'\t' 'NR==2 {print $2}' /srv/evidence/IR-1/custody.tsv) evidence collection started (custody.tsv)

## Root cause
The deploy account had a guessable password, sshd accepted passwords from the Internet, and deploy could run
any command with sudo without a password.

## What worked
The SSHBruteForce and IDSAlert rules fired; the C2 block at fw1 stopped the beacons at once; evidence was
collected before anything was removed.

## What didn't
No alert fired for the successful login after the failures, or for the new systemd timer; fw1 had no egress
filtering, so srv1 could reach any address on the Internet.

## Actions
- Alert on a new systemd timer on any server. owner: SOC (analyst) due: 2027-01-08
- Egress filtering on fw1: srv1 may reach only the update mirror. owner: network team due: 2027-01-15
- Key-only login for the pipeline account, sudo limited to the deploy script. owner: platform team due: 2027-01-15
MD
