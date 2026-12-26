#!/usr/bin/env python3
"""Compares the engine with the original sdtty, call by call.

Copyright (C) 2026 Lars Junker
SPDX-License-Identifier: GPL-3.0-or-later

The engine reads exact coordinates out of Sd, while sdtty draws the formation
as text. Both must agree on who is left of, right of, in front of and behind
whom, and on every dancer's facing direction.

    compare_with_sdtty.py CLI SDTTY CALLS_DAT --sequences FILE
    compare_with_sdtty.py CLI SDTTY CALLS_DAT --random COUNT [--seed N]
"""

import argparse
import itertools
import os
import random
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

FACING = {"^": 0, ">": 90, "V": 180, "<": 270}

OPENERS = """
heads square thru 4|sides square thru 4|heads square thru 2|heads pass the ocean
sides pass the ocean|heads star thru|heads pass thru|sides touch 1/4|heads right and left thru
heads flutter wheel|heads slide thru|sides square thru 3|heads lead right|sides lead left
heads pass thru while the sides roll away|sides square thru 4 while the heads half sashay
heads do the center part of load the boat|heads promenade halfway while the sides square thru 3
""".strip().replace("\n", "|").split("|")

CALLS = """
swing thru|left swing thru|spin the top|boys run|girls run|ends run|centers run|boys trade
girls trade|centers trade|ends trade|partner trade|couples trade|ferris wheel|wheel and deal
bend the line|couples circulate|all 8 circulate|boys circulate|girls circulate|split circulate
centers circulate|ends circulate|pass thru|star thru|slide thru|square thru 2|square thru 3
square thru 4|right and left thru|flutter wheel|sweep 1/4|pass the ocean|touch 1/4|scoot back
box the gnat|california twirl|trade by|dive thru|veer left|veer right|cast off 3/4
centers pass thru|centers square thru 3|centers swing thru|centers in|double pass thru|track 2
first couple go left, next couple go right|cloverleaf|boys fold|girls fold|ends fold|recycle
hinge|couples hinge|walk and dodge|boys walk others dodge|turn thru|left touch 1/4|extend
tag the line|1/2 tag|u-turn back|face in|face out|face right|step thru|zoom|dixie style to a wave
eight chain 4|ladies chain|peel off|load the boat|relay the deucey|coordinate|spin chain thru
spin chain the gears|acey deucey|diamond circulate|flip the diamond|cut the diamond|fan the top
follow your neighbor|follow your neighbor and spread|trade the wave|linear cycle|chase right
crossfire|3/4 tag|explode the wave|explode and slide thru|ping pong circulate|peel the top
single circle to a wave|grand swing thru|dixie grand|teacup chain|half sashay|1/2 sashay
centers trade while the ends circulate|explode and star thru
girls trade while the boys circulate|centers pass thru while the ends star thru
centers square thru 3 while the ends slide thru|boys circulate while the others trade
centers do the center part of load the boat while the ends star thru
""".strip().replace("\n", "|").split("|")

# The engine understands more wordings than sdtty. These are the same calls in
# Sd's own spelling, one entry per prompt. The start is not included. From the
# squared set, sdtty forgets the second of two simultaneous groups, so these are
# two calls.
SD_SPELLING = {
    "all 8 circulate": ["circulate"],
    "first couple go left, next couple go right": ["first couple go left, next go right"],
    "heads pass thru while the sides roll away": ["pass thru", "sides roll away"],
    "sides square thru 4 while the heads half sashay":
        ["square thru 4", "heads half sashay"],
    "heads square thru 4 while the sides roll away": ["square thru 4", "sides roll away"],
    "heads do the center part of load the boat": ["do the centers part of load the boat"],
    "heads promenade halfway while the sides square thru 3":
        ["promenade halfway, while the others <anything>", "square thru 3"],
    "centers trade while the ends circulate": ["centers (while the others)", "trade", "circulate"],
    "girls trade while the boys circulate": ["girls (while the others)", "trade", "circulate"],
    "boys circulate while the others trade": ["boys (while the others)", "circulate", "trade"],
    "centers pass thru while the ends star thru": ["centers (while the others)", "pass thru", "star thru"],
    "centers square thru 3 while the ends slide thru":
        ["centers (while the others)", "square thru 3", "slide thru"],
    "centers do the center part of load the boat while the ends star thru":
        ["centers (while the others)", "do the centers part of load the boat", "star thru"],
    "explode and star thru": ["explode and <anything>", "star thru"],
    "explode and slide thru": ["explode and <anything>", "slide thru"],
}


class Engine:
    def __init__(self, cli, database, level="plus"):
        self.process = subprocess.Popen([cli, database, level], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, text=True)

    def send(self, line):
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()
        reply = {"dancers": {}, "candidates": []}
        while True:
            answer = self.process.stdout.readline()
            if not answer:
                raise RuntimeError(f"engine died at {line!r}")
            answer = answer.rstrip("\n")
            if not answer:
                return reply
            key, _, value = answer.partition(" ")
            if key == "dancer":
                who, x, y, facing = value.split()
                reply["dancers"][who] = (float(x), float(y), int(facing))
            elif key == "candidate":
                reply["candidates"].append(value)
            else:
                reply[key] = value

    def close(self):
        self.process.stdin.close()
        return self.process.wait()


def as_understood(call, reply):
    """The engine adds "centers" where Sd insists on it."""
    adds_centers = "CENTERS" in reply["last"].upper() and "center" not in call
    return "centers " + call if adds_centers else call


def sd_lines(call):
    if call in SD_SPELLING:
        return SD_SPELLING[call]
    if call.startswith("centers ") and call[8:] in SD_SPELLING:
        first, *rest = SD_SPELLING[call[8:]]
        return ["centers " + first, *rest]
    return [call]


def sdtty_formations(sdtty, database, calls):
    """Returns the formation after each call: {dancer: (column, -row, facing)}."""
    first, *rest = calls
    if first.startswith(("heads ", "sides ")):
        start, spelling = first[:5] + " start", [first[6:]]
    else:
        start, spelling = "just as they are", [first]
    spellings = [SD_SPELLING.get(first, spelling)] + [sd_lines(call) for call in rest]
    typed = [line for spelling in spellings for line in spelling]

    # Sdtty only offers calls it expects in a formation. Like the engine, it
    # tries any other call after "allow modifications". Find out where needed.
    unexpected = set()
    while True:
        lines = [start]
        for index, call in enumerate(typed):
            lines += ["allow modifications", call] if index in unexpected else [call]
        with tempfile.TemporaryDirectory() as directory:
            output = subprocess.run(
                [sdtty, "-no_cursor", "-no_console", "-no_graphics", "-no_sound",
                 "-db", database, "-sequence", "x", "plus"],
                input="\n".join(lines) + "\n", capture_output=True, text=True,
                cwd=directory, timeout=60).stdout

        # Each prompt looks like "(waves)--> swing thru". The formation reached
        # by a call is the last one drawn before the next prompt.
        chunks = re.split(r"(?m)^(?:\[[^]\n]*\] )?(?:\([^)\n]*\))?--> ", output)[1:]
        chunks = [chunk for chunk in chunks if not chunk.startswith("allow modifications")]
        rejected = [index for index, chunk in enumerate(chunks[:len(typed)])
                    if "(no matches)" in chunk.split("\n")[0]]
        if not rejected:
            break
        if rejected[0] in unexpected:
            raise RuntimeError(f"sdtty does not know {typed[rejected[0]]!r}")
        unexpected.add(rejected[0])

    formations = []
    # A call is danced after the last of its lines.
    for end in itertools.accumulate(map(len, spellings)):
        if end > len(chunks):
            break
        chunk = chunks[end - 1]
        # Pictures follow the history line of their call, e.g. " 3:   boys run".
        picture = re.split(r"(?m)^ ?\d+:   .*$", chunk)[-1]
        dancers = {}
        for row, line in enumerate(picture.split("\n")):
            for found in re.finditer(r"([1-4][BG])([<>^V])", line):
                dancers[found[1]] = (found.start(), -row, FACING[found[2]])
        formations.append(dancers)
    return formations


def sign(n):
    return (n > 0) - (n < 0)


def as_drawn_by_sdtty(dancers):
    """After calls like dixie grand, everyone stands 45 degrees off the walls.
    Sdtty cannot draw that and silently leaves the rotation out."""
    if not dancers or any(facing % 90 == 0 for _, _, facing in dancers.values()):
        return dancers
    return {who: ((x - y) / 2 ** 0.5, (x + y) / 2 ** 0.5, (facing - 45) % 360)
            for who, (x, y, facing) in dancers.items()}


def differences(engine, original):
    engine = as_drawn_by_sdtty(engine)
    if set(engine) != set(original) or len(engine) != 8:
        return [f"engine shows {sorted(engine)}, sdtty shows {sorted(original)}"]
    found = [f"{who} faces {engine[who][2]}, not {original[who][2]}"
             for who in engine if engine[who][2] != original[who][2]]
    for a, b in itertools.combinations(sorted(engine), 2):
        for axis, name in enumerate(("horizontally", "vertically")):
            ours = sign(round(engine[a][axis] - engine[b][axis], 2))
            theirs = sign(original[a][axis] - original[b][axis])
            if ours != theirs:
                found.append(f"{a} and {b} differ {name}: {ours} instead of {theirs}")
    return found


def compare(args, steps):
    """steps: (call, engine reply) of all accepted calls."""
    calls = [as_understood(call, reply) for call, reply in steps]
    formations = sdtty_formations(args.sdtty, args.database, calls)
    if len(formations) != len(calls):
        return [f"sdtty answered {len(formations)} of {len(calls)} calls: {calls}"]
    problems = []
    for index, ((call, reply), original) in enumerate(zip(steps, formations)):
        for problem in differences(reply["dancers"], original):
            problems.append(f"{' / '.join(calls[:index + 1])}: {problem}")
    return problems


def read_sequences(path):
    sequence = []
    with open(path, encoding="utf-8") as lines:
        for line in itertools.chain(lines, [""]):
            line = line.split("#")[0].strip()
            if line:
                sequence.append(line)
            elif sequence:
                yield sequence
                sequence = []


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cli")
    parser.add_argument("sdtty")
    parser.add_argument("database")
    parser.add_argument("--sequences")
    parser.add_argument("--random", type=int, default=0)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    args.sdtty, args.database = map(os.path.abspath, (args.sdtty, args.database))

    engine = Engine(args.cli, args.database)
    runs, problems = [], []

    if args.sequences:
        for sequence in read_sequences(args.sequences):
            engine.send("reset")
            steps = []
            for call in sequence:
                reply = engine.send(call)
                if reply["status"] != "ok":
                    problems.append(f"{sequence[0]} ...: {call!r} is {reply['status']}: "
                                    f"{reply.get('message', '')}")
                    break
                steps.append((call, reply))
            else:
                if "getout" not in steps[-1][1]:
                    problems.append(f"{sequence[0]} ...: does not resolve")
            runs.append(steps)

    dice = random.Random(args.seed)
    used, refused = set(), 0
    for _ in range(args.random):
        engine.send("reset")
        steps = []
        for call in [dice.choice(OPENERS)] + dice.choices(CALLS, k=60):
            before = steps[-1][1]["dancers"] if steps else None
            reply = engine.send(call)
            if reply["status"] == "ok":
                steps.append((call, reply))
                used.add(call)
            else:
                refused += 1
                if before and reply["dancers"] != before:
                    problems.append(f"refusing {call!r} moved the dancers")
            if not steps or len(steps) == 12:
                break
        if steps:
            runs.append(steps)

    if engine.close() != 0:
        problems.append("the engine did not exit cleanly")

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for result in pool.map(lambda steps: compare(args, steps), runs):
            problems.extend(result)

    print(f"{len(runs)} sequences, {sum(map(len, runs))} formations compared"
          + (f", {len(used)} different calls, {refused} refusals" if args.random else ""))
    for problem in problems[:40]:
        print(problem)
    if problems:
        print(f"{len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
