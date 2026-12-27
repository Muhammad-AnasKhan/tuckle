#!/bin/sh
# Builds Tuckle and installs it to ~/.local/bin, or to the folder given as the first argument.
set -e
cd "$(dirname "$0")"
target="${1:-$HOME/.local/bin}"
swift build -c release --scratch-path .build/release-build
built=".build/release-build/release"
mkdir -p "$target"
for name in tuckle tuckle-media; do
  cp "$built/$name" "$target/.$name.new"
done
codesign --force --sign - --identifier dev.tuckle "$target/.tuckle.new"
# macOS only shares now-playing data with identifiers that start with com.apple.
codesign --force --sign - --identifier com.apple.tuckle.media "$target/.tuckle-media.new"
for name in tuckle tuckle-media; do
  mv -f "$target/.$name.new" "$target/$name"
done
# A running copy keeps using the old version until it is restarted.
job="gui/$(id -u)/dev.tuckle.app"
if [ "$target" = "$HOME/.local/bin" ] && launchctl print "$job" >/dev/null 2>&1; then
  launchctl kickstart -k "$job"
  echo "Installed to $target and restarted."
else
  echo "Installed to $target. Start it with: tuckle app"
fi
