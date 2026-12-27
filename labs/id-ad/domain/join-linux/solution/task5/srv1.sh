grep -q pam_mkhomedir /etc/pam.d/common-session || pam-auth-update --enable mkhomedir
printf '%s\n' '# the ops group of the domain may run any command as any user, after its own password' \
  '%ops@ad.harbor.test ALL=(ALL:ALL) ALL' > /tmp/ops-admins
visudo -cf /tmp/ops-admins >/dev/null && install -m 0440 /tmp/ops-admins /etc/sudoers.d/ops-admins
rm -f /tmp/ops-admins
