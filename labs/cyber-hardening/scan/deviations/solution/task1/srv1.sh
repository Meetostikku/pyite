# Task 1: the deviation register (one deviation per line; no commas inside a field)
cat > /srv/scans/deviations.csv <<'CSV'
rule,reason,compensating_control,risk_owner,approved,review_by
sysctl_crypto_fips_enabled,FIPS mode is a kernel boot setting and srv1 is a container on the VM's kernel which it can't boot,none on srv1: accepted until srv1 runs on a host booted in FIPS mode,system owner,2026-12-15,2027-06-15
selinux_state,SELinux is enforced by the kernel and srv1 is a container on the VM's kernel so it can't load a policy of its own,least privilege for services and file permissions checked by this scan,system owner,2026-12-15,2027-06-15
package_audit_installed,the audit daemon loads its rules into the kernel which srv1 shares with every container on the VM,journald records logins and sudo use; no kernel audit trail is accepted until the host runs auditd,system owner,2026-12-15,2027-06-15
package_usbguard_installed,the USB ports belong to the VM and not to srv1 so USBGuard belongs on the host,USB control is recorded in the host's own baseline,system owner,2026-12-15,2027-06-15
CSV
