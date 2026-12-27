# Ticket 1: quote the two values YAML would otherwise read as something other than text
cd /root/netops/site-report
sed -i -e 's/^\(    country: \)NO$/\1"NO"/' -e 's/^\(    building: \)\(0[0-9]*\)$/\1"\2"/' devices.yml
