grep -qE '^10\.30\.0\.1[[:space:]].*\bbackup\b' /etc/hosts || printf '10.30.0.1\tbackup.lab.example backup\n' >> /etc/hosts
