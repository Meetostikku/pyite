# Task 2: gm2 takes over as grandmaster: a lower priority1 wins the first comparison of the BMCA
pmc -u -b 0 "SET PRIORITY1 90"
# and keep it if ptp4l restarts
sed -i 's/^priority1 .*/priority1           90/' /etc/ptp/gm2.cfg
