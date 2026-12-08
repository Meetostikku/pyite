# Task 2: let FRR's own parser check every rendered config before anything is written for real,
# then send a change with a typo through the pipeline: it must stop at validate.
cd /root/iac/ansible
if ! grep -q 'frr_candidate' roles/frr/tasks/main.yml; then
  cat > /tmp/validate.yml <<'YAML'
- name: Render a candidate configuration on the router (also in --check mode)
  ansible.builtin.template:
    src: frr.conf.j2
    dest: "{{ frr_candidate }}"
    mode: "0640"
  check_mode: false
  changed_when: false

- name: Let FRR's parser check the candidate (vtysh -C is a dry run)
  ansible.builtin.command: vtysh -C -f {{ frr_candidate }}
  check_mode: false
  changed_when: false

YAML
  cat /tmp/validate.yml roles/frr/tasks/main.yml > /tmp/main.yml && mv /tmp/main.yml roles/frr/tasks/main.yml
  echo 'frr_candidate: /etc/frr/intended/candidate.conf' >> roles/frr/defaults/main.yml
fi
# the drift check compares running with the fresh candidate, so a stale file left by a failed run can't block
sed -i 's/--test {{ frr_intended }}/--test {{ frr_candidate }}/' roles/frr/tasks/main.yml
# the change request: make r1–r3 a last resort (cost 100), typed with two letter Os
sed -i '/node: r1, port: eth3/s/cost: [0-9A-Za-z]*}/cost: 1OO}/' /root/iac/fabric.yml
/root/iac/pipeline/pipeline.sh || true
