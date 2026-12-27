# Task 3: assess shop.pyite.lab from outside: protocols, cipher categories and forward secrecy, as JSON
cd /root/reports && testssl --quiet --color 0 --overwrite --add-ca /etc/pyite/root.crt -p -s -f --jsonfile shop.json shop.pyite.lab
