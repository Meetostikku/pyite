# Task 1: the first commit that put the password into the repository, by its full hash
cd /root/routers
git log --all -S "Rk7-bgp-2025" --format=%H --reverse | head -n 1 > /root/leak.txt
