# Ticket 4: no matches is a normal answer here, so grep's status 1 must not end the script.
sed -i 's|^errors=$(grep -c ERROR /var/log/office/app.log)$|errors=$(grep -c ERROR /var/log/office/app.log \|\| true)|' /usr/local/bin/health-check
