# SSSD reads a user again from the domain once its copy is older than 60 s (default 5400 s), and forgets alice now
grep -q '^entry_cache_timeout' /etc/sssd/sssd.conf || sed -i '/^cache_credentials/a entry_cache_timeout = 60' /etc/sssd/sssd.conf
systemctl restart sssd
sss_cache -u alice@ad.harbor.test
# what alice left running: the terminal she opened this morning
pkill -KILL -u alice@ad.harbor.test 2>/dev/null; sleep 1
ps -u alice@ad.harbor.test 2>/dev/null || echo "nothing of alice's runs on srv1"
