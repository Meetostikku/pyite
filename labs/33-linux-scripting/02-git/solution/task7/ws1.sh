# fix backup-home's folder name on the workstation, commit and push it back to srv1
cd /root/adminscripts
git config --global user.name "Office Admin"
git config --global user.email admin@example.net
sed -i 's|/srv/backups/|/srv/backup/|' backup-home
git diff --quiet || git commit -q -am "backup-home: write to /srv/backup, the folder that exists"
git push -q origin main
