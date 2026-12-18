# Task 1: scan srv1 against the STIG profile and keep all three outputs
DS=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
cd /srv/scans
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig --results stig-1.xml --results-arf stig-1-arf.xml --report stig-1.html "$DS" > /dev/null || true
