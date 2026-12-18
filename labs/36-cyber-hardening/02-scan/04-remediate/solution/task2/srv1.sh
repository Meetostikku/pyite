# Task 2: the fixes for what failed in those results, as a playbook and as a script
id=xccdf_org.open-scap_testresult_xccdf_org.ssgproject.content_profile_stig
oscap xccdf generate fix --fix-type ansible --result-id $id --output /root/fix-accounts.yml /srv/scans/accounts-1.xml
oscap xccdf generate fix --fix-type bash --result-id $id --output /root/fix-accounts.sh /srv/scans/accounts-1.xml
