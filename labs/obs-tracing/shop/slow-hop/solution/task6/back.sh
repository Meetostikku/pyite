# Task 6: back to a 5 ms lookup
sed -i 's/^SHOP_WORK_MS=.*/SHOP_WORK_MS=5/' /etc/shop.env
shop restart
