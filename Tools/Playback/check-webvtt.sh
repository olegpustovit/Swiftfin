#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
output=$(mktemp -d)
trap 'rm -rf "$output"' EXIT
swiftc -swift-version 6 Shared/Objects/MediaPlayerManager/Players/WebVTT.swift Tools/Playback/CheckWebVTT.swift -o "$output/check-webvtt"
"$output/check-webvtt"
