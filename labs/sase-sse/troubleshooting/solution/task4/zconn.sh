# Ticket 4: the rebuilt connector has the attribute connector; the Bind policy wants #connectors.
# Both steps live in this one script so the attribute changes before the tunneler restarts (solution
# scripts run in node name order, and zconn comes before zctl).
set -e
# the connector's own setup (enrollment, first start of ziti-host) runs in the background: wait for it, at most 60 s
for _ in $(seq 30); do systemctl is-active --quiet ziti-host && break; sleep 2; done
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null </dev/null
ziti edge update identity hq-connector -a connectors </dev/null
# Restart the connector's tunneler, so it picks up the service it may now host at once.
systemctl restart ziti-host
