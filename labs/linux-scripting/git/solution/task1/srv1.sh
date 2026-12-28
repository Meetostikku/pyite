# a repository in the scripts folder, with main as its first branch, and an identity for commits
cd /root/adminscripts
git init -q -b main 2>/dev/null
git config --global user.name "Office Admin"
git config --global user.email admin@example.net
