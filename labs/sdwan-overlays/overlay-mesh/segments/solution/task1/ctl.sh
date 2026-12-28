grep -q '^segments:' /etc/sdwan/intent.yaml || cat >> /etc/sdwan/intent.yaml <<'YAML'
segments:
  guest:
    topology: full-mesh
    transports: [inet]
    sites: [hq, br1, br2]
    lan_if: {br1: eth4, br2: eth4}
    lans: {br1: 10.101.0.0/24, br2: 10.102.0.0/24}
YAML
sdwan-ctl publish
