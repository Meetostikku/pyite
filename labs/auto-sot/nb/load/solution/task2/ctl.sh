# Task 2: the IPAM half of load.yml: prefixes, addresses on their interfaces, each router's primary IPv4
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/ansible
if ! grep -q netbox_ip_address load.yml; then cat >> load.yml <<'YAML'
    - name: Prefixes
      netbox.netbox.netbox_prefix: {data: "{{ item }}", state: present}
      loop: "{{ prefixes }}"
      loop_control: {label: "{{ item.prefix }}"}
    - name: IP addresses, each on its interface
      netbox.netbox.netbox_ip_address: {data: "{{ item }}", state: present}
      loop: "{{ ip_addresses }}"
      loop_control: {label: "{{ item.assigned_object.device }} {{ item.assigned_object.name }} {{ item.address }}"}
    - name: Primary IPv4 of each device
      netbox.netbox.netbox_device: {data: "{{ item }}", state: present}
      loop: "{{ primary_ips }}"
      loop_control: {label: "{{ item.name }} {{ item.primary_ip4 }}"}
YAML
fi
ansible-playbook load.yml
