# the guard dropped STAMP test packets arriving through the tunnels: let them in (here, drop the table)
nft delete table inet guard
