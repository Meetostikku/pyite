# Task 4: alice's client certificate from the lab CA's "staff" provisioner
step ca certificate alice@pyite.lab /root/alice/alice.crt /root/alice/alice.key --force \
  --ca-url https://ca.pyite.lab --root /etc/pyite/root.crt \
  --provisioner staff --provisioner-password-file /etc/pyite/staff.pass
chmod 600 /root/alice/alice.key
