samba-tool group show projects-rw >/dev/null 2>&1 ||
  samba-tool group add projects-rw --group-scope=Domain --group-type=Security --groupou=OU=Staff \
    --description='Read and write on the projects share' >/dev/null
samba-tool group listmembers projects-rw | grep -qx staff || samba-tool group addmembers projects-rw staff >/dev/null
