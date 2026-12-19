# Task 1: scan both servers again, with the same data
for h in srv1 srv2; do
  oscap-ssh root@$h 22 oval eval --results /srv/scans/$h-2.xml --report /srv/scans/$h-2.html \
    /opt/pyite/vulndata/org.almalinux.alsa-10.xml > /dev/null
done
