# Task 3: Git looked for hooks in core.hooksPath (an empty folder), so .git/hooks/pre-commit never ran
git config --global --unset-all core.hooksPath
cd /root/routers && pre-commit install >/dev/null
true
