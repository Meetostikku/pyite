# Task 3: fix the typo and deliver the change: validate, apply, verify
sed -i '/node: r1, port: eth3/s/cost: [0-9A-Za-z]*}/cost: 100}/' /root/iac/fabric.yml
/root/iac/pipeline/pipeline.sh
