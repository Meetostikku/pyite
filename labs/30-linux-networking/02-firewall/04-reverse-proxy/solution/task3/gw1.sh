grep -q 'X-Forwarded-For' /etc/nginx/sites-available/office || \
  sed -i 's|^        proxy_pass http://office_web;$|        proxy_pass http://office_web;\n        proxy_set_header Host $host;\n        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;|' /etc/nginx/sites-available/office
nginx -t && systemctl reload nginx.service
