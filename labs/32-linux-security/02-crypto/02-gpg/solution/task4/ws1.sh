# Task 4 (ws1): alice fetches the encrypted file and decrypts it with her private key
su - alice -c "scp -o BatchMode=yes alice@192.168.1.10:/srv/drop/payroll.csv.gpg ."
su - alice -c "gpg --batch --yes --output payroll.csv --decrypt payroll.csv.gpg" 2>/dev/null
true
