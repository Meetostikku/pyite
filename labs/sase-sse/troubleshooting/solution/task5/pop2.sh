# Ticket 5: the ICAP service pointed at port 1345, where nothing listens, with bypass=on: every download
# skipped the scan. Point it at c-icap's port 1344 and fail closed (bypass=off).
sed -i 's|icap://127.0.0.1:1345/avscan bypass=on|icap://127.0.0.1:1344/avscan bypass=off|' /etc/squid/conf.d/50-icap.conf
squid -k reconfigure
