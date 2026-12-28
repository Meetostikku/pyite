# the migration project is over: its group leaves ops, and dave's first-contract account is disabled
samba-tool group removemembers ops proj-datamove 2>/dev/null; true
samba-tool user disable dharbor
samba-tool group listmembers ops
