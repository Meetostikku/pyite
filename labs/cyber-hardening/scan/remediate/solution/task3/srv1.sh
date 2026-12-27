# Task 3: apply the playbook to srv1 itself
ansible-playbook -i localhost, -c local /root/fix-accounts.yml > /root/fix-accounts.log
