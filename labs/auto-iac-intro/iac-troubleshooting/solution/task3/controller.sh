# Ticket 3: the DNS team rotated the TSIG key on ns1 and in tofu.key; OpenTofu's environment file still had the
# old secret, so ns1 refused what OpenTofu signed. Copy the current secret, then let the pipeline deliver.
new=$(sed -n 's/^ *secret "\(.*\)";$/\1/p' /root/iac/secrets/tofu.key)
sed -i "s|^export DNS_UPDATE_KEYSECRET=.*|export DNS_UPDATE_KEYSECRET=$new|" /root/iac/secrets/dns-key.env
/root/iac/pipeline/pipeline.sh
