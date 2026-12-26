// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef SQWHERE_WORDING_H
#define SQWHERE_WORDING_H

#include <string>
#include <vector>

// Callers say "men run", "single hinge" or "square thru four". Sd knows these
// calls only as "boys run", "hinge" and "square thru 4".
//
// Returns the ways to spell a call for Sd, the most likely one first. The text
// itself always comes last. It must be in lower case with single spaces.
//
// This only translates between wordings of the same call. It never guesses a
// missing part, so "square thru" does not become "square thru 4".
std::vector<std::string> sd_wordings(const std::string &text);

#endif
