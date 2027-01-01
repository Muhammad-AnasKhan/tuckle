#!/bin/sh
# Makes dist/tuckle-VERSION.tar.gz, ready to run on Apple silicon and Intel, and prints what the Homebrew formula needs.
set -e
cd "$(dirname "$0")"
version=$(sed -n 's/.*version = "\(.*\)".*/\1/p' Sources/TuckleCore/Version.swift)
swift build -c release --scratch-path .build/package --arch arm64 --arch x86_64
built=$(swift build -c release --scratch-path .build/package --arch arm64 --arch x86_64 --show-bin-path)
folder="dist/tuckle-$version"
mkdir -p "$folder"
cp "$built/tuckle" "$built/tuckle-media" LICENSE "$folder/"
strip -x "$folder/tuckle" "$folder/tuckle-media"
codesign --force --sign - --identifier dev.tuckle "$folder/tuckle"
# macOS only shares now-playing data with identifiers that start with com.apple.
codesign --force --sign - --identifier com.apple.tuckle.media "$folder/tuckle-media"
COPYFILE_DISABLE=1 tar -czf "$folder.tar.gz" -C dist "tuckle-$version"
shasum -a 256 "$folder.tar.gz"
