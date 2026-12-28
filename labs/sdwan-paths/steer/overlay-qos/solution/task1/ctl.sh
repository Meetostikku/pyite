# no more copies: duplication off for voice, published
sed -i '/^    duplicate: true/d' /etc/sdwan/intent.yaml
sdwan-ctl publish
sleep 8
