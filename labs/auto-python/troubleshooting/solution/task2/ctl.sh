# Ticket 2: Netmiko's conn_timeout is in seconds, so give up on a silent router after 3 s, as the comment meant
cd /root/netops/bgp-report
sed -i 's/"conn_timeout": 3000,  # wait 3 s for a router to answer/"conn_timeout": 3,  # wait 3 s for a router to answer/' bgp_report.py
