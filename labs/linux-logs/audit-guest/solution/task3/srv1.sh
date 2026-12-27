# record every 64-bit openat that a logged-in user (auid 1000 and up) is refused with EACCES; the quotes keep the
# shell from reading > as a redirection
auditctl -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F 'auid>=1000' -F 'auid!=unset' -k access-denied
