# The demo video

These are the sources of the launch video: about 36 seconds at 1920×1080 and 30 fps, with
narration. Switchlamp runs with its `demo` setting (Switchboard's sample agents) over a made-up
agent session in a terminal; nothing in it is real. Nothing here is needed to use the plugin.

The rendered files are not kept in the repository: what the commands below download or write is
ignored by git (see `.gitignore`).

## How it is made

Switchlamp is a window on the desktop, not a terminal program, so the footage is a screen
recording, not a [VHS](https://github.com/charmbracelet/vhs) tape:

1. `capture/record.sh` sets Switchlamp's demo layout, opens the made-up session in a terminal
   window, and runs `capture/take.sh`: it starts Switchlamp, records 36 seconds while a script
   clicks a row (the preview), clicks it again, and clicks the header (the table), then puts
   everything back as it was.
2. `capture/rec.swift` records with ScreenCaptureKit, on a transparent background, as ProRes 4444.
   With a window title it records an explicit list of windows: Switchlamp's and that one, and
   nothing else on the screen.
3. `fit_schedule.py --alpha` fits the footage to the narration, keeping the transparency.
4. The Remotion project puts the windows over a desktop background, moves the camera, and adds
   the captions, the intro and the end card. `check_video.py` checks the result.

## The pieces

| File | What it does |
| --- | --- |
| `capture/rec.swift` | The recorder: `rec OUT.mov SECONDS X Y W H [alpha] [window title]`, a rectangle in global screen coordinates. It needs Screen Recording for the app it runs in. |
| `capture/click.swift` | Glides the cursor to a point and clicks it: `click X Y [seconds] [count]`. It needs Accessibility. |
| `capture/wins.swift` · `capture/winids.swift` | The on-screen windows with a given title, or Switchlamp's windows, with their bounds. |
| `capture/term.sh` | The made-up agent session shown in the terminal. |
| `capture/term-open.sh` · `capture/term-close.sh` | Open that session in its own Ghostty instance at a fixed place and size (with a temporary yabai rule, so the tiling leaves it alone), and close only that instance. |
| `capture/take.sh` · `capture/record.sh` | One take, and the whole recording with the setup and the cleanup. |
| `capture/leakcheck.py` | Counts the opaque pixels of a frame outside the rectangles you allow: a check, before anyone looks at a frame, that nothing else got into the recording. |
| `fit_schedule.py` | Cuts each beat out of the footage and holds its last frame until its line has had room; writes `remotion/public/terminal-timed.mov` and `remotion/src/schedule.json`. |
| `el.py` | ElevenLabs client, standard library only: `el.py batch` writes one MP3 per line to `remotion/public/voice/`. |
| `check_video.py` | Checks the voice slots, the loudness and the final file. |
| `remotion/` | The composition (`src/Demo.jsx`), driven by `src/video.json`: the beats, their lines and captions, the camera (`shot` per beat, extra `moves` inside a beat), the highlight box, the theme and the cards. |

## What you need

| Tool | Version | For |
| --- | --- | --- |
| macOS, with a 1920×1080 main display | 13.5 or newer | the take: its coordinates assume that display |
| Switchlamp and Switchboard | 0.1.0 and 0.3.0 or newer | what is recorded |
| Ghostty and yabai | any recent | the terminal window behind Switchlamp |
| Swift (Xcode Command Line Tools) | 5.9 or newer | `capture/*.swift` |
| ffmpeg and ffprobe | 8 | ProRes, the fitting, the checks |
| Node.js and npm | 22 or newer | Remotion |
| Remotion | 4.0.543 | the composition; pinned by `remotion/package-lock.json` |
| ElevenLabs | model `eleven_v4` | the narration |

The take runs in a terminal of the Mac's own session, which has Screen Recording and Accessibility
(over ssh, macOS gives neither). It moves the cursor and clicks for about 40 seconds: leave the
mouse alone. `record.sh` saves Switchlamp's settings first and restores them at the end.

**The voice** of the launch video is the voice of the person who made it, and it is not in this
repository. Set `ELEVENLABS_VOICE_ID` to a voice your account can use (`python3 el.py voices`
lists them). The key is read from `~/.config/elevenlabs/api_key`.

## Commands, in order

```sh
# On the Mac, in a terminal of its own session (the capture scripts expect to be in /tmp):
for f in capture/*.sh; do cp "$f" "/tmp/lamp-$(basename "$f")"; done
swiftc -O -o /tmp/lamp-rec capture/rec.swift
swiftc -O -o /tmp/lamp-click capture/click.swift
swiftc -O -o /tmp/lamp-wins capture/wins.swift
echo "$(herdr plugin list --json | python3 -c 'import json,sys; print([p["plugin_root"] for p in json.load(sys.stdin)["result"]["plugins"] if p["plugin_id"]=="trustxai.switchlamp"][0])')/dist/Switchlamp.app" > /tmp/lamp-app-path
sh /tmp/lamp-record.sh                      # writes /tmp/lamp-v3b.mov

# Constant frame rate (ScreenCaptureKit sends a frame only when something changes), then fit:
mkdir -p out && ffmpeg -i /tmp/lamp-v3b.mov -vf fps=30 -c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le out/terminal.mov
ELEVENLABS_VOICE_ID=<voice> python3 el.py batch remotion/src/video.json remotion/public/voice
python3 fit_schedule.py remotion/src/video.json --footage out/terminal.mov --voice-dir remotion/public/voice \
  --out remotion/public/terminal-timed.mov --schedule remotion/src/schedule.json --alpha

# Render, set the loudness, check:
(cd remotion && npm ci && npx remotion render src/index.jsx Demo ../out/raw.mp4)
ffmpeg -i out/raw.mp4 -c:v copy -af loudnorm=I=-16:TP=-1.5:LRA=11 -ar 48000 -c:a aac -b:a 192k -movflags +faststart out/switchlamp-demo.mp4
python3 check_video.py voice out/switchlamp-demo.mp4 remotion/src/schedule.json
python3 check_video.py loudness out/switchlamp-demo.mp4
python3 check_video.py final out/switchlamp-demo.mp4 --schedule remotion/src/schedule.json
```

Before looking at a frame of a new take, check it: `capture/leakcheck.py` on a raw RGBA frame
(`ffmpeg -ss <t> -i take.mov -frames:v 1 -f rawvideo -pix_fmt rgba frame.rgba`) with the rectangles
where the windows are allowed to be.
