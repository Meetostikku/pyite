# srv1: an AlmaLinux 10 server the team hardened to the DISA STIG profile last quarter, with its deviations
# recorded and a nightly scan. Its tickets came in this week.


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


# --- The hardening the team did (labs baseline-scan-fix-by-hand to baseline-scan-drift)
systemctl enable sshd.service 2>/dev/null
cat > /etc/ssh/sshd_config.d/10-stig.conf <<'CONF'
Banner /etc/issue
ClientAliveInterval 600
ClientAliveCountMax 1
CONF
echo 'PermitRootLogin no' > /etc/ssh/sshd_config.d/00-site.conf
echo 'declare -xr TMOUT=600' > /etc/profile.d/tmout.sh
sed 's/$/\r/' /root/dod-notice.txt > /etc/issue
systemctl reload sshd.service

# --- The deviation register and the tailoring file made from it
cat > /srv/scans/deviations.csv <<'CSV'
rule,reason,compensating_control,risk_owner,approved,review_by
sysctl_crypto_fips_enabled,FIPS mode is a kernel boot setting and srv1 is a container on the VM's kernel which it can't boot,none on srv1: accepted until srv1 runs on a host booted in FIPS mode,system owner,2026-09-15,2027-03-15
selinux_state,SELinux is enforced by the kernel and srv1 is a container on the VM's kernel so it can't load a policy of its own,least privilege for services and file permissions checked by this scan,system owner,2026-09-15,2027-03-15
package_audit_installed,the audit daemon loads its rules into the kernel which srv1 shares with every container on the VM,journald records logins and sudo use; no kernel audit trail is accepted until the host runs auditd,system owner,2026-09-15,2027-03-15
package_usbguard_installed,the USB ports belong to the VM and not to srv1 so USBGuard belongs on the host,USB control is recorded in the host's own baseline,system owner,2026-09-15,2027-03-15
CSV
autotailor --title "STIG for srv1, with its deviations" -p xccdf_lab.pyite_profile_stig_srv1 \
  $(tail -n +2 /srv/scans/deviations.csv | cut -d, -f1 | sed 's/^/-u xccdf_org.ssgproject.content_rule_/') \
  -o /srv/scans/srv1-tailoring.xml /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml xccdf_org.ssgproject.content_profile_stig

# --- The nightly scan
cat > /etc/systemd/system/baseline-scan.service <<'UNIT'
[Unit]
Description=Scan srv1 against its tailored STIG profile

[Service]
Type=oneshot
ExecStartPre=-/usr/bin/cp /srv/scans/latest.xml /srv/scans/previous.xml
ExecStart=/usr/bin/oscap xccdf eval --profile xccdf_lab.pyite_profile_stig_srv1 --results /srv/scans/latest.xml --report /srv/scans/latest.html /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
SuccessExitStatus=2
StandardOutput=null
StandardError=journal
ExecStartPost=/usr/bin/sh -c 'echo "failed rules: $$(grep -o "<result>fail</result>" /srv/scans/latest.xml | wc -l)" >&2'
UNIT
cat > /etc/systemd/system/baseline-scan.timer <<'UNIT'
[Unit]
Description=Daily baseline scan of srv1

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now baseline-scan.timer 2>/dev/null
systemctl start baseline-scan.service 2>/dev/null || true
