// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

#include "drawing.h"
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
      {"cast off", SQ_INCOMPLETE_CALL},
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
      {"heads sweep", SQ_INCOMPLETE_CALL}, {"sides", SQ_INCOMPLETE_CALL},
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

// Callers do not speak the way Sd spells. Both wordings must do the same.
static void test_wordings(sq_engine *e)
{
   struct { std::vector<const char *> before; const char *spoken, *sd; } pairs[] = {
      {{}, "heads square thru four", "heads square thru 4"},
      {{}, "sides square through three", "sides square thru 3"},
      {{}, "heads half square thru", "heads square thru 2"},
      {{}, "four ladies chain", "all 4 ladies chain"},
      {{}, "heads two ladies chain", "heads ladies chain"},
      {{"heads square thru 4"}, "right & left thru", "right and left thru"},
      {{"heads square thru 4"}, "square thru three quarters", "square thru 3"},
      {{"heads square thru 4"}, "touch a quarter", "touch 1/4"},
      {{"heads square thru 4"}, "dosado", "do-sa-do"},
      {{"heads square thru 4"}, "step to an ocean wave", "step to a wave"},
      {{"heads square thru 4"}, "split two, around one to a line",
       "split the outsides, around 1 to a line"},
      {{"heads square thru 4", "swing thru"}, "men run", "boys run"},
      {{"heads square thru 4", "swing thru"}, "all the ladies trade", "girls trade"},
      {{"heads square thru 4", "swing thru"}, "single hinge", "hinge"},
      {{"heads square thru 4", "swing thru"}, "all eight circulate", "circulate"},
      {{"heads square thru 4", "swing thru"}, "circulate two times", "circulate 2 times"},
      {{"heads square thru 4", "swing thru"}, "swing thru double", "twice swing thru"},
      {{"heads square thru 4", "swing thru"}, "boys circulate twice", "boys circulate 2 times"},
      {{"heads square thru 4", "touch 1/4"}, "scoot back one and a half", "1-1/2 scoot back"},
      {{"heads square thru 4", "swing thru", "boys run"}, "wheel & deal", "wheel and deal"},
      {{"heads square thru 4", "slide thru"}, "flutterwheel", "flutter wheel"},
      {{"heads square thru 4", "slide thru"}, "half sashay", "1/2 sashay"},
      {{"heads square thru 4", "slide thru"}, "rollaway", "roll away"},
      {{"heads square thru 4", "slide thru", "pass thru"}, "ends fold", "ends fold (and adjust)"},
      {{"heads square thru 4", "slide thru", "pass thru"}, "half tag the line", "1/2 tag"},
      {{"heads square thru 4", "slide thru", "pass thru", "wheel and deal", "double pass thru"},
       "first couple left, next couple right", "first couple go left, next go right"},
      {{"heads square thru 4", "slide thru", "pass thru", "wheel and deal", "double pass thru"},
       "first couple go left, next couple go left",
       "first couple go left, next go left, keep walking"},
   };
   for (const auto &pair : pairs) {
      Snapshot after[2];
      for (int i = 0; i < 2; i++) {
         sq_engine_reset(e);
         for (const char *call : pair.before) CHECK(sq_engine_call(e, call)->status == SQ_OK);
         const char *call = i ? pair.sd : pair.spoken;
         const sq_result *r = sq_engine_call(e, call);
         if (r->status != SQ_OK) std::printf("  \"%s\" gave status %d\n", call, r->status);
         CHECK(r->status == SQ_OK);
         after[i] = snapshot(r);
      }
      if (!(after[0] == after[1])) std::printf("  \"%s\" differs\n", pair.spoken);
      CHECK(after[0] == after[1]);
   }

   // Nothing may be guessed, whatever the wording.
   sq_engine_reset(e);
   CHECK(sq_engine_call(e, "heads sweep")->status == SQ_INCOMPLETE_CALL);
   CHECK(sq_engine_call(e, "ladies")->status == SQ_INCOMPLETE_CALL);
   CHECK(sq_engine_call(e, "everybody")->status == SQ_UNKNOWN_CALL);
   CHECK(sq_engine_call(e, "all")->status != SQ_OK);
   CHECK(sq_engine_call(e, "&")->status != SQ_OK);
   CHECK(sq_engine_call(e, "twice")->status != SQ_OK);
   CHECK(sq_engine_state(e)->call_count == 0);
}

static bool offers(const sq_result *r, const std::string &call);

// Two groups at once, and calls with a slot for another call.
static void test_simultaneous_calls(sq_engine *e, bool plus)
{
   const std::vector<const char *> waves = {"heads square thru 4", "swing thru"};
   const std::vector<const char *> lines = {"heads square thru 4", "slide thru"};
   struct { std::vector<const char *> before; const char *call, *last; bool plus; } good[] = {
      {waves, "centers trade while the ends circulate", "CENTERS trade WHILE THE ENDS circulate", false},
      {waves, "the men trade, while the ladies circulate", "BOYS trade WHILE THE GIRLS circulate", false},
      {waves, "girls circulate as the boys trade", "GIRLS circulate WHILE THE BOYS trade", false},
      {waves, "boys trade while the others circulate", "BOYS trade WHILE THE GIRLS circulate", false},
      {lines, "centers square thru three while the outsides slide thru",
       "CENTERS square thru 3 WHILE THE ENDS slide thru", false},
      {{}, "heads pass thru while the sides roll away", "HEADS pass thru WHILE THE SIDES roll away", false},
      {{}, "sides square thru 4 while the heads half sashay",
       "SIDES square thru 4 WHILE THE HEADS half sashay", false},
      {{}, "heads partner trade while the sides pass thru",
       "HEADS partner trade WHILE THE SIDES pass thru", false},
      {{}, "heads promenade halfway while the sides square thru 3",
       "HEADS promenade halfway, while the others [square thru 3]", false},
      {{}, "heads promenade half way, come into the middle and square thru 3",
       "HEADS promenade halfway, come in to the middle and [square thru 3]", false},
      {{}, "heads do the center part of load the boat", "HEADS do the centers part of load the boat", true},
      {{}, "heads do your part, load the boat", "HEADS do the centers part of load the boat", true},
      {lines, "centers do the center part of load the boat while the ends star thru",
       "CENTERS do the centers part of load the boat WHILE THE ENDS star thru", true},
      {{"heads square thru 4", "slide thru", "pass thru"}, "explode and star thru",
       "explode and [star thru]", true},
   };
   for (const auto &g : good) {
      if (g.plus && !plus) continue;
      const sq_result *r = sq_engine_reset(e);
      for (const char *call : g.before) r = sq_engine_call(e, call);
      const Snapshot before = snapshot(r);
      r = sq_engine_call(e, g.call);
      if (r->status != SQ_OK || std::string(r->last_call) != g.last)
         std::printf("  \"%s\" gave status %d, \"%s\"\n", g.call, r->status, r->last_call);
      CHECK(r->status == SQ_OK);
      CHECK(std::string(r->last_call) == g.last);
      CHECK(r->call_count == static_cast<int>(g.before.size()) + 1);
      CHECK(r->dancer_count == 8 && !(snapshot(r) == before));
      CHECK(snapshot(sq_engine_undo(e)) == before);
   }

   // Both groups do what they would do on their own.
   sq_engine_reset(e);
   for (const char *call : waves) sq_engine_call(e, call);
   const Snapshot centers = snapshot(sq_engine_call(e, "centers trade"));
   sq_engine_undo(e);
   const Snapshot ends = snapshot(sq_engine_call(e, "ends circulate"));
   sq_engine_undo(e);
   const Snapshot start = snapshot(sq_engine_state(e));
   const Snapshot both = snapshot(sq_engine_call(e, "centers trade while the ends circulate"));
   for (size_t i = 0; i < both.numbers.size(); i++)
      CHECK(both.numbers[i] == (centers.numbers[i] != start.numbers[i] ? centers : ends).numbers[i]);
   sq_engine_undo(e);

   struct { const char *call; sq_status status; } bad[] = {
      {"centers trade while the boys circulate", SQ_ILLEGAL_CALL},   // Some boys are centers.
      {"centers star thru while the ends circulate", SQ_ILLEGAL_CALL},
      {"centers run while the ends circulate", SQ_ILLEGAL_CALL},     // They run around the ends.
      {"boys run while the girls circulate", SQ_ILLEGAL_CALL},
      {"boys trade while the girls fold", SQ_ILLEGAL_CALL},
      {"ends trade while the others run", SQ_ILLEGAL_CALL},
      {"centers trade while the ends star thru", SQ_ILLEGAL_CALL},
      {"centers trade while", SQ_INCOMPLETE_CALL},
      {"centers trade while the ends", SQ_INCOMPLETE_CALL},
      {"centers cast off while the ends circulate", SQ_INCOMPLETE_CALL},
      {"centers trade while the ends cast off", SQ_INCOMPLETE_CALL},
      {"trade while the ends circulate", SQ_UNKNOWN_CALL},           // Who trades?
      {"centers nonsense while the ends circulate", SQ_UNKNOWN_CALL},
      {"centers trade while the ends nonsense", SQ_UNKNOWN_CALL},
      {"centers twice while the ends circulate", SQ_INCOMPLETE_CALL},
      {"while the ends circulate", SQ_UNKNOWN_CALL},
   };
   for (const auto &b : bad) {
      const sq_result *r = sq_engine_call(e, b.call);
      if (r->status != b.status) std::printf("  \"%s\" gave status %d\n", b.call, r->status);
      CHECK(r->status == b.status);
      CHECK(snapshot(r) == start);
      CHECK((r->status == SQ_ILLEGAL_CALL) == (r->message[0] != 0));
   }
   CHECK(offers(sq_engine_complete(e, "centers trade while the ends cir"),
                "centers trade while the ends circulate"));
   CHECK(sq_engine_call(e, "boys run")->status == SQ_OK);

   // From the squared set, this must be the same as one after the other. Sd
   // alone would forget about the second group.
   struct { const char *both, *first, *then; } pairs[] = {
      {"heads pass thru while the sides roll away", "heads pass thru", "sides roll away"},
      {"heads square thru 4 while the others partner trade", "heads square thru 4", "sides partner trade"},
      {"sides pass the ocean while the heads half sashay", "sides pass the ocean", "heads half sashay"},
      {"heads partner trade while the sides pass thru", "sides pass thru", "heads partner trade"},
   };
   for (const auto &pair : pairs) {
      sq_engine_reset(e);
      sq_engine_call(e, pair.first);
      Snapshot expected = snapshot(sq_engine_call(e, pair.then));
      CHECK(expected.calls == 2);
      expected.calls = 1;
      sq_engine_reset(e);
      const sq_result *r = sq_engine_call(e, pair.both);
      if (!(snapshot(r) == expected)) std::printf("  \"%s\" differs\n", pair.both);
      CHECK(snapshot(r) == expected);

      // It stays one call when dancing on and taking back.
      const std::string last = r->last_call;
      r = sq_engine_call(e, "sides face right");
      CHECK(r->status == SQ_OK && r->call_count == 2);
      r = sq_engine_undo(e);
      CHECK(snapshot(r) == expected && r->last_call == last);
      CHECK(sq_engine_undo(e)->call_count == 0);
      CHECK(sq_engine_undo(e)->status == SQ_NOTHING_TO_UNDO);
   }

   // Failures from the squared set.
   const Snapshot home = snapshot(sq_engine_reset(e));
   for (const char *call : {"heads pass thru while the sides", "heads pass thru while the boys roll away",
                            "heads swing thru while the sides spin chain thru",
                            "heads swing thru while the sides ferris wheel", "heads pass thru while the sides pass thru", "heads while the sides roll away"}) {
      const sq_result *r = sq_engine_call(e, call);
      CHECK(r->status != SQ_OK);
      CHECK(snapshot(r) == home);
   }
   CHECK(offers(sq_engine_complete(e, "heads pass thru while the sides roll"),
                "heads pass thru while the sides roll away"));
   CHECK(sq_engine_call(e, "heads square thru 4")->status == SQ_OK);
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
   CHECK(offers(sq_engine_complete(e, "ladies tr"), "girls trade"));
   CHECK(offers(sq_engine_complete(e, "square thru"), "square thru <N>"));
   CHECK(sq_engine_complete(e, "undo")->candidate_count == 0);
   CHECK(sq_engine_complete(e, "")->candidate_count == 50);
   CHECK(sq_engine_state(e)->call_count == 1);
}

static void test_centers_are_implied(sq_engine *e)
{
   const char *const trade_by[] = {"heads square thru 4", "veer left", "couples circulate",
                                   "couples circulate", "wheel and deal", "ladies chain", "pass thru"};
   struct { const char *call, *explicitly; } implied[] = {
      {"two ladies chain", "centers ladies chain"},
      {"ladies chain", "centers ladies chain"},
      {"right and left thru", "centers right and left thru"},
      {"swing thru twice", "centers twice swing thru"},
      {"square thru three", "centers square thru 3"},
   };
   for (const auto &t : implied) {
      sq_engine_reset(e);
      for (const char *call : trade_by) CHECK(sq_engine_call(e, call)->status == SQ_OK);
      const Snapshot before = snapshot(sq_engine_state(e));
      const Snapshot expected = snapshot(sq_engine_call(e, t.explicitly));
      CHECK(expected.calls == 8);
      CHECK(snapshot(sq_engine_undo(e)) == before);
      const sq_result *r = sq_engine_call(e, t.call);
      if (r->status != SQ_OK) std::printf("  \"%s\": %s\n", t.call, r->message);
      CHECK(r->status == SQ_OK && snapshot(r) == expected);
      CHECK(std::string(r->last_call).find("CENTERS") != std::string::npos);
      CHECK(snapshot(sq_engine_undo(e)) == before);

      // Nobody can do this, and the ends have been named.
      for (const char *call : {"ferris wheel", "ends star thru", "double pass thru"}) {
         r = sq_engine_call(e, call);
         CHECK(r->status == SQ_ILLEGAL_CALL && r->message[0] && snapshot(r) == before);
      }
   }

   // Double pass thru and quarter tag.
   sq_engine_reset(e);
   sq_engine_call(e, "heads star thru");
   CHECK(std::string(sq_engine_call(e, "veer left")->last_call) == "CENTERS veer left");
   sq_engine_reset(e);
   sq_engine_call(e, "heads pass the ocean");
   CHECK(std::string(sq_engine_call(e, "swing thru")->last_call) == "CENTERS swing thru");

   // Where the centers are nothing special, this is the caller's mistake.
   sq_engine_reset(e);
   Snapshot before = snapshot(sq_engine_call(e, "heads square thru 4 while the sides half sashay"));
   CHECK(sq_engine_call(e, "centers california twirl")->status == SQ_OK);
   sq_engine_undo(e);
   const sq_result *r = sq_engine_call(e, "california twirl");
   CHECK(r->status == SQ_ILLEGAL_CALL && snapshot(r) == before);
}

// Things that callers say and Sd does not know. Found in real sequences.
static void test_callers_language(sq_engine *e)
{
   struct { std::vector<const char *> before; const char *call, *same_as; } good[] = {
      {{}, "square thru", "square thru 4"},
      {{}, "dosado to a wave", "step to a wave"},
      {{}, "circle four 3/4", "circle 4 left 3/4"},
      {{"swing thru"}, "forward and back", "nothing"},
      {{"box the gnat"}, "pull by", "pass thru"},
      {{"box the gnat"}, "change hands", "nothing"},
      {{"slide thru"}, "square thru, but on the fourth hand", "square thru 3"},
      {{"slide thru", "pass the ocean"}, "ladies run right", "girls run"},
      {{"swing thru", "boys run", "couples hinge"}, "very center boys trade", "very centers trade"},
      {{"swing thru", "boys trade"}, "others trade", "girls trade"},
      {{"swing thru"}, "cast right 3/4", "cast off 3/4"},
      {{"box the gnat"}, "square thru on 3", "square thru 2"},
      {{"swing thru", "centers trade"}, "the others trade", "ends trade"},
   };
   for (const auto &t : good) {
      sq_engine_reset(e);
      sq_engine_call(e, "heads square thru 4");
      for (const char *call : t.before) CHECK(sq_engine_call(e, call)->status == SQ_OK);
      const Snapshot before = snapshot(sq_engine_state(e));
      const Snapshot expected = snapshot(sq_engine_call(e, t.same_as));
      CHECK(snapshot(sq_engine_undo(e)) == before);
      const sq_result *r = sq_engine_call(e, t.call);
      if (r->status != SQ_OK) std::printf("  \"%s\": %d %s\n", t.call, r->status, r->message);
      CHECK(r->status == SQ_OK && snapshot(r) == expected);
   }

   // What is said must be true.
   struct { std::vector<const char *> before; const char *call; sq_status status; } bad[] = {
      {{"slide thru", "pass the ocean"}, "ladies run left", SQ_ILLEGAL_CALL},
      {{"swing thru", "boys run", "couples hinge"}, "very center girls trade", SQ_ILLEGAL_CALL},
      {{"swing thru"}, "cast left 3/4", SQ_ILLEGAL_CALL},
      {{"swing thru"}, "others trade", SQ_UNKNOWN_CALL},   // Everyone was busy.
   };
   for (const auto &t : bad) {
      sq_engine_reset(e);
      sq_engine_call(e, "heads square thru 4");
      for (const char *call : t.before) CHECK(sq_engine_call(e, call)->status == SQ_OK);
      const Snapshot before = snapshot(sq_engine_state(e));
      const sq_result *r = sq_engine_call(e, t.call);
      if (r->status != t.status) std::printf("  \"%s\": %d %s\n", t.call, r->status, r->message);
      CHECK(r->status == t.status && snapshot(r) == before);
   }

   // Sd lists this in Mainstream, but cannot dance it there.
   sq_engine_reset(e);
   sq_engine_call(e, "heads square thru 4");
   CHECK(sq_engine_call(e, "single circle to a wave")->status == SQ_OK);
}

static void test_finale(sq_engine *e)
{
   const Snapshot home = snapshot(sq_engine_reset(e));
   const auto is_home = [&](const sq_result *r) {
      Snapshot now = snapshot(r);
      now.calls = home.calls;
      return now == home && std::string(r->formation) == "squared set";
   };

   const Snapshot box = snapshot(sq_engine_call(e, "heads square thru 4"));
   for (const char *wrong : {"right and left grand", "promenade home", "swing and promenade"}) {
      const sq_result *r = sq_engine_call(e, wrong);
      CHECK(r->status == SQ_ILLEGAL_CALL && r->message[0] && snapshot(r) == box);
   }
   for (const char *spoken : {"left allemande", "Allemande Left", "L.A.", "do an allemande left",
                              "left allemande your corner", "everybody left allemande"}) {
      const sq_result *r = sq_engine_call(e, spoken);
      if (r->status != SQ_OK) std::printf("  \"%s\": %d %s\n", spoken, r->status, r->message);
      CHECK(r->status == SQ_OK && is_home(r) && r->call_count == 2);
      CHECK(snapshot(sq_engine_undo(e)) == box);
   }

   // The rest of the way home, and back again step by step.
   sq_engine_call(e, "left allemande");
   CHECK(sq_engine_call(e, "R.L.G")->call_count == 3);
   CHECK(sq_engine_call(e, "promenade home")->call_count == 4);
   CHECK(is_home(sq_engine_state(e)));
   CHECK(sq_engine_undo(e)->call_count == 3);
   CHECK(sq_engine_undo(e)->call_count == 2);
   CHECK(snapshot(sq_engine_undo(e)) == box);

   // What is not a call does not end the sequence, and neither does looking up.
   sq_engine_call(e, "left allemande");
   CHECK(sq_engine_call(e, "ferris whel")->status == SQ_UNKNOWN_CALL);
   CHECK(sq_engine_call(e, "heads sweep")->status == SQ_INCOMPLETE_CALL);
   sq_engine_split(e, "heads star thru, pass thru");
   sq_engine_complete(e, "heads st");
   CHECK(snapshot(sq_engine_undo(e)) == box);

   // The next call begins a new sequence. If it fails, everyone stays at home.
   sq_engine_call(e, "left allemande");
   const sq_result *r = sq_engine_call(e, "heads ferris wheel");
   CHECK(r->status == SQ_ILLEGAL_CALL && is_home(r));
   r = sq_engine_call(e, "sides square thru");
   CHECK(r->status == SQ_OK && r->call_count == 1);
   CHECK(is_home(sq_engine_undo(e)));
   CHECK(sq_engine_undo(e)->status == SQ_NOTHING_TO_UNDO);

   // Some callers begin like this.
   r = sq_engine_call(e, "left allemande");
   CHECK(r->status == SQ_OK && is_home(r) && r->call_count == 1);
   CHECK(sq_engine_call(e, "heads square thru 4")->call_count == 1);
   CHECK(snapshot(sq_engine_state(e)) == box);
   sq_engine_call(e, "left allemande");
   CHECK(is_home(sq_engine_reset(e)) && sq_engine_state(e)->call_count == 0);

   CHECK(offers(sq_engine_complete(e, "heads square thru, left al"), "heads square thru, left allemande"));
}

static std::string split(sq_engine *e, const char *text)
{
   const sq_result *r = sq_engine_split(e, text);
   if (r->status != SQ_OK) return std::string("? ") + r->message;
   std::string calls;
   for (int i = 0; i < r->candidate_count; i++) calls += (i ? "|" : "") + std::string(r->candidates[i]);
   return calls;
}

static void test_split(sq_engine *e, bool plus)
{
   struct { const char *text, *calls; } at_home[] = {
      {"heads square thru 4", "heads square thru 4"},
      {"Heads Square Thru four, then Swing Thru and Boys Run.",
       "heads square thru four|swing thru|boys run"},
      {"heads square thru 4 swing thru boys run ferris wheel centers pass thru",
       "heads square thru 4|swing thru|boys run|ferris wheel|centers pass thru"},
      {"heads pass thru while the sides roll away, swing thru",
       "heads pass thru while the sides roll away|swing thru"},
      {"heads promenade halfway, come into the middle and square thru 3, swing thru",
       "heads promenade halfway, come into the middle and square thru 3|swing thru"},
      {"heads square thru, left allemande, right and left grand, promenade home, "
       "heads star thru",
       "heads square thru|left allemande|right and left grand|promenade home|heads star thru"},
      {"", "? "},
   };
   sq_engine_reset(e);
   for (const auto &t : at_home) {
      const std::string calls = split(e, t.text);
      if (calls != t.calls) std::printf("  \"%s\" gives %s\n", t.text, calls.c_str());
      CHECK(calls == t.calls);
   }

   struct { const char *text, *calls; bool is_plus; } later[] = {
      {"recycle, sweep 1/4", "recycle|sweep 1/4", false},
      {"recycle,sweep 1/4", "recycle|sweep 1/4", false},
      {"tag the line in, square thru", "tag the line|face in|square thru", false},
      {"centers tag the line left", "centers tag the line|centers face left", false},
      {"1/2 tag, right and left thru", "1/2 tag|right and left thru", false},
      {"centers trade, others trade", "centers trade|others trade", false},
      {"recycle sweep a quarter", "recycle|sweep a quarter", false},
      {"swing thru twice boys run", "swing thru twice|boys run", false},
      {"circulate twice, trade the wave", "circulate twice|trade the wave", true},
      {"swing thru double pass thru", "swing thru|double pass thru", false},
      {"swing thru double, pass thru", "swing thru double|pass thru", false},
      {"first couple go left, next couple go right, star thru",
       "first couple go left, next couple go right|star thru", false},
      {"centers pass thru while the ends star thru boys run",
       "centers pass thru while the ends star thru|boys run", false},
      {"trade and roll", "trade and roll", true},
      {"ends trade and roll", "ends trade|roll", true},   // Sd refuses it as one call.
      // Whether a call is legal shows only when it is danced.
      {"swing thru, centers trade while the boys circulate",
       "swing thru|centers trade while the boys circulate", false},
      {"recycle, sweeep 1/4, boys run", "? sweeep 1/4", false},
      {"recycle sweep", "? sweep", false},
      {"recycle and", "? and", false},
      {"twice", "? twice", false},
   };
   sq_engine_call(e, "heads square thru 4");
   const Snapshot before = snapshot(sq_engine_call(e, "swing thru"));
   for (const auto &t : later) {
      if (t.is_plus && !plus) continue;
      const std::string calls = split(e, t.text);
      if (calls != t.calls) std::printf("  \"%s\" gives %s\n", t.text, calls.c_str());
      CHECK(calls == t.calls);
   }
   CHECK(snapshot(sq_engine_state(e)) == before);

   // The incomplete call is completed in its place.
   const sq_result *r = sq_engine_split(e, "recycle, sweep, boys run");
   CHECK(r->status == SQ_INCOMPLETE_CALL && offers(r, "recycle, sweep <N/4>, boys run"));
   CHECK(offers(sq_engine_complete(e, "recycle, boys tr"), "recycle, boys trade"));
   CHECK(offers(sq_engine_complete(e, "swing thru boys tr"), "swing thru boys trade"));

   std::string long_text = "swing thru";
   for (int i = 0; i < 40; i++) long_text += " and boys run";
   CHECK(sq_engine_split(e, long_text.c_str())->candidate_count == 41);

   // Looking up calls must not change what the next one does.
   for (const char *lookup : {"", "nonsense", "swing thru boys run"}) {
      sq_engine_reset(e);
      sq_engine_call(e, "heads square thru 4");
      if (*lookup) sq_engine_split(e, lookup);
      if (*lookup) sq_engine_complete(e, lookup);
      static Snapshot expected;
      const Snapshot danced = snapshot(sq_engine_call(e, "ends run"));
      if (!*lookup) expected = danced;
      CHECK(danced.calls == 2 && danced == expected);
   }
}

static void test_drawing(sq_engine *e)
{
   const std::string home = draw_square(*sq_engine_reset(e), false);
   CHECK(home ==
         "                       (3↓)  [3↓]\n"
         "\n\n"
         "                 [4→]              (2←)\n"
         "\n\n"
         "                 (4→)              [2←]\n"
         "\n\n"
         "                       [1↑]  (1↑)\n"
         "\n"
         "                         Caller\n");
   CHECK(draw_square(*sq_engine_state(e), true).find("\033[") != std::string::npos);

   // Only boy 1 has a number, and only he has a color.
   CHECK(draw_square(*sq_engine_state(e), false, true) ==
         "                       ( ↓)  [ ↓]\n"
         "\n\n"
         "                 [ →]              ( ←)\n"
         "\n\n"
         "                 ( →)              [ ←]\n"
         "\n\n"
         "                       [1↑]  ( ↑)\n"
         "\n"
         "                         Caller\n");
   const std::string mental = draw_square(*sq_engine_state(e), true, true);
   CHECK(mental.find("\033[1;31m[1↑]\033[0m") != std::string::npos);
   CHECK(mental.find("\033[") == mental.find("\033[1;31m[1↑]"));
   CHECK(mental.find("\033[", mental.find("\033[0m") + 1) == std::string::npos);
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
   test_wordings(e);
   test_simultaneous_calls(e, plus);
   test_completions(e);
   test_split(e, plus);
   test_callers_language(e);
   test_finale(e);
   test_centers_are_implied(e);
   test_drawing(e);
   test_level(e, plus);
   sq_engine_destroy(e);

   if (!failures) std::printf("all tests passed\n");
   return failures ? 1 : 0;
}
