# Tuckle

Live activities in your Mac's notch, from any script.

[![Tuckle shows how long a test run has left, what Claude is doing, a permission request, and CI passing](docs/tuckle.gif)](docs/tuckle.mp4)

```bash
tuckle run npm test
tuckle push --id deploy --title "Deploying" --progress 0.6
tuckle push --id deploy --state success
```

For Claude Code sessions you see each step as it happens. A small turtle walks while there is work, looks up when you are needed and tucks into his shell when it is quiet.

It also shows what's playing, with previous, play/pause and next buttons.

With nothing going on and no music, the notch is just the notch. While something runs, its app icon and project sit on one side and the number of active projects on the other. Hover to see music, what is running in each project, recent results and, if you turn it on, your next calendar event. It hides behind full-screen apps unless something needs you. A one-line alert appears when something finishes, fails or needs you, unless you are already in the app it came from. If something still needs you after 8 seconds, it appears anyway. Successes make way after 5 seconds and errors after a minute; both stay under recent results.

Click an activity to go back to where it is running. In Warp and the Claude desktop app that is the exact tab or session; elsewhere it is the app. Use `--url` to open something else, such as a CI run.

When Claude Code asks for permission, you can allow or deny that one request from the notch. The full command is always shown, and Claude's own prompt stays usable, so you can answer in either place. Once you do, the request leaves the notch. You can also answer Claude's multiple-choice questions. Plans and very long requests are only announced.

The menu bar icon has settings for music, sounds, CI, your next event, approvals, opening at login and which events open the notch.

It needs no permissions, except calendar access if you turn on your next event.

**Status:** early. Built and used on one MacBook Pro with macOS 26. Displays without a notch and full-screen apps are handled in code but haven't been tested yet, so reports are welcome.

## Install

```bash
brew install muhammad-anaskhan/tap/tuckle
tuckle login on
tuckle setup
```

The second line starts Tuckle, now and whenever you log in. The third connects Claude Code and Codex. Homebrew builds Tuckle on your Mac, which needs macOS 14 or later and Xcode 15.3 or later.

After `brew upgrade`, run `tuckle login on` again to restart it. To uninstall, run `tuckle remove`, `tuckle login off` and `tuckle quit` first. Run `tuckle help` for every option.

To build it yourself, clone this repository and run `./install.sh`, which installs to `~/.local/bin`.

## Connect your coding agents

```bash
tuckle setup
```

This adds Tuckle's hooks to Claude Code and Codex, whichever you have, next to any hooks you already use. The original file is kept as `settings.json.before-tuckle` or `hooks.json.before-tuckle`; keys in the new file are sorted. Undo it with `tuckle remove`. Codex asks you to trust new hooks: run `/hooks` in Codex once.

Codex support follows its documentation and hasn't been tested with live sessions yet.

## Show long terminal commands by themselves

Add this to `~/.zshrc`, and any command that takes longer than 10 seconds shows up without `tuckle run`:

```bash
eval "$(tuckle shell)"
```

Editors, shells and servers such as `npm run dev` are skipped. Set `TUCKLE_AFTER` (seconds) or `TUCKLE_IGNORE` (a pattern) before that line to change this.

Tuckle remembers how long each command took in each project, so the next time it can say how long is left. It keeps the last five times on your Mac under a hash of the command, never the command itself.

## Reply and fix from the notch

When a Claude Code session finishes, hover and press **Reply** to tell it what to do next. It carries on without you going back to it. This uses a background hook that `tuckle setup` adds, and it leaves scripts that run `claude -p` alone. Claude gets your reply as a note from that hook, not as a message typed by you, so it may still ask you to confirm something important in Claude itself.

When a command or CI run fails, **Fix it** opens Claude in that project with the problem filled in. You read it and press Return. Needs the Claude desktop app.

## The turtle

Anything whose progress is known gets a turtle that walks along the top of your screen. He starts at the left edge and is home when it's done. While music plays, the cover and moving bars sit beside the notch, and he dances when you hover. Both can be turned off in the menu.

## Ask from a script

```bash
tuckle ask "Deploy to production?" && ./deploy.sh
target=$(tuckle ask "Deploy where?" --options staging,production)
```

The question appears in the notch with a button for each answer, and the script waits. Yes exits with 0 and No with 1. Without an answer it exits with 2, so nothing goes ahead by accident.

## Focus, and where the time went

`tuckle focus` starts 25 minutes in which only what needs you or fails opens the notch. `tuckle today` prints how long something was running in each project today, such as a command or an agent at work. That isn't the same as the hours you worked. It stays on your Mac.

## Follow CI after a push

With the shell code above, or when Claude Code or Codex runs `git push`, Tuckle follows the commit's GitHub Actions runs and tells you when they pass or fail. Click to open them. Needs the [GitHub CLI](https://cli.github.com), signed in. Run `tuckle ci` to follow the current commit yourself, or turn it off in the menu.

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
Tests/stress.py
./demo.sh
```

`stress.py` tries to break a hidden copy of the app: floods, bad input, freezes, crashes, and requests answered elsewhere. `demo.sh` walks through everything Tuckle shows. MIT licensed.

The layout takes inspiration from [Coucou](https://github.com/Louis-CFM/coucou) and [MioIsland](https://github.com/MioMioOS/MioIsland). No code or artwork from either is used.
