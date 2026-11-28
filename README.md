# Rampart

[![CI](https://github.com/Hxagow/rampart/actions/workflows/ci.yml/badge.svg)](https://github.com/Hxagow/rampart/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Hxagow/rampart)](https://github.com/Hxagow/rampart/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)

Block distracting websites on a weekly schedule. Rampart is a macOS menu bar app that combines [SelfControl](https://github.com/SelfControlApp/selfcontrol)-style blocking with a built-in scheduler.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img alt="Rampart's weekly schedule and menu bar panel" src="docs/images/hero.png">
</picture>

## Features

- **Weekly schedule**: drag to create time windows, copy a day to the whole week, overnight windows supported.
- **Block now** from the menu bar, from 15 minutes to 24 hours.
- **No way out**: a block lasts until it ends, even if you quit the app, edit the list or restart your Mac.
- **One password, once**: the blocking service is installed a single time, then schedules run on their own.
- Blocklist or allowlist, imports SelfControl `.selfcontrol` files. English and French.

## Install

1. Download `Rampart.zip` from the [latest release](https://github.com/Hxagow/rampart/releases/latest), unzip it and move `Rampart.app` to Applications.
2. The app is not notarized: the first time, Control-click it and choose **Open**.
3. Click **Install** when asked and enter your administrator password. That's the only time it is needed.

## Use

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-dark.png">
  <img align="right" width="320" alt="Menu bar panel during a block" src="docs/images/menu.png">
</picture>

Click the shield in the menu bar, pick a duration and click **Block**.

For a recurring schedule, open **Schedule & Websites…**, drag across a day to create a time window, add the websites to block, then click **Apply**. Rampart blocks them during each window, even when the app is closed.

<br clear="right">

## How it works

A small root service applies the schedule. Like SelfControl, it blocks websites through `/etc/hosts` and the `pf` firewall, checks every few seconds that the rules are still in place, and removes them when the block ends.

## Build from source

Requires Xcode 15 or later.

```bash
git clone https://github.com/Hxagow/rampart.git
cd rampart
swift test
./build.sh   # creates dist/Rampart.app
```

## License

[MIT](LICENSE). Rampart is an independent project, not affiliated with SelfControl; its blocking approach is reimplemented in Swift.
