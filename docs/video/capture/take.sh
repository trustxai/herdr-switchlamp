# One take: take.sh OUT.mov [rec args...]. Runs in a pane of the Mac's herdr.
OUT=$1; shift
A=$(cat /tmp/lamp-app-path)
"$A/Contents/MacOS/Switchlamp" --quit; sleep 2
defaults write com.trustxai.switchlamp mode compact
/tmp/lamp-click ${REST:-760 960} 0.2 0
open "$A"; sleep 0.8
/tmp/lamp-rec "$OUT" 36 128 130 1792 880 "$@" > /tmp/lamp-rec.log 2>&1 &
R=$!
sleep 19.5
/tmp/lamp-click 1700 342 0.9 1      # click "auth" (finished at ~10 s): the preview opens
sleep 5.5
/tmp/lamp-click 1700 342 0.4 1      # click it again: the preview closes
sleep 0.9
/tmp/lamp-click 1650 190 0.7 1      # click the header: table mode
sleep 5
/tmp/lamp-click ${REST:-760 960} 0.8 0       # cursor out of the way
wait $R
echo TAKE-DONE > /tmp/lamp-take.done
