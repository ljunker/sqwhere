// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#include "drawing.h"

#include <algorithm>
#include <cmath>
#include <map>

namespace {

// Characters are about twice as high as wide.
constexpr double kColumnsPerUnit = 6;
constexpr double kRowsPerUnit = 3;
constexpr int kCenterColumn = 26;   // Of most pictures. Very long lines need more room.
constexpr int kDancerWidth = 4;

std::string dancer_text(const sq_dancer &dancer, bool color, bool anonymous)
{
   static const char *const arrows[] = {"↑", "↗", "→", "↘", "↓", "↙", "←", "↖"};
   static const char *const colors[] = {"\033[1;31m", "\033[1;32m", "\033[1;33m", "\033[1;36m"};

   const int eighth = static_cast<int>(std::lround(dancer.facing / 45)) & 7;
   const std::string body = (anonymous ? " " : std::to_string(dancer.couple)) + arrows[eighth];
   const std::string text = dancer.role == SQ_BOY ? "[" + body + "]" : "(" + body + ")";
   return color && !anonymous ? colors[(dancer.couple - 1) & 3] + text + "\033[0m" : text;
}

}  // namespace

std::string draw_square(const sq_result &result, bool color, bool mental_image)
{
   if (result.dancer_count == 0) return "(no picture of this formation)\n";

   const sq_dancer *begin = result.dancers, *end = begin + result.dancer_count;
   const double top = std::max_element(begin, end, [](const sq_dancer &a, const sq_dancer &b) {
                         return a.y < b.y; })->y;
   int center = kCenterColumn;
   for (const sq_dancer *d = begin; d != end; d++)
      center = std::max(center, static_cast<int>(std::ceil(-d->x * kColumnsPerUnit)));

   std::map<int, std::map<int, std::string>> rows;   // Row, column, text.
   for (const sq_dancer *d = begin; d != end; d++) {
      const int row = static_cast<int>(std::lround((top - d->y) * kRowsPerUnit));
      const int column = center + static_cast<int>(std::lround(d->x * kColumnsPerUnit));
      const bool anonymous = mental_image && !(d->couple == 1 && d->role == SQ_BOY);
      rows[row][column] += dancer_text(*d, color, anonymous);
   }

   std::string picture;
   for (int row = 0; row <= rows.rbegin()->first; row++) {
      int written = 0;
      for (const auto &dancer : rows[row]) {
         picture.append(std::max(0, dancer.first - written), ' ');
         picture += dancer.second;
         written = std::max(written, dancer.first) + kDancerWidth;
      }
      picture += '\n';
   }
   return picture + "\n" + std::string(center - 1, ' ') + "Caller\n";
}
