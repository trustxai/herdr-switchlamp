# Opens the made-up session in its own Ghostty instance, left of where Switchlamp sits.
/opt/homebrew/bin/yabai -m rule --add label=lampdemo app="^Ghostty$" manage=off
open -na Ghostty --args --title="~/api — claude" --macos-titlebar-style=transparent --font-size=17 \
  --window-position-x=330 --window-position-y=175 --window-width=104 --window-height=31 \
  -e /bin/sh /tmp/lamp-term.sh
sleep 3
/tmp/lamp-wins "~/api — claude" > /tmp/lamp-term-win.txt
# Ghostty opens it on the active screen: move it to the main one, where the take records.
id=$(cut -d" " -f1 /tmp/lamp-term-win.txt)
/opt/homebrew/bin/yabai -m window "$id" --display 1; sleep 0.5
/opt/homebrew/bin/yabai -m window "$id" --move abs:150:150; sleep 0.5
/opt/homebrew/bin/yabai -m window "$id" --resize abs:1550:840; sleep 0.5
/tmp/lamp-wins "~/api — claude" > /tmp/lamp-term-win.txt
