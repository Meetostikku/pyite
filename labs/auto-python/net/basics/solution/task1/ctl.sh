# Task 1: the finished hello.py
cat > /root/py/basics/hello.py <<'PY'
# hello.py: the first script. It says which Python runs it.
import platform

version = platform.python_version()
print("ctl runs Python", version)
PY
