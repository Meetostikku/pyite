getent shadow bob | cut -d: -f2 | grep -q "^!" || passwd -l bob
chage -E 1 bob
