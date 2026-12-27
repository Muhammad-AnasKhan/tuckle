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
echo "Installed to $target. Start it with: tuckle app"
