# what alice left on srv1 that a disabled account doesn't stop by itself: her SSH key and her cron job
h=$(getent passwd alice@ad.harbor.test | cut -d: -f6); h=${h:-/home/alice@ad.harbor.test}
ls -la "$h/.ssh/" 2>/dev/null; crontab -l -u alice@ad.harbor.test 2>/dev/null
rm -f "$h/.ssh/authorized_keys"
crontab -r -u alice@ad.harbor.test 2>/dev/null; true
