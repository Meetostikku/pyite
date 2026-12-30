# Task 2: keep gathered facts in a JSON cache (one file per router), then gather them
cd /root/iac/ansible
grep -q '^fact_caching' ansible.cfg || cat >> ansible.cfg <<'CONF'
fact_caching = jsonfile
fact_caching_connection = facts
fact_caching_timeout = 86400

[jsonfile_cache]
persist_metadata = False
CONF
ansible routers -m ansible.builtin.setup > /dev/null
ls facts
