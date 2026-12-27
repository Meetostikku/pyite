# Task 4 (srv1): bob encrypts the payroll file to alice's public key and leaves it in the drop folder
su - bob -c "gpg --batch --yes --encrypt --recipient alice@office.test --output /srv/drop/payroll.csv.gpg payroll.csv"
