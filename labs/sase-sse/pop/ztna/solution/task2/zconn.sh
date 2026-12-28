# Task 2: the connector: an identity with the attribute connectors, enrolled, hosting the service (it dials out)
mkdir -p /etc/ziti && cd /etc/ziti
if [ ! -f hq-connector.json ]; then
  ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null
  ziti edge list identities 'name="hq-connector"' | grep -q hq-connector || \
    ziti edge create identity hq-connector -a connectors -o hq-connector.jwt
  ziti edge enroll hq-connector.jwt -o hq-connector.json
fi
systemctl is-active --quiet ziti-host || \
  systemd-run --unit=ziti-host ziti tunnel host -i /etc/ziti/hq-connector.json
