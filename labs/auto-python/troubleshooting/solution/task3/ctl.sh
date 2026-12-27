# Ticket 3: the interface's full SR Linux name in the data, and a script that reads the JSON-RPC reply
cd /root/netops/descriptions
sed -i 's/"e1-3": "spare"/"ethernet-1\/3": "spare"/' descriptions.json
python3 - <<'PY'
src = open("set_descriptions.py").read()
old = src[src.index("if reply.status_code == "):]
new = '''if not reply.ok:
    print(f"failed: HTTP {reply.status_code}")
    sys.exit(1)
answer = reply.json()
if "error" in answer:
    print(f"failed: srl1 refused the change: {answer['error']['message']}")
    sys.exit(1)
print(f"done: {len(commands)} descriptions set on srl1")
'''
open("set_descriptions.py", "w").write(src.replace(old, new))
PY
