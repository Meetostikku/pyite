samba-tool ou list | grep -qx OU=Staff || samba-tool ou add OU=Staff >/dev/null
samba-tool ou list | grep -qx OU=Servers || samba-tool ou add OU=Servers >/dev/null
