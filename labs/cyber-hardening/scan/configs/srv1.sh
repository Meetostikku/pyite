# srv1: a fresh AlmaLinux 10 server, as installed and before anyone hardened it. The six labs of this
# series scan it against the DISA STIG profile of the SCAP Security Guide, fix it and keep it fixed.

# The lab's guard. A lab node shares the VM's kernel: kernel.*, vm.*, fs.* and crypto.* settings belong to the
# whole VM, and only net.* is this node's own (its network namespace). The scanner's remediation runs
# `sysctl -w kernel.…`, so /proc/sys is made read-only here, with /proc/sys/net left writable. A kernel setting
# then stays a finding on srv1, which is what 05-deviations works with.
if ! grep -q ' /proc/sys proc ro' /proc/self/mounts; then
  mount --bind /proc/sys /proc/sys && mount -o remount,bind,ro /proc/sys &&
    mount --bind /proc/sys/net /proc/sys/net && mount -o remount,bind,rw /proc/sys/net
fi

ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1 2>/dev/null

# SSH: the server's own host keys, and root's key from ws1 (a lab test key, made for this lab only).
# sshd is started but, as on a minimal install of this image, not enabled at boot.
ssh-keygen -A >/dev/null 2>&1
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDZ26TpajsAiO/LP7pTIokG7hkmhaKj8goMPGYALHu2+ root@ws1 (lab test key)' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Alice, web team" alice
mkdir -p /home/alice/.ssh && cp /root/.ssh/authorized_keys /home/alice/.ssh/ && chown -R alice:alice /home/alice/.ssh && chmod 700 /home/alice/.ssh
systemctl start sshd.service

# Where the scans go, and a small web server so the HTML reports open in the browser (the lab's
# "Scan reports" page). It listens on the node's loopback only; PYITE's web proxy connects there.
mkdir -p /srv/scans /root/answers
systemctl is-active --quiet scan-reports.service ||
  systemd-run --quiet --unit=scan-reports --property=Restart=always \
    python3 -m http.server 8000 --bind 127.0.0.1 --directory /srv/scans

# The organisation's approved login notice: the standard DoD notice, the text the STIG asks for (it is also
# the dod_default value of login_banner_contents in the SCAP Security Guide).
cat > /root/dod-notice.txt <<'EOF'
You are accessing a U.S. Government (USG) Information System (IS) that is
provided for USG-authorized use only. By using this IS (which includes any
device attached to this IS), you consent to the following conditions:

-The USG routinely intercepts and monitors communications on this IS for
purposes including, but not limited to, penetration testing, COMSEC monitoring,
network operations and defense, personnel misconduct (PM), law enforcement
(LE), and counterintelligence (CI) investigations.

-At any time, the USG may inspect and seize data stored on this IS.

-Communications using, or data stored on, this IS are not private, are subject
to routine monitoring, interception, and search, and may be disclosed or used
for any USG-authorized purpose.

-This IS includes security measures (e.g., authentication and access controls)
to protect USG interests--not for your personal benefit or privacy.

-Notwithstanding the above, using this IS does not constitute consent to PM, LE
or CI investigative searching or monitoring of the content of privileged
communications, or work product, related to personal representation or services
by attorneys, psychotherapists, or clergy, and their assistants. Such
communications and work product are private and confidential. See User
Agreement for details.
EOF

# rule-result: the checks' helper, and handy for you too. It evaluates only the rules you name against the
# STIG profile and prints one line per rule. With -f FILE it evaluates nothing: it reads each rule's result
# from a results file you already have (a rule a tailoring file deselected reads "notselected" there).
cat > /usr/local/bin/rule-result <<'EOF'
#!/bin/bash
# usage: rule-result RULE...  |  rule-result -f RESULTS.xml RULE...   (RULE without xccdf_org.ssgproject.content_rule_)
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
p=xccdf_org.ssgproject.content_rule_
if [ "$1" = -f ]; then
  f=$2; shift 2
  for r in "$@"; do
    echo "$r $(xmllint --xpath "string(//*[local-name()='rule-result'][@idref='$p$r']/*[local-name()='result'])" "$f" 2>/dev/null || echo missing)"
  done
  exit 0
fi
opts=(--profile xccdf_org.ssgproject.content_profile_stig)
args=()
for r in "$@"; do args+=(--rule "xccdf_org.ssgproject.content_rule_$r"); done
oscap xccdf eval "${opts[@]}" "${args[@]}" "$ds" 2>/dev/null |
  awk -F'\t' '/^Rule/{r=$2; sub("xccdf_org.ssgproject.content_rule_", "", r)} /^Result/{print r, $2}'
EOF
chmod 755 /usr/local/bin/rule-result

# 04-remediate: the change ticket's scope, the STIG rules on accounts, passwords and sessions to fix with the
# remediation the scanner generates.
cat > /root/accounts.rules <<'EOF'
accounts_passwords_pam_faillock_deny
accounts_passwords_pam_faillock_deny_root
accounts_passwords_pam_faillock_interval
accounts_passwords_pam_faillock_unlock_time
accounts_password_pam_minlen
accounts_password_pam_dcredit
accounts_password_pam_ucredit
accounts_password_pam_lcredit
accounts_password_pam_ocredit
accounts_password_pam_difok
accounts_password_pam_maxrepeat
accounts_password_pam_maxclassrepeat
accounts_password_pam_minclass
accounts_password_pam_dictcheck
accounts_password_pam_enforce_root
accounts_password_pam_pwquality_retry
accounts_maximum_age_login_defs
accounts_minimum_age_login_defs
accounts_umask_etc_bashrc
accounts_umask_etc_login_defs
accounts_umask_etc_profile
accounts_logon_fail_delay
EOF

# 06-drift: the backup team's "quick fix", which a colleague runs in that lab (Tests panel).
cat > /usr/local/sbin/backup-quick-fix <<'EOF'
#!/bin/sh
# Let the nightly backup job log in as root again (it stopped working after the hardening). -- dan
echo 'PermitRootLogin yes' > /etc/ssh/sshd_config.d/01-backup.conf
systemctl reload sshd.service
echo "done: root can log in over SSH again"
EOF
chmod 755 /usr/local/sbin/backup-quick-fix
true
