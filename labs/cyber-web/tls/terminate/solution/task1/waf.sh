# Task 1: a certificate for shop.pyite.lab from the lab CA, through its "ops" provisioner (90 days)
# (right after a lab start, wait until the start-up script has the lab root)
for i in $(seq 90); do [ -s /etc/pyite/root.crt ] && break; sleep 1; done
step ca certificate shop.pyite.lab /etc/nginx/tls/shop.crt /etc/nginx/tls/shop.key --force \
  --ca-url https://ca.pyite.lab --root /etc/pyite/root.crt \
  --provisioner ops --provisioner-password-file /etc/pyite/ops.pass --not-after 2160h
chmod 600 /etc/nginx/tls/shop.key
