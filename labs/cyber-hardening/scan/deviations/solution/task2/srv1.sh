# Task 2: a tailoring file built from the register's first column
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
autotailor --title "STIG for srv1, with its deviations" -p xccdf_lab.pyite_profile_stig_srv1 \
  $(tail -n +2 /srv/scans/deviations.csv | cut -d, -f1 | sed 's/^/-u xccdf_org.ssgproject.content_rule_/') \
  -o /srv/scans/srv1-tailoring.xml $ds xccdf_org.ssgproject.content_profile_stig
