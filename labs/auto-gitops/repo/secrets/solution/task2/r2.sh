# Task 2: the new BGP password, on the router only; the agent applies it within 10 seconds
sed -i 's|^BGP_R1_R2=.*|BGP_R1_R2=Vq4-bgp-2026|' /etc/gitops/secrets
