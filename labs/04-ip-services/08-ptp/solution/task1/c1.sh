# Task 1: c1 follows the grandmaster in multicast mode, with end-to-end delay (the defaults)
cat > /etc/ptp/c1.cfg <<'CFG'
[global]
time_stamping       software
clientOnly          1
[eth1]
CFG
ptp-run /etc/ptp/c1.cfg
