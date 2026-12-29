# The learner's prompt names the lab node, as on the installed PYITE (`pc1:~#`).
[ -n "$PYITE_NODE" ] && PS1="\[\033[1;36m\]$PYITE_NODE\[\033[0m\]:\w# "
export TERM=${TERM:-xterm-256color}
