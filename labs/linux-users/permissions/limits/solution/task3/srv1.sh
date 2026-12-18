printf '# Close idle login shells after 15 minutes.\nTMOUT=900\nreadonly TMOUT\nexport TMOUT\n' > /etc/profile.d/office-timeout.sh
