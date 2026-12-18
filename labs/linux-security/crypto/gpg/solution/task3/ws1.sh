# Task 3: alice signs the notice with a detached, ASCII-armored signature and sends both files to srv1
su - alice -c "gpg --batch --yes --armor --detach-sign --output notice.txt.asc notice.txt"
su - alice -c "scp -o BatchMode=yes notice.txt notice.txt.asc alice@192.168.1.10:/srv/drop/"
