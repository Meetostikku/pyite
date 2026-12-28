# ws1: a staff workstation: kinit and ssh for srv1, pyite-sso-walk (a scripted browser) for the web apps.
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'ws1\n' > /etc/hostname; hostname ws1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.31\tws1.ad.harbor.test ws1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.31/24 dev eth1
# app1's page origin in the browser (PYITE_WEB_ORIGIN_APP1_80, from the .clab.yml)
APP1=${PYITE_WEB_ORIGIN_APP1_80:-http://iam-ops--app1--80.localhost:8081}
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
CONF
mkdir -p /root/.ssh; printf 'Host *.ad.harbor.test\n    GSSAPIAuthentication yes\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n    LogLevel ERROR\n' > /root/.ssh/config
true
# lab plumbing (#1944): wait-keycloak [SECONDS]: wait (300 s by default) until Keycloak on idp has the office's
# setup, which it makes in the background once it has started: the domain as its user store, then app1 and
# mailapp, mailapp last. Keycloak needs some minutes after the lab starts on a slow computer; a sign-in before
# then finds no domain users. It asks Keycloak's admin interface (REST), as the lab's administrator.
cat > /usr/local/bin/wait-keycloak <<'SH'
#!/bin/bash
end=$((SECONDS + ${1:-300})); K=http://10.60.0.10:8080
while :; do
  t=$(curl -sf -m 10 -d grant_type=password -d client_id=admin-cli -d username=admin -d password=Admin-Lab-2026 \
      $K/realms/master/protocol/openid-connect/token </dev/null 2>/dev/null | jq -r '.access_token // empty' 2>/dev/null)
  [ -n "$t" ] && curl -sf -m 10 -H "Authorization: Bearer $t" "$K/admin/realms/harbor/clients?clientId=mailapp" </dev/null 2>/dev/null |
    jq -e 'length == 1' >/dev/null 2>&1 && { echo "Keycloak is ready ($SECONDS s)"; exit 0; }
  [ $SECONDS -ge $end ] && { echo "wait-keycloak: Keycloak's setup is not done after $SECONDS s"; exit 1; }
  sleep 3
done
SH
chmod 755 /usr/local/bin/wait-keycloak
# try-login USER PASSWORD HOST [COMMAND]: one SSH password login to a device (r1), the way a person at a
# terminal would, for the probes and checks (in a terminal, type: ssh USER@r1). COMMAND "-": the commands come
# from standard input, one per line, as if typed at the device's prompt. (From lab id-aaa.)
cat > /usr/local/bin/try-login <<'SH'
#!/bin/bash
user=$1; pass=$2; host=$3; shift 3
askpass=$(mktemp -p /run)
printf '#!/bin/sh\necho "%s"\n' "$pass" > "$askpass"; chmod 700 "$askpass"
tty=-n; [ $# -eq 0 ] && set -- "show version"; [ "$1" = - ] && { tty=-T; shift; }
SSH_ASKPASS=$askpass SSH_ASKPASS_REQUIRE=force DISPLAY=none timeout 60 \
  ssh $tty -F /dev/null -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PubkeyAuthentication=no \
      -o GSSAPIAuthentication=no -o NumberOfPasswordPrompts=1 -o PreferredAuthentications=password,keyboard-interactive \
      "$user@$host" ${1+"$@"} 2>&1 | grep -vE '^[.:]|^shell-init: '
rm -f "$askpass"
exit 0
SH
chmod +x /usr/local/bin/try-login
# wifi-login USER PASSWORD: one RADIUS request to radius1, as the office Wi-Fi controller sends it (PAP inside
# the request, Message-Authenticator signed with the shared secret); prints Access-Accept or Access-Reject
cat > /usr/local/bin/wifi-login <<'SH'
#!/bin/bash
printf 'User-Name = "%s", User-Password = "%s", NAS-Identifier = "harbor-wifi", Message-Authenticator = 0x00\n' "$1" "$2" |
  radclient -r 1 -t 3 radius1.ad.harbor.test auth wifi-lab-secret 2>&1 | grep -oE 'Received Access-(Accept|Reject)|no response' | head -1 | sed 's/^Received //'
SH
chmod +x /usr/local/bin/wifi-login
# office-probe: the leaver measurement of lab iam-ops-lifecycle (also the run of its Runs tab). It gives one
# person working sessions everywhere, disables the account in the domain, then tries every few seconds, the
# way that person still could, and prints when each system stopped letting them in. Each run is also kept in
# /var/lib/office-probe/. Lab-only test credentials.
cat > /usr/local/bin/office-probe <<'PROBE'
#!/bin/bash
# usage: office-probe [user] [seconds]   (default alice, 75 s); the account is left as it was found
u=${1:-alice}; secs=${2:-75}
case "$u" in alice) pw=Alice-2026;; bob) pw=Bob-2026;; carol) pw=Carol-2026;; dave) pw=Dave-2026;; *) echo "no test password for $u"; exit 2;; esac
ADM=(-H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026)
APP=@APP1@/whoami
SRV=$u@ad.harbor.test@srv1.ad.harbor.test
SSHO=(-n -o BatchMode=yes -o ConnectTimeout=5 -o PasswordAuthentication=no)
mkdir -p /var/lib/office-probe; out=/var/lib/office-probe/run-$(date +%s).txt
exec > >(tee "$out") 2>&1
was=$(samba-tool user show "$u" --attributes=userAccountControl "${ADM[@]}" 2>/dev/null | sed -n 's/^userAccountControl: //p')
samba-tool user enable "$u" "${ADM[@]}" >/dev/null 2>&1
d=$(mktemp -d); export KRB5CCNAME=FILE:$d/cc
printf '#!/bin/sh\necho "%s"\n' "$pw" > $d/ask; chmod 700 $d/ask
echo "before: $u gets working sessions, the way a day at work leaves them"
ok() { [ "$1" = 0 ] && echo "in" || echo "REFUSED"; }
for i in $(seq 20); do pyite-sso-walk --user "$u" --password "$pw" --jar $d/jar "$APP" 2>&1 | tail -1 | grep -q "user: $u" && break; rm -f $d/jar; sleep 2; done
echo "$pw" | kinit "$u" >/dev/null 2>&1
e=$(klist 2>/dev/null | awk '/krbtgt\//{print $3, $4; exit}'); [ -n "$e" ] && echo "  her Kerberos ticket (TGT) is valid until $e UTC, $(( $(date -u -d "$e" +%s) - $(date +%s) )) s from now"
ssh "${SSHO[@]}" "$SRV" true >/dev/null 2>&1; echo "  srv1 over SSH with a ticket: $(ok $?)"
ssh "${SSHO[@]}" "$SRV" "sleep $((secs + 30))" >/dev/null 2>&1 & keep=$!
( sleep $((secs + 30)) ) | SSH_ASKPASS_REQUIRE=force SSH_ASKPASS=$d/ask DISPLAY=none ssh -T -F /dev/null -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PubkeyAuthentication=no -o GSSAPIAuthentication=no -o NumberOfPasswordPrompts=1 \
  -o PreferredAuthentications=password,keyboard-interactive "$u@r1" >/dev/null 2>&1 & keepr1=$!
try-login "$u" "$pw" r1 "show version" | grep -q Hostname; echo "  r1 (TACACS+): $(ok $?)"
[ "$(wifi-login "$u" "$pw")" = Access-Accept ]; echo "  the Wi-Fi (RADIUS): $(ok $?)"
pyite-sso-walk --jar $d/jar "$APP" 2>&1 | tail -1 | grep -q "user: $u"; echo "  app1 in a browser session: $(ok $?)"
sleep 2
t0=$(date +%s); samba-tool user disable "$u" "${ADM[@]}" >/dev/null 2>&1
echo "$(date +%T) $u is disabled in the domain (userAccountControl 514). Trying again every few seconds for ${secs} s:"
declare -A end
names=(kdc srvticket app1session app1new wifi r1new open openr1)
label() { case $1 in kdc) echo "a new Kerberos sign-in (kinit)";; srvticket) echo "srv1 over SSH, with the ticket already held";;
  app1session) echo "app1, with the session already open";; app1new) echo "app1, signing in again";; wifi) echo "the Wi-Fi (RADIUS), signing in again";;
  r1new) echo "r1 (TACACS+), signing in again";; open) echo "the SSH session already open on srv1";;
  openr1) echo "the SSH session already open on r1";; esac; }
probe() { case $1 in
  kdc) echo "$pw" | KRB5CCNAME=FILE:$d/new kinit "$u" >/dev/null 2>&1;;
  srvticket) ssh "${SSHO[@]}" "$SRV" true >/dev/null 2>&1;;
  app1session) pyite-sso-walk --jar $d/jar "$APP" 2>&1 | tail -1 | grep -q "user: $u";;
  app1new) pyite-sso-walk --user "$u" --password "$pw" "$APP" 2>&1 | tail -1 | grep -q "user: $u";;
  wifi) [ "$(wifi-login "$u" "$pw")" = Access-Accept ];;
  r1new) try-login "$u" "$pw" r1 "show version" | grep -q Hostname;;
  open) kill -0 $keep 2>/dev/null;;
  openr1) kill -0 $keepr1 2>/dev/null;;
esac; }
# each row's time is taken when its own try starts, so a slow try (a refused SSH login) doesn't shift the others
while :; do
  left=0
  for n in "${names[@]}"; do [ -n "${end[$n]:-}" ] && continue; t=$(( $(date +%s) - t0 )); if probe $n; then left=1; else end[$n]=$t; fi; done
  t=$(( $(date +%s) - t0 ))
  [ $left = 0 ] || [ $t -ge $secs ] && break
  sleep 3
done
t=$(( $(date +%s) - t0 ))
echo "result after $t s:"
for n in "${names[@]}"; do
  if [ -n "${end[$n]:-}" ]; then printf '  %-46s refused after %s s\n' "$(label $n):" "${end[$n]}"; else printf '  %-46s STILL IN after %s s\n' "$(label $n):" "$t"; fi
done
kill $keep $keepr1 2>/dev/null; kdestroy >/dev/null 2>&1; rm -rf $d
[ "$was" = 514 ] || samba-tool user enable "$u" "${ADM[@]}" >/dev/null 2>&1
true
PROBE
sed -i "s|@APP1@|$APP1|" /usr/local/bin/office-probe
chmod 755 /usr/local/bin/office-probe
# the morning before alice leaves (lab plumbing, once, when srv1 and idp know the domain's users): she
# signed in to srv1 from here and left a terminal open (an SSH session that stays open until somebody ends
# it), added her SSH key to her account there and a job to her crontab, and her mail app on ws1 keeps an
# offline token from Keycloak
[ -f /root/.ssh/alice-key ] || ssh-keygen -q -t ed25519 -N '' -C alice@ws1 -f /root/.ssh/alice-key </dev/null >/dev/null 2>&1
cat > /usr/local/sbin/alice-morning <<'MORNING'
#!/bin/bash
export KRB5CCNAME=FILE:/tmp/alice-morning.cc
S=alice@ad.harbor.test@srv1.ad.harbor.test; O=(-n -o BatchMode=yes -o ConnectTimeout=5)
for i in $(seq 120); do echo Alice-2026 | kinit alice >/dev/null 2>&1 && ssh "${O[@]}" $S true >/dev/null 2>&1 && break; sleep 5; done
k=$(cat /root/.ssh/alice-key.pub)
ssh "${O[@]}" $S "mkdir -p ~/.ssh && chmod 700 ~/.ssh && grep -qs alice@ws1 ~/.ssh/authorized_keys || echo '$k' >> ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys; printf '%s\n' '*/10 * * * * date >> \$HOME/notes-sync.log' | crontab -" >/dev/null 2>&1
setsid ssh -o BatchMode=yes -o ServerAliveInterval=30 $S "exec sleep 864000" </dev/null >/dev/null 2>&1 &
for i in $(seq 120); do
  r=$(curl -s -d client_id=mailapp -d grant_type=password -d username=alice -d password=Alice-2026 -d 'scope=openid offline_access' \
    http://idp.ad.harbor.test:8080/realms/harbor/protocol/openid-connect/token | sed -n 's/.*"refresh_token":"\([^"]*\)".*/\1/p')
  [ -n "$r" ] && { printf '%s\n' "$r" > /root/alice-mail.token; break; }; sleep 5
done
touch /tmp/alice-morning-done
MORNING
chmod 755 /usr/local/sbin/alice-morning
setsid /usr/local/sbin/alice-morning >/dev/null 2>&1 < /dev/null &
true
# the office's working day, as seen from ws1 (lab plumbing: it gives the logs something to say). Every 30 s:
# bob opens app1 (a sign-in at Keycloak, which checks his password against the domain) and looks at r1, carol
# signs in to srv1 with her Kerberos ticket and joins the Wi-Fi, and somebody's old script keeps trying a
# password that no longer works (lab iam-ops-audit reads all of it on log1). Who, where and the ticket number
# of bob's change are drawn at random once per lab start (kept in /var/lib/pyite-office).
S=/var/lib/pyite-office; mkdir -p $S
[ -s $S/failing ] || shuf -n1 -e dave mia noah > $S/failing
[ -s $S/failing-via ] || shuf -n1 -e app1 wifi > $S/failing-via
[ -s $S/ticket ] || shuf -i 1000-9999 -n1 > $S/ticket
cat > /usr/local/sbin/office-day <<'DAY'
#!/bin/bash
APP=@APP1@/whoami
S=/var/lib/pyite-office; f=$(cat $S/failing); fp="$(printf '%s' "${f:0:1}" | tr a-z A-Z)${f:1}-2025"; via=$(cat $S/failing-via); tk=$(cat $S/ticket)
# this morning bob, a network admin, gave r1's LAN port a clearer description (TACACS+ records each command)
for i in $(seq 120); do
  o=$(printf 'enter candidate\nset / interface ethernet-1/1 description "office LAN, sw1 port 9 (ticket %s)"\ncommit now\n' "$tk" | try-login bob Bob-2026 r1 -)
  echo "$o" | grep -q "All changes have been committed" && break; sleep 5
done
while :; do
  pyite-sso-walk --user bob --password Bob-2026 "$APP" >/dev/null 2>&1
  echo Carol-2026 | KRB5CCNAME=FILE:/tmp/carol.cc kinit carol >/dev/null 2>&1 &&
    KRB5CCNAME=FILE:/tmp/carol.cc ssh -n -o BatchMode=yes -o ConnectTimeout=5 carol@ad.harbor.test@srv1.ad.harbor.test true >/dev/null 2>&1
  if [ "$via" = app1 ]; then pyite-sso-walk --user "$f" --password "$fp" "$APP" >/dev/null 2>&1; else wifi-login "$f" "$fp" >/dev/null 2>&1; fi
  wifi-login carol Carol-2026 >/dev/null 2>&1 && {
    # the Wi-Fi controller's accounting (RFC 2866): a Start when carol's session begins, a Stop when it ends
    sid=$(printf '%08X' $(( $(date +%s) % 4294967296 )))
    for st in Start Stop; do
      printf 'User-Name = "carol", Acct-Status-Type = %s, Acct-Session-Id = "%s", NAS-IP-Address = 10.60.0.31, NAS-Identifier = "harbor-wifi", Calling-Station-Id = "02-60-00-00-00-33", Acct-Session-Time = %s\n' \
        $st $sid $([ $st = Stop ] && echo 25 || echo 0) | radclient -r 1 -t 3 radius1.ad.harbor.test acct wifi-lab-secret >/dev/null 2>&1
    done; }
  try-login bob Bob-2026 r1 "show interface ethernet-1/1 brief" >/dev/null 2>&1
  sleep 30
done
DAY
sed -i "s|@APP1@|$APP1|" /usr/local/sbin/office-day
chmod 755 /usr/local/sbin/office-day
setsid /usr/local/sbin/office-day >/dev/null 2>&1 < /dev/null &
true
