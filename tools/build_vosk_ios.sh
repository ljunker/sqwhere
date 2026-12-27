#!/bin/sh
# Copyright (C) 2026 Lars Junker
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the Vosk library for the iPad and its simulator to build/vosk-ios, because there
# is none to download. The language model is the same as on the Mac, see fetch_vosk.sh.
set -eu
cd "$(dirname "$0")/.."
target=build/vosk-ios
if [ -d $target ]; then echo "$target ist schon da."; exit 0; fi
command -v cmake > /dev/null || { echo "CMake fehlt: brew install cmake"; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fetch() { # name commit
  git init -q "$work/sources/$1"
  git -C "$work/sources/$1" fetch -q --depth 1 "https://github.com/alphacep/$1" "$2"
  git -C "$work/sources/$1" checkout -q FETCH_HEAD
}
echo "Lade die Quelltexte, etwa 100 MB ..."
fetch kaldi 8b7fecf92b329b7253d9d1cd97898c8b13f9aef3
fetch openfst 18e94e63870ebcf79ebb42b7035cd3cb626ec090
fetch vosk-api 62eff59f481bed86f32c16f0b5748902fee6a8f6

for sdk in iphoneos iphonesimulator; do
  echo "Baue für $sdk, das dauert einige Minuten ..."
  cmake -S tools/vosk-ios -B "$work/$sdk" -DSOURCES="$work/sources" -DCMAKE_BUILD_TYPE= \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$sdk -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=27.0 > "$work/$sdk.log"
  cmake --build "$work/$sdk" -j"$(sysctl -n hw.ncpu)" >> "$work/$sdk.log" 2>&1 || { tail -30 "$work/$sdk.log"; exit 1; }
  mkdir -p "$work/result/$sdk"
  cp "$work/$sdk/Vosk" "$work/result/$sdk/"
done

mkdir -p build
mv "$work/result" $target
echo "Vosk für das iPad liegt in $target."
