#!/bin/sh
# A made-up agent session, for the demo video: what you are working in while another agent
# finishes. Nothing here is real.
printf '\033[?25l\033[2J\033[H'
B='\033[1m'; D='\033[2m'; G='\033[32m'; O='\033[38;5;173m'; R='\033[0m'; W='\033[97m'
p() { printf "$1\n"; }
p ""
p "${D}>${R} ${W}Fix the stale reads after a user is updated, and keep the tests green${R}"
p ""
p "${W}●${R} ${B}Read${R}(app/users/cache.py)"
p "  ${D}⎿  Read 118 lines${R}"
p ""
p "${W}●${R} The cache is filled on read but never cleared on write, so an update"
p "  leaves the old user in it for up to five minutes. I'll drop the key on"
p "  every write and add a test that reads right after an update."
p ""
p "${W}●${R} ${B}Update${R}(app/users/cache.py)"
p "  ${D}⎿  Updated app/users/cache.py with 14 additions and 2 removals${R}"
p ""
p "${W}●${R} ${B}Update${R}(tests/users/test_cache.py)"
p "  ${D}⎿  Updated tests/users/test_cache.py with 31 additions${R}"
p ""
p "${W}●${R} ${B}Bash${R}(pytest tests/users -q)"
p "  ${D}⎿  ${G}38 passed${R}${D} in 4.12s${R}"
p ""
p "${W}●${R} Now the bulk update path, which writes through a different function…"
p ""
s=0; i=0
while :; do
  for c in '✻' '✶' '✳' '✢' '·' '✢' '✳' '✶'; do
    t=$((72 + s / 5))
    printf "\r${O}%s Invalidating on bulk updates… ${R}${D}(%dm %02ds · ↓ 3.4k tokens · esc to interrupt)${R}  " "$c" $((t / 60)) $((t % 60))
    sleep 0.2; s=$((s + 1))
  done
done
