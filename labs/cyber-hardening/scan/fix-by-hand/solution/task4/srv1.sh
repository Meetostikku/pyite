# Task 4: a full rescan
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig --results /srv/scans/stig-2.xml --report /srv/scans/stig-2.html /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml > /dev/null || true
