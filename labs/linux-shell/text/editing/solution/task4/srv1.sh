# In nano: nano ~/.bashrc, add the line at the end, Ctrl+O Enter to write, Ctrl+X to leave.
grep -qx 'export EDITOR=vim' /root/.bashrc || echo 'export EDITOR=vim' >> /root/.bashrc
