# Task 2: a new site title, previewed with check mode and diff before it is applied, and the preview kept
cd /root/ans
sed -i 's/^site_title: .*/site_title: Lab web, managed by Ansible/' group_vars/servers/web.yml
ansible-playbook site.yml --check --diff > preview.txt 2>&1
cat preview.txt
