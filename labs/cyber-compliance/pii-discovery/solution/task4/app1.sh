# Task 4: minimise. Only HR may read HR's export, and the retired system's backup is past any need to keep it.
chgrp hr /srv/hr/staff-export-2026-11.csv
chmod 640 /srv/hr/staff-export-2026-11.csv
rm -f /srv/backup/old-crm-2025-03.tar.gz
ls -l /srv/hr /srv/backup
