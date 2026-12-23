# Security policy

## Supported versions

Only the latest release is supported. Fixes land on `main` and ship in the next release.

| Version | Supported |
| ------- | --------- |
| 0.4.x   | Yes       |
| 0.3.x   | No        |
| 0.2.x   | No        |
| 0.1.x   | No        |

## Reporting a vulnerability

Report it privately through GitHub: **Security › Report a vulnerability** on this repository
(private vulnerability reporting). Please do not open a public issue for it.

Include what you found, how to reproduce it, and what it lets someone do. You will get an answer
within a week.

## What Switchlamp does on your Mac

It runs Switchboard (`switchboard --watch --json`, `--goto`, `--preview`) with `/usr/bin/python3`,
asks herdr where Switchboard is installed (`herdr plugin list`), and reads the theme name from
herdr's `config.toml`. It opens no network connection itself. A double click asks macOS for
permission to control Ghostty, to bring the herdr window to an agent; it sends nothing to any agent.
