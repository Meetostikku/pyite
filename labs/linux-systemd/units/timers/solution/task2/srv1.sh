# queue the restart once: a second run of this script finds the job and adds no other
for j in $(atq | cut -f1); do at -c "$j" | grep -q '^systemctl restart nginx' && exit 0; done
echo "systemctl restart nginx" | at 02:00 tomorrow
