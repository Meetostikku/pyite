# erin with her home and mail spool; toor forced (a process runs as user 0), without -r: its home is /root
id erin >/dev/null 2>&1 && userdel -r erin
grep -q "^toor:" /etc/passwd && userdel -f toor
true
