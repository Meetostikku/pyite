# Ticket 3: the policy rule left from a test drops everything from cli2 to web1's network; remove it
while ip rule show | grep -q 'from 192.168.2.10 to 203.0.113.0/24 blackhole'; do ip rule del pref 100; done
