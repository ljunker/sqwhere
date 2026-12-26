// Command line for the engine: one call per line in, one block of text out.
//
// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <iostream>
#include <regex>
#include <string>
#include <vector>

#include "drawing.h"
#include "sqwhere/engine.h"

// For programs. The tests rely on this format.
static void print_fields(const sq_result *r)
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
}

// For people.
static void print_square(const sq_result *r, bool color, bool mental_image)
{
   std::printf("\n");
   if (r->status == SQ_OK && r->candidate_count == 0) {
      std::printf("%s\n", draw_square(*r, color, mental_image).c_str());
      if (r->call_count) std::printf("%d: %s\n", r->call_count, r->last_call);
      if (r->formation[0]) std::printf("Formation: %s\n", r->formation);
      if (r->getout[0] && !mental_image) std::printf("Getout: %s\n", r->getout);
      for (int i = 0; i < r->warning_count; i++) std::printf("Warning: %s\n", r->warnings[i]);
      return;
   }

   // Nobody has moved, so the picture above is still right.
   static const char *const problems[] = {
      "", "I don't know this call.", "This call is incomplete.", "This call does not work here.",
      "There is nothing to undo.", "The engine has failed."};
   if (r->status != SQ_OK) std::printf("%s\n", problems[r->status]);
   std::string message = r->message;
   if (mental_image) {   // Sd likes to name someone: "Some people (2B, for example) ..."
      static const std::regex example(" \\([1-4][BG], for example\\)");
      message = std::regex_replace(message, example, "");
   }
   if (!message.empty()) std::printf("%s\n", message.c_str());
   constexpr int kShown = 12;
   for (int i = 0; i < std::min(r->candidate_count, kShown); i++)
      std::printf("  %s\n", r->candidates[i]);
   if (r->candidate_count > kShown) std::printf("  ...\n");
}

int main(int argc, char *argv[])
{
   bool square = false;
   std::vector<std::string> args;
   for (int i = 1; i < argc; i++) {
      if (std::string(argv[i]) == "--square") square = true;
      else args.push_back(argv[i]);
   }
   const std::string level = args.size() == 2 ? args[1] : "plus";
   if (args.empty() || args.size() > 2 || (level != "plus" && level != "mainstream")) {
      std::fprintf(stderr,
                   "usage: sqwhere-cli [--square] <sd_calls.dat> [mainstream|plus]\n"
                   "Then type calls, or: undo, reset, state, ? <beginning of a call>\n"
                   "+ <calls> only lists the calls in a longer text.\n"
                   "--square draws the dancers instead of listing their positions. There,\n"
                   "a line can have several calls, and the command mental switches the\n"
                   "mental image on and off.\n");
      return 2;
   }

   char error[500];
   sq_engine *engine = sq_engine_create(
      args[0].c_str(), level == "plus" ? SQ_LEVEL_PLUS : SQ_LEVEL_MAINSTREAM, error, sizeof error);
   if (!engine) {
      std::fprintf(stderr, "%s\n", error);
      return 1;
   }

   const bool color = isatty(STDOUT_FILENO) && !std::getenv("NO_COLOR");
   const bool prompt = square && isatty(STDIN_FILENO);
   bool mental_image = false;
   const auto show = [&](const sq_result *r) {
      if (square) print_square(r, color, mental_image);
      else print_fields(r);
   };
   const auto print = [&](const sq_result *r) {
      show(r);
      if (prompt) std::printf(mental_image ? "\nmental> " : "\n> ");
      std::fflush(stdout);
   };

   const auto dance_all = [&](const std::string &text) {
      const sq_result *found = sq_engine_split(engine, text.c_str());
      if (found->status != SQ_OK) {
         // A single call may have a better explanation.
         const sq_result *r = sq_engine_call(engine, text.c_str());
         return print(r->status == SQ_UNKNOWN_CALL ? sq_engine_split(engine, text.c_str()) : r);
      }
      const std::vector<std::string> calls(found->candidates, found->candidates + found->candidate_count);
      for (size_t i = 0; i < calls.size(); i++) {
         const sq_result *r = sq_engine_call(engine, calls[i].c_str());
         if (r->status == SQ_OK && i + 1 < calls.size()) {
            show(r);
            continue;
         }
         if (r->status != SQ_OK && calls.size() > 1) std::printf("\nStopped at: %s\n", calls[i].c_str());
         return print(r);
      }
   };

   if (square) {
      std::printf("Type calls, or: undo, reset, state, ? <beginning of a call>.\n"
                  "mental switches the mental image on and off. Ctrl-D quits.\n");
      print(sq_engine_state(engine));
   }

   std::string line;
   while (std::getline(std::cin, line)) {
      if (line == "undo") print(sq_engine_undo(engine));
      else if (line == "reset") print(sq_engine_reset(engine));
      else if (line == "state") print(sq_engine_state(engine));
      else if (square && line == "mental") {
         mental_image = !mental_image;
         print(sq_engine_state(engine));
      }
      else if (line.compare(0, 2, "? ") == 0) print(sq_engine_complete(engine, line.c_str() + 2));
      else if (line.compare(0, 2, "+ ") == 0) print(sq_engine_split(engine, line.c_str() + 2));
      else if (square) dance_all(line);
      else print(sq_engine_call(engine, line.c_str()));
   }
   if (prompt) std::printf("\n");
   sq_engine_destroy(engine);
   return 0;
}
