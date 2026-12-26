// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef SQWHERE_DRAWING_H
#define SQWHERE_DRAWING_H

#include <string>

#include "sqwhere/engine.h"

// Draws the dancers as text, seen from above with the caller at the bottom:
// boys as [1↑], girls as (1↑). With color, each couple has its own.
//
// A mental image is for callers who practice keeping track of the square. Only
// boy 1 can be recognized; the others show nothing but role and direction.
std::string draw_square(const sq_result &result, bool color, bool mental_image = false);

#endif
