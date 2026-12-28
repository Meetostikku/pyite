# Task 1: a requirements file that pins the collections this project uses to the versions ctl has
cd /root/ans
mkdir -p collections
v() { ansible-galaxy collection list "$1" --format json 2>/dev/null | jq -r --arg c "$1" '[.[] | .[$c].version // empty] | first'; }
cat > collections/requirements.yml <<YAML
---
# The collections this project uses, each pinned to the version it was tested with
collections:
  - name: ansible.posix
    version: "$(v ansible.posix)"
  - name: community.general
    version: "$(v community.general)"
  - name: ansible.netcommon
    version: "$(v ansible.netcommon)"
  - name: ansible.utils
    version: "$(v ansible.utils)"
  - name: frr.frr
    version: "$(v frr.frr)"
  - name: nokia.srlinux
    version: "$(v nokia.srlinux)"
YAML
ansible-galaxy collection install -r collections/requirements.yml --offline
