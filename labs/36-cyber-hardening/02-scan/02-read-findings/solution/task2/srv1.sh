# Task 2: from the auditor's STIG ID to the rule and its result
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
r=$(xmllint --xpath "string(//*[local-name()='Rule'][*[local-name()='reference']='RHEL-10-700920']/@id)" $ds | sed 's/.*content_rule_//')
rule-result -f /srv/scans/stig-1.xml "$r" > /root/answers/finding
