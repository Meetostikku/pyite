# Decoder fixtures: real captures from lab containers

Captured in the VM on Dec 23, 2026 (tshark 4.2.2, the VM's), for labctl/tests/test_decoders_new.py.
Throwaway containers on a private docker network 10.99.77.0/24, capture with `nsenter -t <pid> -n tcpdump -i eth0`
on the receiving container. Nothing came from the internet except the Debian packages of the two throwaway
containers (`krb5-kdc`, `krb5-admin-server`, `krb5-user`, `ldap-utils`, open source). Every password in them is
a test value of this fixture lab, and none of them appears in what the tests read (test_no_password_in_anything_shown).

| pcap | made with | what it holds |
|---|---|---|
| `snmp.pcap` | `pyite/host` agent (net-snmp `snmpd`, community `public`, v3 users `opsv3` SHA-256/AES and `opsauth` SHA) and manager | v1 Get, GetNext, noSuchName; v2c Get, noSuchObject, a wrong community (no answer), GetBulk (max-repetitions 5), a walk, a bulk walk; v3 discovery Reports, authPriv (encrypted), authNoPriv, an unknown user's Report; one v2c Get over TCP 161 |
| `snmp-traps.pcap` | the same images, agent → manager:162 (`snmptrapd`) | a v2c linkDown trap, a v1 linkDown trap, a v2c linkUp inform and its acknowledgment |
| `syslog.pcap` | util-linux `logger` (Debian 13) → `rsyslogd` in `pyite/host`, UDP and TCP 514 | RFC 3164 and RFC 5424 messages, structured data, two over TCP, five numbered ones, a second sender |
| `flow-v5.pcap`, `flow-v9.pcap`, `flow-v10.pcap` | `pmacctd` (nfprobe) in `pyite/host`, exporting its own pings to UDP 2055 (v5, v9) and 4739 (IPFIX) | v9 and IPFIX template sets (IDs 1024, 1025, 2048, 2049) and data sets |
| `ldap.pcap` | OpenLDAP `slapd` in `pyite/ident` (suffix `dc=harbor,dc=test`), `ldapsearch` from Debian 13 | anonymous bind and search, a simple bind as alice with a singleLevel search, a wrong password (49), a base that doesn't exist (32), StartTLS refused (no TLS set up) |
| `kerberos.pcap` | MIT krb5 KDC (realm `HARBOR.TEST`, AES only), `kinit` / `kvno` from Debian 13, UDP | AS exchange with PREAUTH_REQUIRED then a TGT, TGS exchange, PREAUTH_FAILED, C_PRINCIPAL_UNKNOWN, S_PRINCIPAL_UNKNOWN |
| `kerberos-tcp.pcap` | the same, `udp_preference_limit = 1` | the AS and TGS exchanges over TCP 88 |

`<name>.rows.txt` and `<name>.ek.jsonl` are what tshark prints for each pcap with the very field lists the code
asks for (the ladder's or stream's `-T fields`, and pdu.py's `-T ek`). After changing a descriptor's fields,
rebuild them: `python3 labctl/tests/fixtures/decoders/regen.py > regen.sh` on the Mac, then run
`sh regen.sh <dir with the pcaps>` in the VM and copy the outputs back.
