# Task 2: stop the leak first. Log only the last four digits of a card number, and restart the service,
# which reads its configuration only when it starts.
sed -i 's/^log_card_numbers *=.*/log_card_numbers = last4/' /etc/shop/shop.conf
systemctl restart shop
sleep 1
