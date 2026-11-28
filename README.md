# Rampart

[![CI](https://github.com/Hxagow/rampart/actions/workflows/ci.yml/badge.svg)](https://github.com/Hxagow/rampart/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Hxagow/rampart)](https://github.com/Hxagow/rampart/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)

![Rampart: guard your focus, on your schedule](docs/images/banner.jpg)

<p align="center">
  <a href="https://github.com/Hxagow/rampart/releases/latest/download/Rampart.zip"><img alt="Download for macOS" src="https://img.shields.io/badge/Download_for_macOS-2F6BFF?style=for-the-badge&logo=apple&logoColor=white" height="44"></a>
</p>

Block distracting websites on a weekly schedule. Rampart is a macOS menu bar app that combines [SelfControl](https://github.com/SelfControlApp/selfcontrol)-style blocking with a built-in scheduler.

## Features

![Draw your week, block in one click, no way out](docs/images/features.jpg)

- **One password, once**: the blocking service is installed a single time, then schedules run on their own.
- Overnight windows, blocklist or allowlist, imports SelfControl `.selfcontrol` files. English and French.

## Install

1. [Download Rampart](https://github.com/Hxagow/rampart/releases/latest/download/Rampart.zip), unzip it and move `Rampart.app` to Applications.
2. The app is not notarized: the first time, Control-click it and choose **Open**.
3. Click **Install** when asked and enter your administrator password. That's the only time it is needed.

## Use

Click the shield in the menu bar, pick a duration and click **Block**.

For a recurring schedule, open **Schedule & Websites…**, drag across a day to create a time window, add the websites to block, then click **Apply**. Rampart blocks them during each window, even when the app is closed.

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
