# pyite/auto: the PYITE Python venv first on PATH in every login shell, and OpenTofu's mirror-only CLI configuration
# (images/auto/Dockerfile)
case ":$PATH:" in
  *:/opt/pyite/venv/bin:*) ;;
  *) PATH=/opt/pyite/venv/bin:$PATH ;;
esac
export PATH
TF_CLI_CONFIG_FILE=${TF_CLI_CONFIG_FILE:-/etc/pyite/tofu.rc}
export TF_CLI_CONFIG_FILE
