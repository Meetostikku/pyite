# Keycloak only reads the directory, which any domain account can: it needs no administrator rights
samba-tool group removemembers "Domain Admins" svc-keycloak 2>/dev/null; true
samba-tool group listmembers "Domain Admins"
