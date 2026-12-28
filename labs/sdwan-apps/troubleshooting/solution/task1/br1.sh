# saas-pick's list had video.example's exits the wrong way round ("hq direct"), so it chose head office
# whenever head office was good, which is always. The intent is breakout first; saas-pick reads its
# list every round and removes the /32 for 192.0.2.10 from table 200 itself.
sed -i 's/^app video.example\(  *\)443 20  hq direct$/app video.example\1443 20  direct hq/' /etc/saas-pick.conf
true
