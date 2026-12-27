# Task 1: sshd_disable_root_login's identifiers, from its references in the data stream
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
x="//*[local-name()='Rule'][@id='xccdf_org.ssgproject.content_rule_sshd_disable_root_login']/*[local-name()='reference']"
{ echo "STIG ID: $(xmllint --xpath "$x[contains(@href,'unix-linux')]/text()" $ds)"
  echo "Vulnerability ID: $(xmllint --xpath "$x[contains(@href,'vulnerability_id')]/text()" $ds)"
  echo "NIST SP 800-53: $(xmllint --xpath "$x[contains(@href,'800-53')]/text()" $ds | tr '\n' ' ')"
} > /root/answers/root-login
