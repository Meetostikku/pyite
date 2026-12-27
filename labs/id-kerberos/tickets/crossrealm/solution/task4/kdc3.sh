# alice@HARBOR.TEST may use the guest account (k5login(5)): one principal per line, the file owned by guest
printf 'alice@HARBOR.TEST\n' > /home/guest/.k5login
chown guest:guest /home/guest/.k5login; chmod 644 /home/guest/.k5login
