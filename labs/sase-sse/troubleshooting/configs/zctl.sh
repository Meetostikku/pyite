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

# --- what sse-pop's tasks added, run once the controller answers ---
cat > /usr/local/sbin/pyite-ts-setup <<'SETUP'
#!/bin/bash
set -e
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null
ziti edge list configs 'name="hr-host"' | grep -q hr-host || \
  ziti edge create config hr-host host.v1 '{"protocol":"tcp","address":"10.0.1.10","port":80}'
ziti edge list configs 'name="hr-intercept"' | grep -q hr-intercept || \
  ziti edge create config hr-intercept intercept.v1 '{"protocols":["tcp"],"addresses":["hr.harbor.ziti"],"portRanges":[{"low":80,"high":80}]}'
ziti edge list services 'name="hr-app"' | grep -q hr-app || \
  ziti edge create service hr-app --configs hr-host,hr-intercept -a hr
ziti edge list service-policies 'name="hr-bind"' | grep -q hr-bind || \
  ziti edge create service-policy hr-bind Bind --service-roles '#hr' --identity-roles '#connectors'
ziti edge list service-policies 'name="hr-dial"' | grep -q hr-dial || \
  ziti edge create service-policy hr-dial Dial --service-roles '#hr' --identity-roles '#staff'
ziti edge list edge-router-policies 'name="all-routers"' | grep -q all-routers || \
  ziti edge create edge-router-policy all-routers --edge-router-roles '#all' --identity-roles '#all'
ziti edge list service-edge-router-policies 'name="all-services"' | grep -q all-services || \
  ziti edge create service-edge-router-policy all-services --edge-router-roles '#all' --service-roles '#all'

SETUP
chmod +x /usr/local/sbin/pyite-ts-setup
systemd-run --unit=pyite-ts-setup --collect bash -c 'for _ in $(seq 90); do /usr/local/sbin/pyite-ts-setup >>/var/log/pyite-ts-setup.log 2>&1 && break; sleep 4; done' >/dev/null 2>&1
