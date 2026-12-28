# Task 1: scan only the change ticket's rules
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig \
  $(sed 's/^/--rule xccdf_org.ssgproject.content_rule_/' /root/accounts.rules) \
  --results /srv/scans/accounts-1.xml $ds > /dev/null || true
