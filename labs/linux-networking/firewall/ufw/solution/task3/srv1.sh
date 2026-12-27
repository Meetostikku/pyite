# the allow would match first and the limit never; swap it for a limit rule, and log a little more
ufw delete allow from 192.168.10.0/24 to any app OpenSSH
ufw limit from 192.168.10.0/24 to any app OpenSSH
ufw logging medium
