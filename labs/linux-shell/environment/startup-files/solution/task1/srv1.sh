mkdir -p /root/answers
sed -i '/^echo "marker: /d' /etc/profile /etc/bash.bashrc /home/alice/.profile /home/alice/.bashrc
echo .bashrc > /root/answers/nonlogin-file
