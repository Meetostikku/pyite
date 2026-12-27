# Task 4: one more rule, fixed by oscap itself
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig --remediate \
  --rule xccdf_org.ssgproject.content_rule_sshd_disable_x11_forwarding \
  /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml > /dev/null || true
