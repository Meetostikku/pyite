# srv1: the server under assessment. Its system security plan names three controls this series meets:
# AC-7 (failed logins), AU-2/AU-3 (audit events) and SC-7 (the boundary, on fw1).
ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1

# staff accounts with passwords (lab passwords, written in the workbook), and an account the assessor tests with
for u in alice bob tester; do id "$u" >/dev/null 2>&1 || useradd -m -s /bin/bash "$u"; done
echo 'alice:Lab-alice-1' | chpasswd
echo 'bob:Lab-bob-1' | chpasswd
echo 'tester:Lab-tester-1' | chpasswd
usermod -aG sudo alice

# the services the server offers: the intranet page (TCP 80), an admin console (TCP 8080), and SSH
cat > /etc/nginx/sites-available/default <<'NGX'
server { listen 80 default_server; root /var/www/html; location / { return 200 "srv1 intranet\n"; } }
server { listen 8080; location / { return 200 "srv1 admin console\n"; } }
NGX

# sshd's own penalty (PerSourcePenalties, OpenSSH 9.8 and later) refuses an address for a while after failed
# logins. The assessor's test hosts, ws1 and srv1 itself, are exempt so that the per-account lock (AC-7) is
# tested on its own. This is a lab setting: keep the penalty for every other address on a real server.
cat > /etc/ssh/sshd_config.d/20-assessor.conf <<'SSHD'
PerSourcePenaltyExemptList 192.168.3.10,127.0.0.1
SSHD
# the assessor's AC-7 test tool, as on ws1 (run here against 127.0.0.1)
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
systemctl enable --now ssh nginx >/dev/null 2>&1

# the system security plan's chosen values, where the learner and the assessor read them
mkdir -p /root/evidence /etc/ssp
cat > /etc/ssp/parameters.txt <<'SSP'
System security plan for srv1: organization-defined parameters (excerpt)

AC-7a   limit of consecutive invalid logon attempts ....... 5
AC-7a   time period in which they are counted ............. 15 minutes
AC-7b   action when exceeded .............................. lock the account for 30 minutes
AU-2a   event types to log ................................ logons (success and failure), use of sudo,
                                                            account creation and deletion
AU-4    audit log storage capacity on srv1 ................ 200 MB for the journal
AU-8b   time stamps ....................................... Coordinated Universal Time (UTC), with date, year and offset
SC-7    allowed flows ..................................... see /etc/ssp/flows.txt on fw1
SSP

# --- the controls as srv1's administrators built them (the controls series), and changed since ---
cat > /etc/pam.d/common-auth <<'PAM'
# AC-7 (system security plan for srv1): count failed logins per account and lock the account.
auth	required			pam_faillock.so preauth
auth	[success=2 default=ignore]	pam_unix.so nullok
auth	[default=die]			pam_faillock.so authfail
auth	requisite			pam_deny.so
auth	required			pam_permit.so
PAM
cat > /etc/security/faillock.conf <<'CONF'
# AC-7 parameters (system security plan for srv1)
audit
deny = 5
fail_interval = 900
unlock_time = 1800
CONF
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/50-ssp.conf <<'CONF'
# AU-4 (system security plan for srv1): keep the journal on disk, up to 200 MB
[Journal]
Storage=persistent
SystemMaxUse=200M
CONF
systemctl restart systemd-journald
cat > /etc/rsyslog.d/10-volume.conf <<'RSY'
# change 2026-10-14: cut log volume before the collector's licence renewal
:programname, isequal, "sudo" stop
RSY
ln -sf /usr/share/zoneinfo/America/Los_Angeles /etc/localtime
echo America/Los_Angeles > /etc/timezone
systemctl enable --now rsyslog >/dev/null 2>&1
true
