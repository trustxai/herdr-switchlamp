# Switchlamp

Every [herdr](https://herdr.dev) agent in a small floating window on your Mac, in the same
priority order as herdr's agent panel: what is blocked first, then what finished, then what
is working, then the idle ones.

Telephone operators did not wait for a bell: each line on the switchboard had a lamp that lit
up when someone called. Switchlamp is that lamp panel for your agents. Put it on the screen
next to you and you see an agent finish without switching tabs, Spaces, or listening for the
sound.

- **Floats everywhere**: over every Space and over full-screen apps, and it never takes focus.
- **Looks like herdr**: two lines per agent (`● machine · workspace · tab` / agent), the
  colors of your herdr theme and a terminal font.
- **Every machine**: the agents of this Mac and of every machine saved in herdr
  (`herdr machine add`), in one list, as [Switchboard](https://github.com/trustxai/herdr-switchboard)
  orders them.
- **Out of the way when you need the room**: the `–` in its header collapses it to a one-line
  pill with the blocked, done, working and idle counts, which flashes when one more agent is blocked or
  done; a click on the pill expands it again. It stays as you left it when you switch apps or
  screens. It can also collapse by itself while Ghostty (herdr's terminal) is in front.
- **Peek, then jump**: a click shows the session's last lines; a double click brings your herdr
  window to that agent.
- **Read-only**: it never sends anything to an agent; a double click only moves your herdr
  window.

<p>
  <img src="docs/compact.png" width="256" alt="Compact mode: two lines per agent, as in herdr's agent panel, blocked first, then done, working and idle">
  &nbsp;
  <img src="docs/table.png" width="560" alt="Table mode: one line per agent with status, machine, workspace, tab and pane">
</p>

The images show Switchboard's example agents (the `demo` setting, below).

## Requirements

- macOS 13.5 or newer, and the Xcode Command Line Tools 15 or newer (`xcode-select --install`),
  for Swift 5.9: herdr builds the app from source when it installs the plugin.
- herdr 0.9.5 or newer.
- [Switchboard](https://github.com/trustxai/herdr-switchboard) 0.3.0 or newer, which reads the
  agents of every machine and decides their order and what is `done`. With an older one the
  window says so and waits for the update.

## Install

```sh
herdr plugin install trustxai/herdr-switchboard   # if you do not have it yet
herdr plugin update trustxai.switchboard          # if you do: Switchlamp needs 0.3.0 or newer
herdr plugin install trustxai/herdr-switchlamp
```

## Open it

```sh
herdr plugin action invoke toggle --plugin trustxai.switchlamp
```

This starts the app and shows the window, at the top right of your second screen (or the only
one), with a `○` in the menu bar. Drag the window anywhere; it remembers where.

- **Open at login is off until you turn it on**, in the menu bar item ("Open at login"). It then
  shows in System Settings › General › Login Items, where you can also turn it off. Without it,
  after a restart run the same command again, or the herdr key below. From a script:
  `Switchlamp --login-item on|off|status`, with the binary in the plugin's
  `dist/Switchlamp.app/Contents/MacOS/`.
- **⌃⌥⌘L works only while the app is running.** It is the app's own shortcut: once Switchlamp
  runs, it shows and hides the window from any app; before that, it does nothing.

The first time you double-click a row, macOS asks whether Switchlamp may control Ghostty: the jump
types herdr's navigator keys into your herdr window through it. Allow it once. The app is built on
your Mac and signed there, so after an update macOS may ask again.

To open it from herdr, also after a restart, bind the toggle action to a key in
`~/.config/herdr/config.toml`. Unlike ⌃⌥⌘L, it starts the app when it is not running:

```toml
[[keys.command]]
key = "prefix+l"
type = "plugin_action"
command = "trustxai.switchlamp.toggle"
description = "switchlamp"
```

A herdr key runs its action on the machine the herdr window is showing. So this one works while
the window shows this Mac, and does nothing while it shows a saved machine, which does not have
Switchlamp (it is a macOS app). Use the app's shortcut there.

## Use

| | |
|---|---|
| Click a row | a preview of that session (its last lines, in color) opens beside the lamp; click again to close it |
| Double-click a row | jump to that agent in your herdr window |
| Right-click a row | jump, preview, mark as seen (one or every done agent), collapse, switch the mode, or hide |
| Right-click elsewhere | collapse, switch the mode, mark every done agent as seen, or hide |
| Click the header | switch between compact (herdr's panel, two lines per agent) and table (one line per agent: status, machine, workspace, tab, pane) |
| Click `–` (header, right end) | collapse to the pill |
| Scroll | the rest of the agents; the header stays |
| Drag the window | move it (the position is kept) |
| ⌃⌥⌘L (configurable) | show or hide it, from any app |
| The pill | click it to expand the window, drag it to move it (it keeps its own place), right-click to expand, hide, or turn on collapsing by itself. The window opens on the pill's display, and the pill shows on the window's: each at its own place when that is on the same display, else at the other's top-left corner |
| The preview window | a normal window: resize it from any edge or corner, move it by its top bar. Once moved or resized it stays where you left it (remembered) and no longer follows the lamp, as long as the lamp is on that display; with the lamp on another one, it opens next to the lamp. The menu bar's "Put the preview next to the lamp" docks it again |
| Menu bar `○` / `● N` / `◌` | N agents want you (blocked or done); `◌` means the rows are not live. The menu shows/hides it, switches the mode, collapses or expands it, turns collapsing by itself on or off, turns opening at login on or off, marks every done agent as seen, moves it to the other screen, quits |

<img src="docs/preview.png" width="710" alt="The preview window: the last lines of one session, in the terminal's colors">

**Mark as seen.** A `done` row stays done until Switchboard knows you saw that work: you jumped to
it (from here or from Switchboard's popup), or you opened the popup on its tab. herdr's own panel
can show such work as seen earlier, for example after its window attaches again. "Mark as seen"
(one row) and "Mark all done as seen" (menu bar) line the window up with it. They last while
Switchlamp's connection to Switchboard runs: after a restart of Switchlamp or of that connection,
those rows show `done` again until you jump to them.

A machine that never answered shows as one gray `offline` row; one that is slow shows its
cached rows and its age at the bottom. If Switchboard itself stops, the last rows stay dimmed
with the reason at the bottom until it is back.

## Settings

Everything has a default. To change one:

```sh
defaults write com.trustxai.switchlamp columns -int 40       # compact width, in columns (34)
defaults write com.trustxai.switchlamp maxAgents -int 20     # compact rows before scrolling (12)
defaults write com.trustxai.switchlamp tableColumns -int 100 # table width, in columns (84)
defaults write com.trustxai.switchlamp tableRows -int 30     # table rows before scrolling (24)
defaults write com.trustxai.switchlamp previewLines -int 60  # lines in the preview (40)
defaults write com.trustxai.switchlamp theme dracula         # palette (herdr's theme)
defaults write com.trustxai.switchlamp fontName Menlo-Regular
defaults write com.trustxai.switchlamp fontSize -float 13
defaults write com.trustxai.switchlamp opacity -float 0.9
defaults write com.trustxai.switchlamp hotkey "cmd+shift+space" # show/hide; "off" for none
defaults write com.trustxai.switchlamp demo -bool true        # Switchboard's example agents
defaults write com.trustxai.switchlamp autoCollapse -bool true # collapse by itself in the terminal
defaults write com.trustxai.switchlamp collapseApps -array com.mitchellh.ghostty com.googlecode.iterm2
defaults write com.trustxai.switchlamp herdrPath /path/to/herdr        # when herdr is elsewhere
defaults write com.trustxai.switchlamp switchboardRoot /path/to/herdr-switchboard  # a checkout
```

Switchlamp looks for herdr in `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin`, and asks
herdr where Switchboard is installed. Set `herdrPath` if herdr is somewhere else, and
`switchboardRoot` to run another copy of Switchboard (its `bin/switchboard` is used, without
the version check, since a checkout between releases still carries the last version number).

Collapsed or expanded is yours to choose, and it is kept when you switch apps or screens and
across restarts. With `autoCollapse` on (off by default; also in the menus), it collapses by
itself while one of `collapseApps` is in front and expands with any other app in front; a
collapse or expand by hand then lasts until another app comes to the front. `collapseApps` lists
those apps by bundle identifier; the default is Ghostty. macOS tells which app is in front, not
which of its windows, so any Ghostty window collapses it, not only herdr's.

The shortcut is modifiers and one key joined with `+`: `ctrl`, `alt` (or `opt`), `shift`,
`cmd`, then a letter, a digit, `space`, an arrow (`left`…) or `f1`–`f20`. A function key may
go alone (`f13`); anything else needs a modifier. If the text is not a shortcut, the default
stays and the window says so; if another app holds it, the menu bar says so.

Then quit and reopen it. Palettes: `catppuccin`, `catppuccin-latte`, `dracula`, `gruvbox`,
`nord`, `tokyo-night`. By default it uses the one named in herdr's `[theme]`, and `catppuccin`
for any other theme. The font defaults to the first of Hack Nerd Font, JetBrains Mono and
Menlo that is installed.

**Updates and opening at login.** `herdr plugin update` installs the new version in a new
directory and keeps the old one, while the login item points at the copy that registered it. So
a copy started from an older install asks herdr for the current one, starts it instead and
quits. Copies outside herdr's plugin directory (a checkout you build) never do that.

## How it works

Switchlamp runs `switchboard --watch --json` and draws each document it prints
(`switchboard-rows/1`): Switchboard reads this Mac's herdr every second and each saved machine
every few seconds over your existing SSH connections, and prints the rows again when they
change. A double click runs `switchboard --goto <row>`, which brings the herdr window to that
agent and records the pick, and the preview runs `switchboard --preview <row>`. Switchlamp
itself opens no connection: besides running Switchboard, it asks herdr where Switchboard is
installed (`herdr plugin list`) and reads the theme name from herdr's `config.toml`.

After `herdr plugin update`, quit Switchlamp (menu bar → Quit) and toggle it again so the new
build runs.

## Uninstall

```sh
herdr plugin action invoke quit --plugin trustxai.switchlamp
herdr plugin uninstall trustxai.switchlamp
defaults delete com.trustxai.switchlamp
```

## License

Apache-2.0. See [LICENSE](LICENSE).
