# Closes only the demo Ghostty instance (by its arguments, never another Ghostty) and the rule.
pkill -f -- "--title=~/api — claude" ; sleep 1
/opt/homebrew/bin/yabai -m rule --remove lampdemo 2>/dev/null; true
