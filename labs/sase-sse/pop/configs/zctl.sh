# zctl: the OpenZiti controller, the zero trust network access (ZTNA) service's brain, at a hosting provider. It
# holds the overlay's certificate authorities (its PKI), the identities, the services and the policies that say
# which identity may dial or host which service. Routers and identities enroll with its one-time tokens.
# The admin user and its password are test values for this lab only.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 198.51.100.14/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 198.51.100.13
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf
if [ ! -f /var/lib/ziti/instance-1/ctrl.yaml ]; then
  ziti edge quickstart --no-router --home /var/lib/ziti --ctrl-address zctl --ctrl-port 1280 \
    -u admin -p Lab-Ziti-2026 --configure-and-exit >/var/log/ziti-quickstart.log 2>&1
fi
systemd-run --unit=ziti-controller --collect --working-directory=/var/lib/ziti \
  ziti controller run /var/lib/ziti/instance-1/ctrl.yaml >/dev/null 2>&1
# log the CLI in once the controller answers, so the tasks' `ziti edge` commands work at once
systemd-run --unit=pyite-ziti-login --collect sh -c 'for _ in $(seq 120); do
  ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null 2>&1 && break; sleep 2; done' >/dev/null 2>&1
