# one agent at a time, taking turns: round robin with memory
sed -i 's/^strategy=.*/strategy=rrmemory/' /etc/asterisk/queues.conf
asterisk -rx "module reload app_queue.so" >/dev/null
