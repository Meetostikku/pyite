# Task 3: apply the change, then prove it with assert tasks that fail when the servers don't serve what the data says
cd /root/ans
cat > verify.yml <<'YAML'
---
# verify.yml: after a change, prove that every server serves what the variables say
- name: Verify the web servers
  hosts: servers
  gather_facts: false
  tasks:
    - name: Fetch the home page from ctl, as a user would
      ansible.builtin.uri:
        url: "http://{{ ansible_host }}:{{ web_port }}/"
        return_content: true
      register: page
      delegate_to: localhost

    - name: The page is the one the data describes
      ansible.builtin.assert:
        that:
          - page.status == 200
          - ("<h1>" ~ site_title ~ "</h1>") in page.content
          - ("Served by " ~ inventory_hostname) in page.content
        fail_msg: "{{ inventory_hostname }} doesn't serve '{{ site_title }}' on port {{ web_port }}"
        success_msg: "{{ inventory_hostname }} serves '{{ site_title }}'"
        quiet: true
YAML
ansible-playbook site.yml && ansible-playbook verify.yml
