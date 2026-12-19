# Task 1: the sudo password moves into a Vault-encrypted file, under the vault ID "lab"
cd /root/ans
mkdir -p -m 700 /root/.ansible/vault
printf '%s\n' 'lab-vault-pass' > /root/.ansible/vault/lab     # a test vault password for this lab series only
chmod 600 /root/.ansible/vault/lab
grep -q '^vault_identity_list' ansible.cfg || sed -i '/^\[defaults\]/a vault_identity_list = lab@~/.ansible/vault/lab' ansible.cfg
if ! head -1 group_vars/servers/vault.yml 2>/dev/null | grep -q '^\$ANSIBLE_VAULT'; then
  cat > group_vars/servers/vault.yml <<'YAML'
---
vault_become_password: srv-lab-pw
YAML
  ansible-vault encrypt --encrypt-vault-id lab group_vars/servers/vault.yml
fi
cat > group_vars/servers/main.yml <<'YAML'
---
# How ctl logs in to the servers: with ctl's SSH key. sudo's password is in vault.yml, encrypted.
ansible_user: ansible
ansible_become_password: "{{ vault_become_password }}"
YAML
ansible servers -b -m ansible.builtin.command -a 'id -un'
