#!/usr/bin/env python3
"""Dances the sequences of Vic and Debbie Ceder's choreography database.

They are written the way callers talk, which the comparison with sdtty cannot
check. By default, these are the Mainstream sequences from a zero box to a
resolve. A zero box is what "heads square thru 4" makes of a squared set.

The sequences belong to their authors. They are only downloaded to the given
folder and must not become part of this project.

Copyright (C) 2026 Lars Junker
SPDX-License-Identifier: GPL-3.0-or-later
"""

import argparse
import html
import os
import re
import sys
import urllib.request

from compare_with_sdtty import Engine

URL = ("https://www.ceder.net/choreodb/?Page={page}&FindLevel={level}&FindSeqType={type}"
       "&FindHandle=-1&Special=-1&FindDifficulty=-1&Style=condensed")
LEVELS = {"mainstream": 20, "plus": 30}
ZERO_BOX_TO_RESOLVE = 115


def pages(folder, level):
    page, last = 1, 1
    while page <= last:
        path = os.path.join(folder, f"{level}-{page}.html")
        if not os.path.exists(path):
            url = URL.format(page=page, level=LEVELS[level], type=ZERO_BOX_TO_RESOLVE)
            with urllib.request.urlopen(url, timeout=30) as reply:
                text = reply.read()
            with open(path, "wb") as file:
                file.write(text)
        with open(path, encoding="utf-8", errors="replace") as file:
            text = file.read()
        last = max([last] + [int(n) for n in re.findall(r"(?:&amp;|&|\?)Page=(\d+)", text)])
        yield text
        page += 1


def sequences(text):
    """Yields (id, lines)."""
    for part in re.split(r"(?=ID=\d+</a>)", text, flags=re.I)[1:]:
        number = re.match(r"ID=(\d+)", part, re.I)[1]
        found = re.search(r"<span[^>]*brown[^>]*>\(Zero Box\)</span><br ?/?>(.*?)</div>", part, re.I | re.S)
        if not found:
            continue
        lines = [html.unescape(re.sub(r"<[^>]*>", "", line)) for line in re.split(r"<br ?/?>", found[1], flags=re.I)]
        # Remarks such as "(again)" are for the reader.
        lines = [re.sub(r"\([^)]*\)", "", line).strip().rstrip(",").strip() for line in lines]
        yield number, [line for line in lines if line]


def dance(engine, lines):
    """Dances a whole sequence, typed in one go. Returns the problem, or None."""
    engine.send("reset")
    reply = engine.send("heads square thru 4")
    text = ", ".join(lines)
    found = engine.send("+ " + text)
    if found["status"] != "ok":
        return found.get("message", text), found["status"]
    for call in found["candidates"]:
        getout = reply.get("getout", "nothing")
        reply = engine.send(call)
        if reply["status"] != "ok":
            return call, f"{reply['status']}: {reply.get('message', '')} (Sd's getout: {getout})"
    return None if reply["formation"] == "squared set" else (found["candidates"][-1], "does not lead home")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("cli")
    parser.add_argument("database")
    parser.add_argument("folder", help="for the downloaded pages")
    parser.add_argument("--level", choices=LEVELS, default="mainstream")
    parser.add_argument("--verbose", action="store_true", help="show the whole sequence")
    args = parser.parse_args()
    os.makedirs(args.folder, exist_ok=True)

    engine = Engine(args.cli, args.database, args.level)
    count = good = 0
    for text in pages(args.folder, args.level):
        for number, lines in sequences(text):
            count += 1
            problem = dance(engine, lines)
            if problem is None:
                good += 1
                continue
            print(f"{number}: {problem[0]!r} {problem[1]}")
            if args.verbose:
                print("      " + " / ".join(lines))
    engine.close()
    print(f"{good} of {count} sequences lead home")
    return 0 if count and good == count else 1


if __name__ == "__main__":
    sys.exit(main())
