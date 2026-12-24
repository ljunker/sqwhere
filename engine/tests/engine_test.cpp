// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

#include "sqwhere/engine.h"

static int failures = 0;

#define CHECK(condition) \
   do { \
      if (!(condition)) { \
         std::printf("%s:%d: failed: %s\n", __FILE__, __LINE__, #condition); \
         failures++; \
      } \
   } while (0)

struct Snapshot {
   int calls;
   std::vector<double> numbers;
   bool operator==(const Snapshot &other) const
   {
      return calls == other.calls && numbers == other.numbers;
   }
};

static Snapshot snapshot(const sq_result *r)
{
   Snapshot s{r->call_count, {}};
   for (int i = 0; i < r->dancer_count; i++)
      for (double n : {r->dancers[i].x, r->dancers[i].y, r->dancers[i].facing}) s.numbers.push_back(n);
   return s;
}

static bool is_at(const sq_dancer &d, double x, double y, double facing)
{
   return std::fabs(d.x - x) < 1e-6 && std::fabs(d.y - y) < 1e-6 && d.facing == facing;
}

static void test_squared_set(sq_engine *e)
{
   const sq_result *r = sq_engine_state(e);
   CHECK(r->status == SQ_OK);
   CHECK(r->call_count == 0);
   CHECK(r->dancer_count == 8);
   for (int i = 0; i < 8; i++) {
      CHECK(r->dancers[i].couple == i / 2 + 1);
      CHECK(r->dancers[i].role == (i % 2 ? SQ_GIRL : SQ_BOY));
   }
   // Couple 1 has its back to the caller, the girl on the boy's right.
   CHECK(is_at(r->dancers[0], -0.5, -1.5, 0));
   CHECK(is_at(r->dancers[1], 0.5, -1.5, 0));
   // Couple 2 is on the caller's right and faces left.
   CHECK(is_at(r->dancers[2], 1.5, -0.5, 270));
   CHECK(is_at(r->dancers[3], 1.5, 0.5, 270));
}

static void test_sequence_and_undo(sq_engine *e)
{
   const char *calls[] = {"heads square thru 4", "swing thru", "boys run", "ferris wheel",
                          "centers pass thru"};
   std::vector<Snapshot> before;
   const sq_result *r = sq_engine_reset(e);
   for (const char *call : calls) {
      before.push_back(snapshot(r));
      r = sq_engine_call(e, call);
      CHECK(r->status == SQ_OK);
      CHECK(r->dancer_count == 8);
   }
   CHECK(r->call_count == 5);
   CHECK(std::string(r->formation) == "8 chain");
   CHECK(std::string(r->last_call) == "CENTERS pass thru");
   CHECK(std::string(r->getout) == "left allemande  (at home)");

   while (!before.empty()) {
      r = sq_engine_undo(e);
      CHECK(r->status == SQ_OK);
      CHECK(snapshot(r) == before.back());
      before.pop_back();
   }
   CHECK(sq_engine_undo(e)->status == SQ_NOTHING_TO_UNDO);
}

// Whatever goes wrong, nobody moves, and dancing continues normally.
static void test_failures_change_nothing(sq_engine *e)
{
   struct { const char *call; sq_status status; } bad[] = {
      {"trade by", SQ_ILLEGAL_CALL},       // Not in Sd's menu for waves.
      {"star thru", SQ_ILLEGAL_CALL},
      {"flutter my wheel", SQ_UNKNOWN_CALL},
      {"", SQ_UNKNOWN_CALL},
      {"undo last call", SQ_UNKNOWN_CALL}, // Commands to Sd are not calls.
      {"quit the program", SQ_UNKNOWN_CALL},
      {"square thru", SQ_INCOMPLETE_CALL},
      {"square thru <n>", SQ_INCOMPLETE_CALL},
      {"centers", SQ_INCOMPLETE_CALL},
      {"swing th", SQ_INCOMPLETE_CALL},    // Unambiguous, but not complete.
   };
   const std::string too_long(5000, 'x');

   sq_engine_reset(e);
   sq_engine_call(e, "heads square thru 4");
   const Snapshot before = snapshot(sq_engine_call(e, "swing thru"));
   for (const auto &b : bad) {
      const sq_result *r = sq_engine_call(e, b.call);
      if (r->status != b.status) std::printf("  \"%s\" gave status %d\n", b.call, r->status);
      CHECK(r->status == b.status);
      CHECK(snapshot(r) == before);
      CHECK((r->status == SQ_ILLEGAL_CALL) == (r->message[0] != 0));
   }
   CHECK(sq_engine_call(e, too_long.c_str())->status == SQ_UNKNOWN_CALL);
   CHECK(snapshot(sq_engine_state(e)) == before);
   CHECK(sq_engine_call(e, "boys run")->status == SQ_OK);
}

static void test_failures_at_home(sq_engine *e)
{
   const Snapshot home = snapshot(sq_engine_reset(e));
   struct { const char *call; sq_status status; } bad[] = {
      {"heads ferris wheel", SQ_ILLEGAL_CALL}, {"ferris wheel", SQ_ILLEGAL_CALL},
      {"heads square thru", SQ_INCOMPLETE_CALL}, {"sides", SQ_INCOMPLETE_CALL},
      {"heads nonsense", SQ_UNKNOWN_CALL},
   };
   for (const auto &b : bad) {
      const sq_result *r = sq_engine_call(e, b.call);
      if (r->status != b.status) std::printf("  \"%s\" gave status %d\n", b.call, r->status);
      CHECK(r->status == b.status);
      CHECK(snapshot(r) == home);
   }
   CHECK(sq_engine_call(e, "sides pass the ocean")->status == SQ_OK);
}

static void test_text_is_normalized(sq_engine *e)
{
   sq_engine_reset(e);
   CHECK(sq_engine_call(e, "  Heads   SQUARE Thru\t4 ")->status == SQ_OK);
}

static bool offers(const sq_result *r, const std::string &call)
{
   for (int i = 0; i < r->candidate_count; i++)
      if (call == r->candidates[i]) return true;
   return false;
}

static void test_completions(sq_engine *e)
{
   const Snapshot home = snapshot(sq_engine_reset(e));
   const sq_result *r = sq_engine_complete(e, "heads pass");
   CHECK(offers(r, "heads pass the ocean"));
   CHECK(snapshot(r) == home);

   sq_engine_call(e, "heads square thru 4");
   CHECK(offers(sq_engine_complete(e, "swing"), "swing thru"));
   CHECK(offers(sq_engine_call(e, "square thru"), "square thru <N>"));
   CHECK(sq_engine_complete(e, "undo")->candidate_count == 0);
   CHECK(sq_engine_complete(e, "")->candidate_count == 50);
   CHECK(sq_engine_state(e)->call_count == 1);
}

static void test_level(sq_engine *e, bool plus)
{
   sq_engine_reset(e);
   sq_engine_call(e, "heads square thru 4");
   sq_engine_call(e, "slide thru");
   const sq_status status = sq_engine_call(e, "load the boat")->status;
   CHECK(status == (plus ? SQ_OK : SQ_UNKNOWN_CALL));
}

int main(int argc, char *argv[])
{
   if (argc != 3) return 2;
   const bool plus = std::string(argv[2]) == "plus";
   const sq_level level = plus ? SQ_LEVEL_PLUS : SQ_LEVEL_MAINSTREAM;
   char error[200] = "";

   CHECK(!sq_engine_create("/does/not/exist", level, error, sizeof error));
   CHECK(error[0] != 0);

   sq_engine *e = sq_engine_create(argv[1], level, error, sizeof error);
   if (!e) {
      std::printf("%s\n", error);
      return 1;
   }
   CHECK(!sq_engine_create(argv[1], level, error, sizeof error));

   test_squared_set(e);
   test_sequence_and_undo(e);
   test_failures_change_nothing(e);
   test_failures_at_home(e);
   test_text_is_normalized(e);
   test_completions(e);
   test_level(e, plus);
   sq_engine_destroy(e);

   if (!failures) std::printf("all tests passed\n");
   return failures ? 1 : 0;
}
