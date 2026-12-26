#!/bin/sh
# Copyright (C) 2026 Lars Junker
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Downloads the Vosk library and its small English model to build/vosk.
set -eu
cd "$(dirname "$0")/.."
target=build/vosk
if [ -d $target ]; then echo "$target ist schon da."; exit 0; fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fetch() { # url sha256 file
  curl -fsSL --proto '=https' -o "$work/$3" "$1"
  echo "$2  $work/$3" | shasum -a 256 -c -
}
fetch https://files.pythonhosted.org/packages/44/19/5e8299237bc2005c3d155d3b48adba6fd6484465ad5c970302fc1d37947d/vosk-0.3.44-py3-none-macosx_10_6_universal2.whl \
      029d0b3d6a5cff874c575b8a5814a4cccfb37608cff52e846c02a8c67a882801 library.zip
fetch https://alphacephei.com/vosk/models/vosk-model-small-en-us-0.15.zip \
      30f26242c4eb449f948e42cb302dd7a686cb29a3423a8367f99ff41780942498 model.zip

mkdir -p "$work/library" "$work/model" "$work/vosk"
unzip -q "$work/library.zip" 'vosk/libvosk.dyld' -d "$work/library"
unzip -q "$work/model.zip" -d "$work/model"
mv "$work/library/vosk/libvosk.dyld" "$work/vosk/libvosk.dylib"
mv "$work/model/vosk-model-small-en-us-0.15" "$work/vosk/model"
# Dancers do not wait: end an utterance after shorter pauses than usual. Rule 2 is for
# text that sounds complete, 3 and 4 are for the rest. Even shorter ones cost accuracy.
conf="$work/vosk/model/conf/model.conf"
sed -e 's/\(rule2.min-trailing-silence\)=.*/\1=0.2/' \
    -e 's/\(rule3.min-trailing-silence\)=.*/\1=0.3/' \
    -e 's/\(rule4.min-trailing-silence\)=.*/\1=0.6/' "$conf" > "$work/model.conf"
mv "$work/model.conf" "$conf"

mkdir -p build
mv "$work/vosk" $target
echo "Vosk liegt in $target."
