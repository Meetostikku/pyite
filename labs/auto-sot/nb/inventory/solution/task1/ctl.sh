# Task 1: NetBox as Ansible's inventory: netbox.yml, and the groups it makes
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/ansible
cat > netbox.yml <<'YAML'
# Ansible's inventory, read from NetBox at every run. The token comes from NETBOX_TOKEN (/root/sot/netbox.env).
plugin: netbox.netbox.nb_inventory
api_endpoint: http://netbox
group_by:
  - device_roles
  - sites
query_filters:
  - status: active
  - has_primary_ip: "true"
interfaces: true
YAML
ansible-inventory -i netbox.yml --graph
