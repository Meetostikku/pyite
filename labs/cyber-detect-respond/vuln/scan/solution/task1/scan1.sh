# Task 1: an authenticated scan of srv1 from scan1, with AlmaLinux's OVAL data; keep the results and the report
oscap-ssh root@srv1 22 oval eval --results /srv/scans/srv1-1.xml --report /srv/scans/srv1-1.html \
  /opt/pyite/vulndata/org.almalinux.alsa-10.xml > /dev/null
