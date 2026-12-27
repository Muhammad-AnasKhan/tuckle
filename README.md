# Tuckle

Live activities in your Mac's notch, from any script.

```bash
tuckle run npm test
tuckle push --id deploy --title "Deploying" --progress 0.6
tuckle push --id deploy --state success
```

For Claude Code sessions you see each step as it happens, and the lines it is changing. A small turtle walks while there is work, looks up when you are needed and tucks into his shell when it is quiet.

It also shows what's playing, with previous, play/pause and next buttons.

With nothing going on, the notch is just the notch. While something runs, its app icon and name sit on one side and the number of active items on the other. Hover to see music, what is running, recent results and, if you turn it on, your next calendar event. It hides behind full-screen apps unless something needs you. A one-line alert appears when something finishes, fails or needs you, unless you are already in the app it came from. Successes make way after 5 seconds and errors after a minute; both stay under recent results.

Click an activity to go back to where it is running. In Warp and the Claude desktop app that is the exact tab or session; elsewhere it is the app. Use `--url` to open something else, such as a CI run.

When Claude Code asks for permission, you can allow or deny that one request from the notch. The full command is always shown, and Claude's own prompt stays usable, so you can answer in either place. You can also answer Claude's multiple-choice questions. Plans and very long requests are only announced.

The menu bar icon has settings for music, your next event, approvals, opening at login and which events open the notch.

It needs no permissions, except calendar access if you turn on your next event.

**Status:** early. Built and used on one MacBook Pro with macOS 26. Displays without a notch and full-screen apps are handled in code but haven't been tested yet, so reports are welcome.

## Install

Requires macOS 14 or later and Swift 5.10 or later, which comes with Xcode.

```bash
git clone https://github.com/Muhammad-AnasKhan/tuckle.git
cd tuckle
./install.sh
tuckle app
```

This installs `tuckle` and `tuckle-media` to `~/.local/bin`, which needs to be on your `PATH`. Pass another folder to install there instead, but keep the two together. Stop the app with `tuckle quit`. Run `tuckle login on` to start it when you log in. Run `tuckle help` for every option.

## Claude Code

Shows each session as working, waiting for you, or finished. Add this to `~/.claude/settings.json`, merging it with any hooks you already have. `Interrupt` needs Claude Code 2.1.335 or later.

```json
{
  "hooks": {
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }],
    "PreToolUse": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }],
    "PostToolUse": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }],
    "PermissionRequest": [{ "hooks": [{ "type": "command", "command": "tuckle hook", "timeout": 600 }] }],
    "Notification": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }],
    "Stop": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }],
    "StopFailure": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }],
    "Interrupt": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }],
    "SessionEnd": [{ "hooks": [{ "type": "command", "command": "tuckle hook" }] }]
  }
}
```

## Protocol

The CLI sends one JSON line to a Unix socket at `~/Library/Application Support/Tuckle/tuckle.sock` (override it with `TUCKLE_SOCKET`) and gets one JSON line back:

```json
{"command":"push","id":"deploy","title":"Deploying","progress":0.6,"state":"running"}
```

## Music and private APIs

macOS has no public API for reading what other apps are playing, so `tuckle-media` uses Apple's private MediaRemote framework. Since macOS 15.4 that only answers processes whose identifier starts with `com.apple.`, so `install.sh` signs the helper as `com.apple.tuckle.media`. A macOS update could stop this working. It runs as a separate process, so everything else in Tuckle would carry on.

## Development

```bash
swift test
./demo.sh
```

`demo.sh` walks through everything Tuckle shows. MIT licensed.

The layout takes inspiration from [Coucou](https://github.com/Louis-CFM/coucou) and [MioIsland](https://github.com/MioMioOS/MioIsland). No code or artwork from either is used.
