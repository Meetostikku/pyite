# Task 1: the finished version.py
cat > /root/py/ssh/version.py <<'PY'
# version.py: log in to r1 over SSH and print the first line of FRR's version
import json
from netmiko import ConnectHandler

with open("/root/py/secrets.json") as f:
    secrets = json.load(f)

conn = ConnectHandler(
    device_type="linux",
    host="192.168.0.1",
    username=secrets["frr"]["username"],
    password=secrets["frr"]["password"],
)
output = conn.send_command('vtysh -c "show version"')
conn.disconnect()
print(output.splitlines()[0])
PY
