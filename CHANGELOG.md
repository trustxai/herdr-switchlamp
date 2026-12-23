# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this
project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.4.0] - 2026-12-23

### Added

- Open at login, off by default: "Open at login" in the menu bar item, through macOS's login
  items (System Settings › General › Login Items, where it can also be turned off; the menu
  shows the system's state). `Switchlamp --login-item on|off|status` does the same from a script.
- The pill also counts the idle agents, after the working ones, with herdr's hollow dot (`○`):
  how many sessions could be closed.

### Changed

- A copy started from an older install of the plugin starts the current install instead and
  quits. `herdr plugin update` keeps the old install, and a login item registered before an
  update points at it. Builds outside herdr's plugin directory are left alone.

## [0.3.1] - 2026-12-23

### Fixed

- The lamp, the pill and the preview open on the same display. A click on the pill on one
  display opened the lamp on the other when its own place was there; now it opens on the pill's
  display (at its own place if that is on the same display, else where the pill is). The pill
  shows on the lamp's display the same way, and a preview left on another display opens next to
  the lamp instead.

## [0.3.0] - 2026-12-22

### Changed

- Collapsed or expanded is the user's choice and stays put: switching apps or screens no longer
  expands or collapses the window, and the choice survives a restart. With two screens, a click
  on an app on the other screen used to expand a collapsed lamp.
- Collapsing by itself while Ghostty is in front is now opt-in (`autoCollapse`, off by default),
  from the menu bar or the pill's menu. 0.2's `collapse` setting is dropped; a 0.2 user who set
  `collapseApps` (and did not turn `collapse` off) keeps collapsing by itself.
- "Move to the other screen" keeps the lamp collapsed or expanded as it was.

### Added

- A `–` at the right end of the lamp's header collapses it to the pill.
- A right click anywhere on the lamp, not only on a row, opens a menu with "Collapse to one line",
  the mode switch, "Mark all done as seen" and "Hide".
- "Collapse to one line" / "Expand the lamp" in the menu bar, and "Expand the lamp" in the pill's
  menu.

## [0.2.0] - 2026-12-22

### Added

- The pill: while Ghostty, herdr's terminal, is in front, the window collapses to one line with
  the blocked, done and working counts, in herdr's colors, and its border flashes when one more
  agent is blocked (red) or done (cyan). Switching to another app opens the full window again;
  a click on the pill opens it until you switch apps. The pill keeps its own place when dragged.
  `collapse` turns it off and `collapseApps` names other terminals; the menu bar item and the
  pill's own menu turn it on and off.

## [0.1.0] - 2026-12-19

First public release.

### Added

- A floating window with every herdr agent, drawn from `switchboard --watch --json`: the agents of
  this Mac and of every machine saved in herdr, in Switchboard's priority order, with herdr's theme
  palette and a terminal font, over every Space and full-screen app, without taking focus.
- Two modes: compact, like herdr's agent panel (two lines per agent), and a table with one line per
  agent (status, machine, workspace, tab, pane). A click on the header switches them; the list
  scrolls under a fixed header.
- A click on a row opens a preview of that session's last lines, in color, from
  `switchboard --preview`. The preview is a normal window: resize it from any edge, move it, and
  it stays where you left it.
- A double click runs `switchboard --goto` to bring the herdr window to that agent.
- "Mark as seen" (a row) and "Mark all done as seen" (menu bar), which send
  `{"ack": "<row id>"}` to the running stream.
- A show/hide shortcut, ⌃⌥⌘L by default and set with `defaults write com.trustxai.switchlamp
  hotkey`, plus the `toggle` and `quit` plugin actions; a menu bar item counts the agents that
  want you.
- A Switchboard older than 0.3.0 is reported in the window, with the command that updates it.
- `demo`, which runs Switchboard with its example agents.

[Unreleased]: https://github.com/trustxai/herdr-switchlamp/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/trustxai/herdr-switchlamp/releases/tag/v0.4.0
[0.3.1]: https://github.com/trustxai/herdr-switchlamp/releases/tag/v0.3.1
[0.3.0]: https://github.com/trustxai/herdr-switchlamp/releases/tag/v0.3.0
[0.2.0]: https://github.com/trustxai/herdr-switchlamp/releases/tag/v0.2.0
[0.1.0]: https://github.com/trustxai/herdr-switchlamp/releases/tag/v0.1.0
