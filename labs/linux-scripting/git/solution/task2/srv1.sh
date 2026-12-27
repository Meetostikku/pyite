# leave generated *.log files out, then record the scripts in a first commit
cd /root/adminscripts
printf '*.log\n' > .gitignore
git add .
git diff --cached --quiet || git commit -q -m "Add the admin scripts"
