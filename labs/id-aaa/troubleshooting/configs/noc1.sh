# noc1: the network team's workstation. try-login logs in to a device the way a person at a terminal would.
ip link set eth1 mtu 1500
ip addr add 10.60.0.20/24 dev eth1
ip route replace default via 10.60.0.1 dev eth1
# try-login USER PASSWORD HOST [COMMAND]: one SSH password login, for the Tests panel and the checks
# (in a terminal, type: ssh USER@HOST). COMMAND "-": the commands come from standard input, one per line, as if
# typed at the device's prompt.
cat > /usr/local/bin/try-login <<'SH'
#!/bin/bash
user=$1; pass=$2; host=$3; shift 3
askpass=$(mktemp /run/try-login.XXXXXX)
printf '#!/bin/sh\necho "%s"\n' "$pass" > "$askpass"; chmod 700 "$askpass"
tty=-n; [ $# -eq 0 ] && set -- "show version"; [ "$1" = - ] && { tty=-T; shift; }
SSH_ASKPASS=$askpass SSH_ASKPASS_REQUIRE=force DISPLAY=none timeout 60 \
  ssh $tty -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PubkeyAuthentication=no \
      -o NumberOfPasswordPrompts=1 -o PreferredAuthentications=password,keyboard-interactive \
      "$user@$host" ${1+"$@"} 2>&1 | grep -vE '^[.:]|^shell-init: '
rm -f "$askpass"
exit 0
SH
chmod +x /usr/local/bin/try-login

true
