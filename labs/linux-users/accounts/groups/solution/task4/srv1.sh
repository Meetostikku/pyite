runuser -u alice -- sg finance -c 'touch /srv/finance/q1-report.txt'
chgrp finance /srv/finance/q1-report.txt
