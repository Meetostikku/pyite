# Ticket 3
cd /root/ans
ansible-galaxy collection install -r collections/requirements.yml -p ./collections --offline
ansible-playbook motd.yml
