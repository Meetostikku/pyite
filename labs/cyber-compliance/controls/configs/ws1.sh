# ws1: a staff workstation. bad-logins is the assessor's test tool for AC-7.
ip link set eth1 mtu 1500
ip addr add 192.168.3.10/24 dev eth1
ip route replace default via 192.168.3.1
cat > /usr/local/bin/bad-logins <<'TOOL'
#!/bin/bash
# bad-logins USER HOST COUNT [PASSWORD]: try COUNT SSH password logins as USER on HOST, one attempt each.
# Without PASSWORD every attempt uses a wrong one. ssh asks the program in SSH_ASKPASS for the password
# (SSH_ASKPASS_REQUIRE=force, ssh(1)), so no one has to type it.
user=$1 host=$2 count=${3:-1} pass=${4:-wrong-password}
helper=$(mktemp); printf '#!/bin/sh\necho %q\n' "$pass" > "$helper"; chmod 700 "$helper"
for i in $(seq "$count"); do
  if SSH_ASKPASS=$helper SSH_ASKPASS_REQUIRE=force setsid -w ssh -n -o BatchMode=no \
       -o PreferredAuthentications=password -o PubkeyAuthentication=no -o NumberOfPasswordPrompts=1 \
       -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5 \
       "$user@$host" true 2>/dev/null; then
    echo "attempt $i: logged in"
  else
    echo "attempt $i: refused"
  fi
done
rm -f "$helper"
TOOL
chmod 755 /usr/local/bin/bad-logins
true
