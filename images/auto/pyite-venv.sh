# pyite/auto: the PYITE Python venv first on PATH in every login shell, and OpenTofu's mirror-only CLI configuration
# (images/auto/Dockerfile)
case ":$PATH:" in
  *:/opt/pyite/venv/bin:*) ;;
  *) PATH=/opt/pyite/venv/bin:$PATH ;;
esac
export PATH
TF_CLI_CONFIG_FILE=${TF_CLI_CONFIG_FILE:-/etc/pyite/tofu.rc}
export TF_CLI_CONFIG_FILE
# every AWS SDK call (OpenTofu's AWS provider, the aws CLI, boto3) goes to the lab's api node, where moto stands in for
# AWS: a service a lab's provider `endpoints {}` leaves out still reaches moto, never the real AWS (#1630)
AWS_ENDPOINT_URL=${AWS_ENDPOINT_URL:-http://api:5000}
export AWS_ENDPOINT_URL
