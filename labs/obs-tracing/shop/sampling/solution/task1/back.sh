# Task 1: back fails 5% of its lookups
sed -i 's/^SHOP_ERROR_PCT=.*/SHOP_ERROR_PCT=5/' /etc/shop.env
shop restart
