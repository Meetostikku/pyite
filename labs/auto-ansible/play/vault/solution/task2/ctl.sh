# Task 2: a status page protected by a token; the token is a vaulted variable, and no_log keeps it out of the output
cd /root/ans
if ! grep -q '^status_token: !vault' group_vars/servers/web.yml; then
  ansible-vault encrypt_string --encrypt-vault-id lab 'st-7d41-lab-token' --name status_token >> group_vars/servers/web.yml
fi
cat > templates/status-token.conf.j2 <<'J2'
# {{ ansible_managed }}
# Only a request that carries the status token may read the status page.
if ($http_x_status_token != "{{ status_token }}") {
    return 403;
}
J2
cat > templates/site.conf.j2 <<'J2'
# {{ ansible_managed }}
server {
    listen {{ web_port }};
    root /var/www/site;
    index index.html;

    location = /status {
        include /etc/nginx/snippets/status-token.conf;
        stub_status;
    }
}
J2
grep -q 'name: The status token for nginx' site.yml || python3 - <<'PY'
p = "site.yml"
s = open(p).read()
task = """    - name: The status token for nginx
      ansible.builtin.template:
        src: templates/status-token.conf.j2
        dest: /etc/nginx/snippets/status-token.conf
        mode: "0640"
      no_log: true
      notify: Reload nginx

"""
anchor = "    - name: The nginx configuration for the site\n"
s = s.replace(anchor, task + anchor, 1)
open(p, "w").write(s)
PY
ansible-playbook site.yml
