# Task 3: mask the card numbers already in the log to their last four digits, wherever they appear,
# then scan again to prove that no full card number is left.
sed -i -E 's/(card[= ])[0-9]{9,15}([0-9]{4})\b/\1************\2/g' /var/log/shop/app.log
grep -oE '\b[0-9]{13,19}\b' /var/log/shop/app.log | luhn | wc -l
