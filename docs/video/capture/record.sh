# Variant 3 again: a large terminal behind, Switchlamp on top of it. Runs in a pane of the Mac's herdr.
D=com.trustxai.switchlamp
defaults export $D /tmp/lamp-defaults-backup.plist
defaults write $D demo -bool true; defaults write $D fontSize -float 24; defaults write $D maxAgents -int 11
defaults write $D tableRows -int 18; defaults write $D topLeft -string "{1400, 910}"
defaults write $D previewFrame -string "{{160, 380}, {1180, 500}}"
sh /tmp/lamp-term-open.sh
rm -f /tmp/lamp-take.done; REST="900 1050" sh /tmp/lamp-take.sh /tmp/lamp-v3b.mov alpha "~/api — claude"; cat /tmp/lamp-rec.log > /tmp/lamp-v3b.log
cat /tmp/lamp-term-win.txt >> /tmp/lamp-v3b.log
sh /tmp/lamp-term-close.sh
A=$(cat /tmp/lamp-app-path); "$A/Contents/MacOS/Switchlamp" --quit; sleep 2
defaults delete $D; defaults import $D /tmp/lamp-defaults-backup.plist; open "$A"
echo ALL-DONE > /tmp/lamp-takes.done
