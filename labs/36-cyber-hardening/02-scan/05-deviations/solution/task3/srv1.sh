# Task 3: scan with the tailored profile
oscap xccdf eval --tailoring-file /srv/scans/srv1-tailoring.xml --profile xccdf_lab.pyite_profile_stig_srv1 \
  --results /srv/scans/stig-3.xml --report /srv/scans/stig-3.html \
  /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml > /dev/null || true
