# Task 3: the routers' passwords under a second vault ID, "net", with a vault password of its own
cd /root/ans
printf '%s\n' 'net-vault-pass' > /root/.ansible/vault/net     # a test vault password for this lab series only
chmod 600 /root/.ansible/vault/net
sed -i 's|^vault_identity_list = lab@~/.ansible/vault/lab$|vault_identity_list = lab@~/.ansible/vault/lab, net@~/.ansible/vault/net|' ansible.cfg
mkdir -p group_vars/routers
if ! head -1 group_vars/routers/vault.yml 2>/dev/null | grep -q '^\$ANSIBLE_VAULT'; then
  cat > group_vars/routers/vault.yml <<'YAML'
---
vault_frr_password: frr-lab-pw
vault_srl_password: NokiaSrl1!
YAML
  ansible-vault encrypt --encrypt-vault-id net group_vars/routers/vault.yml
fi
ansible routers -m ansible.builtin.debug -a 'msg="{{ inventory_hostname }} has a password of {{ (vault_frr_password if inventory_hostname == "r1" else vault_srl_password) | length }} characters"'
