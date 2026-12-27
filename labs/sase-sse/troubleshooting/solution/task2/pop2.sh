# Ticket 2: the list said .casino.exmaple. Correct it, then have Squid read its configuration again.
printf '.casino.example\n.betting.example\n' > /etc/squid/categories/gambling
squid -k reconfigure
