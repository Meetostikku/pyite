# Task 3: a PCI DSS scan, then the failed rules both scans share
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_pci-dss --results /srv/scans/pci-1.xml --report /srv/scans/pci-1.html $ds > /dev/null || true
fails() { xmllint --xpath "//*[local-name()='rule-result'][*[local-name()='result']='fail']/@idref" "$1" | grep -o 'content_rule_[a-z0-9_-]*' | sed 's/content_rule_//' | sort -u; }
comm -12 <(fails /srv/scans/stig-1.xml) <(fails /srv/scans/pci-1.xml) | wc -l > /root/answers/both
