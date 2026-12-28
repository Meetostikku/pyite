# Task 2: the assessor's test: three logins for accounts that don't exist, then wait until srv1's port 22 refuses ws1
for u in admin oracle test; do
  ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "$u@srv1" true </dev/null >/dev/null 2>&1
done
for i in $(seq 40); do timeout 5 bash -c '</dev/tcp/192.168.1.10/22' </dev/null 2>/dev/null || break; sleep 0.5; done
true
