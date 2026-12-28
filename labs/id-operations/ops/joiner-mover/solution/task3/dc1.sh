# the mover: the old role's group goes first, then the new role's
samba-tool group removemembers helpdesk carol 2>/dev/null; true
samba-tool group listmembers ops | grep -qx carol || samba-tool group addmembers ops carol
samba-tool user show carol --attributes=memberOf
