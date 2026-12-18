# pyite/auto: the PYITE Python venv first on PATH in every login shell (images/auto/Dockerfile)
case ":$PATH:" in
  *:/opt/pyite/venv/bin:*) ;;
  *) PATH=/opt/pyite/venv/bin:$PATH ;;
esac
export PATH
