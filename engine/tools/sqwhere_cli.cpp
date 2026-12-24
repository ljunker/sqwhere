// Command line for the engine: one call per line in, one block of text out.
//
// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#include <cstdio>
#include <iostream>
#include <string>

#include "sqwhere/engine.h"

static void print(const sq_result *r)
{
   static const char *const names[] = {
      "ok", "unknown", "incomplete", "illegal", "nothing-to-undo", "failed"};
   std::printf("status %s\n", names[r->status]);
   if (r->message[0]) std::printf("message %s\n", r->message);
   std::printf("calls %d\n", r->call_count);
   if (r->last_call[0]) std::printf("last %s\n", r->last_call);
   if (r->formation[0]) std::printf("formation %s\n", r->formation);
   if (r->getout[0]) std::printf("getout %s\n", r->getout);
   for (int i = 0; i < r->warning_count; i++) std::printf("warning %s\n", r->warnings[i]);
   for (int i = 0; i < r->candidate_count; i++) std::printf("candidate %s\n", r->candidates[i]);
   for (int i = 0; i < r->dancer_count; i++) {
      const sq_dancer &d = r->dancers[i];
      std::printf("dancer %d%c %.3f %.3f %.0f\n", d.couple, d.role == SQ_GIRL ? 'G' : 'B',
                  d.x, d.y, d.facing);
   }
   std::printf("\n");
   std::fflush(stdout);
}

int main(int argc, char *argv[])
{
   const std::string level = argc == 3 ? argv[2] : "plus";
   if (argc < 2 || argc > 3 || (level != "plus" && level != "mainstream")) {
      std::fprintf(stderr,
                   "usage: sqwhere-cli <sd_calls.dat> [mainstream|plus]\n"
                   "Then type calls, or: undo, reset, state, ? <beginning of a call>\n");
      return 2;
   }

   char error[500];
   sq_engine *engine = sq_engine_create(
      argv[1], level == "plus" ? SQ_LEVEL_PLUS : SQ_LEVEL_MAINSTREAM, error, sizeof error);
   if (!engine) {
      std::fprintf(stderr, "%s\n", error);
      return 1;
   }

   std::string line;
   while (std::getline(std::cin, line)) {
      if (line == "undo") print(sq_engine_undo(engine));
      else if (line == "reset") print(sq_engine_reset(engine));
      else if (line == "state") print(sq_engine_state(engine));
      else if (line.compare(0, 2, "? ") == 0) print(sq_engine_complete(engine, line.c_str() + 2));
      else print(sq_engine_call(engine, line.c_str()));
   }
   sq_engine_destroy(engine);
   return 0;
}
