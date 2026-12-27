"""Rebuild the decoded fixtures of labctl/tests/test_decoders_new.py from the pcaps beside this file.

The pcaps are real captures from lab containers in the VM (README.md in this folder says how they were
made). The tests need what tshark prints for them with the very field lists the code asks for, and
tshark runs in the VM, so this prints a shell script:

    python3 labctl/tests/fixtures/decoders/regen.py > /tmp/regen.sh      # on the Mac, from the checkout
    (copy the pcaps and regen.sh into the VM, run `sh regen.sh <dir>` there, copy the *.txt and *.jsonl back)
"""
import shlex
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3]))

from pyite import core, decoders, exchanges, pdu, streams  # noqa: E402

PCAPS = {"snmp": ["snmp", "snmp-traps"], "kerberos": ["kerberos", "kerberos-tcp"], "ldap": ["ldap"],
         "syslog": ["syslog"], "ipfix": ["flow-v5", "flow-v9", "flow-v10"]}
D = [a for d in core.DECODE_AS for a in ("-d", d)]
q = shlex.join
print("set -e\ncd \"$1\"\nSEP=$(printf '\\037')\nAGG=$(printf '\\036')")
for proto, files in PCAPS.items():
    for f in files:
        lad = decoders.ladders().get(proto)
        st = decoders.streams().get(proto)
        if lad:
            argv = ["tshark", "-r", f"{f}.pcap", "-n", *D, "-Y", lad.filter, "-T", "fields", "-E", "separator=/x1f",
                    "-E", "occurrence=a", *[a for x in exchanges.COMMON + lad.fields for a in ("-e", x)]]
        else:
            argv = ["tshark", "-r", f"{f}.pcap", "-n", *D, "-Y", st.filter, "-T", "fields", "-E", "separator=/x1f",
                    "-E", "occurrence=a", *[a for x in streams.COMMON + st.fields for a in ("-e", x)]]
        agg = (lad or st).aggregator
        if agg != ",":
            argv[argv.index("occurrence=a") + 1:argv.index("occurrence=a") + 1] = ["-E", "aggregator=/x1e"]
        print(q(argv).replace("separator=/x1f", '"separator=$SEP"').replace("aggregator=/x1e", '"aggregator=$AGG"')
              + f" > {f}.rows.txt")
        ek = ["tshark", "-r", f"{f}.pcap", "-n", *D, "-T", "ek", *[a for x in pdu.FIELDS for a in ("-e", x)]]
        print(q(ek) + f" | grep -v '^{{\"index\"' > {f}.ek.jsonl")
