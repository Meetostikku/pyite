chgrp invoiced /etc/invoiced/invoiced.conf
chmod 640 /etc/invoiced/invoiced.conf
systemctl reset-failed invoiced.service
systemctl restart invoiced.service
sleep 2
