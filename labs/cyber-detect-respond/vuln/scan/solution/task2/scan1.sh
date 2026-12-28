# Task 2: the same scan of srv2
oscap-ssh root@srv2 22 oval eval --results /srv/scans/srv2-1.xml --report /srv/scans/srv2-1.html \
  /opt/pyite/vulndata/org.almalinux.alsa-10.xml > /dev/null
