# Task 5: make back's own lookup slow: 80 ms
sed -i 's/^SHOP_WORK_MS=.*/SHOP_WORK_MS=80/' /etc/shop.env
shop restart
