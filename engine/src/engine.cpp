// Runs Sd as a library.
//
// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Sd is a program with a main loop that asks its user interface for the next
// command. SdFrontend is such a user interface. It lives on its own thread and
// blocks inside get_startup_command() or get_call_command() until a request
// arrives. Sd reports an outcome only indirectly, by asking for the next
// command, so a request is completed in the prompt *after* the one that
// submitted it. Some calls take several prompts: "centers trade while the ends
// circulate" is a concept and two calls to Sd.
//
// Between two requests, Sd is always in one of two places:
//   - at the startup prompt. This is our squared set.
//   - at the call prompt with at least one completed call and nothing pending.
//
// From the squared set, Sd only gives a call to the four active dancers and
// silently ignores what the others should do meanwhile. "Heads pass thru while
// the sides roll away" is therefore two calls to Sd, but still one to us.
//
// Sd wants to be told that only the centers do a call. Callers leave that out if
// nobody else could do it, so a call that fails is tried again with the centers.
//
// Sd ends a sequence by naming a getout, but it cannot dance it. The finale, such
// as "left allemande, promenade home", is ours: Sd stays where the finale began,
// which makes undo easy, while everyone already sees the squared set.

#include "sqwhere/engine.h"

#include <pthread.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <iterator>
#include <memory>
#include <mutex>
#include <regex>
#include <stdexcept>
#include <string>
#include <tuple>
#include <unordered_map>
#include <utility>
#include <vector>

#include "sd.h"
#include "wording.h"

extern int sdmain(int argc, char *argv[], iobase &ggg);
extern Cstring menu_names[];   // In sdmain.cpp.

namespace {

// Sd recurses deeply with large stack frames, and secondary threads on macOS
// only get 512 KB by default.
constexpr size_t kStackSize = 16 * 1024 * 1024;
constexpr size_t kMaxCandidates = 50;
// Sd's coordinate tables use four units per dancer.
constexpr double kSdUnitsPerDancer = 4.0;

struct Shutdown {};

struct Result {
   sq_status status = SQ_OK;
   std::string message;
   std::vector<sq_dancer> dancers;
   int call_count = 0;
   std::string last_call;
   std::string formation;
   std::string getout;
   std::vector<std::string> warnings;
   std::vector<std::string> candidates;
};

enum class Op { none, state, call, undo, reset, complete, split };

struct Request {
   Op op = Op::none;
   std::string text;
};

// Lower case, single spaces, none at the ends. This is what Sd's matcher expects.
std::string normalized(const std::string &text)
{
   std::string out;
   for (unsigned char c : text) {
      if (!out.empty() && out.back() == ',' && !std::isspace(c)) out += ' ';
      if (std::isspace(c)) {
         if (!out.empty() && out.back() != ' ') out += ' ';
      }
      else
         out += static_cast<char>(std::tolower(c));
   }
   if (!out.empty() && out.back() == ' ') out.pop_back();
   return out;
}

std::string trimmed(const std::string &s)
{
   const size_t first = s.find_first_not_of(" \t");
   if (first == std::string::npos) return "";
   return s.substr(first, s.find_last_not_of(" \t") - first + 1);
}

// Joins lines that Sd wrapped to its line length.
std::string joined(const std::vector<std::string> &lines)
{
   std::string out;
   for (const std::string &line : lines) {
      const std::string part = trimmed(line);
      if (part.empty()) continue;
      if (!out.empty()) out += ' ';
      out += part;
   }
   return out;
}

bool starts_with(const std::string &s, const char *prefix)
{
   return s.compare(0, std::strlen(prefix), prefix) == 0;
}

uims_reply_thing command(command_kind kind)
{
   return uims_reply_thing(ui_command_select, static_cast<int>(kind));
}

}  // namespace

class SdFrontend : public iobase {
public:
   SdFrontend(std::string calls_path, sq_level level)
      : m_calls_path(std::move(calls_path)), m_level(level) {}

   ~SdFrontend()
   {
      if (!m_thread_started) return;
      {
         std::lock_guard<std::mutex> lock(m_mutex);
         m_shutdown = true;
      }
      m_changed.notify_all();
      pthread_join(m_thread, nullptr);
   }

   // Called from the application's threads.

   void start()
   {
      pthread_attr_t attributes;
      pthread_attr_init(&attributes);
      pthread_attr_setstacksize(&attributes, kStackSize);
      const int failure = pthread_create(&m_thread, &attributes, &SdFrontend::thread_main, this);
      pthread_attr_destroy(&attributes);
      if (failure) throw std::runtime_error("could not start the engine thread");
      m_thread_started = true;

      if (execute({Op::state, ""})->status == SQ_ENGINE_FAILED)
         throw std::runtime_error(m_result.message);
   }

   const sq_result *execute(Request request)
   {
      std::lock_guard<std::mutex> one_caller_at_a_time(m_api_mutex);
      std::unique_lock<std::mutex> lock(m_mutex);
      if (!m_dead) {
         m_request = std::move(request);
         m_has_request = true;
         m_changed.notify_all();
         m_changed.wait(lock, [this] { return !m_has_request || m_dead; });
      }
      if (m_dead) {
         m_result = Result();
         m_result.status = SQ_ENGINE_FAILED;
         m_result.message = m_death_reason;
      }
      return export_result();
   }

private:
   // ---- Thread handshake ----

   static void *thread_main(void *self)
   {
      static_cast<SdFrontend *>(self)->run();
      return nullptr;
   }

   void run()
   {
      std::string reason = "Sd ended unexpectedly";
      try {
         std::string level = m_level == SQ_LEVEL_PLUS ? "plus" : "mainstream";
         std::string args[] = {"sqwhere", "-db", m_calls_path, "-no_sound", level};
         std::vector<char *> argv;
         for (std::string &arg : args) argv.push_back(&arg[0]);
         argv.push_back(nullptr);
         sdmain(static_cast<int>(argv.size()) - 1, argv.data(), *this);
      }
      catch (const Shutdown &) {
         reason = "the engine was shut down";
      }
      catch (const std::exception &e) {
         reason = e.what();
      }
      catch (...) {
         reason = "Sd reported an error outside of a call";
      }

      std::lock_guard<std::mutex> lock(m_mutex);
      m_dead = true;
      m_death_reason = reason;
      m_changed.notify_all();
   }

   Request next_request()
   {
      std::unique_lock<std::mutex> lock(m_mutex);
      m_changed.wait(lock, [this] { return m_has_request || m_shutdown; });
      if (m_shutdown) throw Shutdown();
      return m_request;
   }

   void answer(Result result)
   {
      std::lock_guard<std::mutex> lock(m_mutex);
      m_result = std::move(result);
      m_has_request = false;
      m_changed.notify_all();
   }

   // ---- The two prompts ----

public:
   uims_reply_thing get_startup_command() override
   {
      switch (m_step) {
      case Step::idle:
         break;
      case Step::returning_home: // Undo, reset or a failed first call has brought us back.
         m_step = Step::idle;
         answer(describe(m_outcome, true));
         break;
      case Step::changing_order:
         m_step = Step::starting_over;
         return uims_reply_thing(ui_start_select, static_cast<int>(m_other_order.start));
      case Step::beginning_anew:
         m_step = Step::starting;
         return uims_reply_thing(ui_start_select, static_cast<int>(take_starting_couples()));
      default:
         throw std::runtime_error("Sd left the sequence unexpectedly");
      }

      for (;;) {
         const Request request = next_request();
         switch (request.op) {
         case Op::call:
            m_call_text = normalized(request.text);
            if (finale_of(m_call_text) != Finale::none) {
               m_finale.push_back(name_of(finale_of(m_call_text)));
               answer(describe(Result(), true));
               break;
            }
            m_step = Step::starting;
            return uims_reply_thing(ui_start_select, static_cast<int>(take_starting_couples()));
         case Op::undo:
            if (m_finale.empty()) {
               answer(describe(failure(SQ_NOTHING_TO_UNDO), true));
               break;
            }
            m_finale.pop_back();
            if (m_finale.empty()) m_calls_before_finale = 0;
            answer(describe(Result(), true));
            break;
         case Op::reset:
            forget_finale();
            answer(describe(Result(), true));
            break;
         case Op::complete:
         case Op::split: {
            // The matcher only knows calls while a sequence is running, so
            // briefly start one.
            m_lookup = request;
            m_call_text = normalized(request.text);
            m_step = Step::looking_up_at_home;
            return uims_reply_thing(ui_start_select, static_cast<int>(take_starting_couples()));
         }
         default:
            answer(describe(Result(), true));
         }
      }
   }

   uims_reply_thing get_call_command() override
   {
      switch (m_step) {
      case Step::starting:
         m_first_call = true;
         return submit_call();
      case Step::starting_over:
         return submit_in_order(m_other_order);
      case Step::looking_up_at_home:
         m_outcome = look_up(m_lookup, true);
         return go_home();
      case Step::submitted:
         calling_level = m_level == SQ_LEVEL_PLUS ? l_plus : l_mainstream;
         if (config_history_ptr == m_history_before + 1) {
            if (m_inputs.empty() && m_follow_up.empty()) {
               const std::string mistake = contradiction();
               if (!mistake.empty()) {
                  m_outcome = failure(SQ_ILLEGAL_CALL, mistake);
                  m_attempt = Attempt::as_called;
                  if (m_first_call) return go_home();
                  m_step = Step::cleaning_up;
                  return command(command_undo);
               }
            }
            if (m_attempt == Attempt::by_ends || (m_attempt == Attempt::by_centers && has_warnings())) {
               // Not obvious enough. The first failure stands.
               m_attempt = Attempt::as_called;
               m_step = Step::cleaning_up;
               return command(command_undo);
            }
            if (!m_follow_up.empty()) {
               m_history_before = config_history_ptr;
               m_inputs = {m_follow_up};
               m_follow_up.clear();
               m_lines.clear();
               m_calls_in_first = 2;
               return submit_next_input();
            }
            m_step = Step::idle;
            if (m_first_call) forget_finale();
            if (m_first_call) m_order_changed_in_first = m_order_changed;
            answer(describe(Result(), false));
            break;
         }
         // Either the call was executed and failed, or Sd wants more input.
         if (!m_inputs.empty() && !call_failed()) return submit_next_input();
         return reject(call_failed() ? failure(SQ_ILLEGAL_CALL, error_text())
                       : failure(SQ_INCOMPLETE_CALL));
      case Step::trying_again:
         m_inputs = {(m_attempt == Attempt::by_ends ? "ends " : "centers ") + m_wording};
         m_step = Step::submitted;
         m_lines.clear();
         return submit_next_input();
      case Step::cleaning_up:
         m_step = Step::idle;
         answer(describe(m_outcome, false));
         break;
      case Step::undoing:
         m_step = Step::idle;
         answer(describe(Result(), false));
         break;
      case Step::idle:
         break;
      default:
         throw std::runtime_error("Sd asked for a call unexpectedly");
      }

      for (;;) {
         const Request request = next_request();
         switch (request.op) {
         case Op::call:
            m_call_text = normalized(request.text);
            m_start_prefix.clear();
            if (finale_of(m_call_text) != Finale::none) {
               answer(describe(dance_finale(finale_of(m_call_text)), false));
               break;
            }
            if (!m_finale.empty()) {
               if (!is_call(m_call_text, true)) {
                  Result outcome = look_up({Op::split, request.text}, true);
                  if (outcome.status == SQ_OK) outcome = failure(SQ_UNKNOWN_CALL);   // More than one.
                  outcome.message.clear();
                  answer(describe(std::move(outcome), false));
                  break;
               }
               m_step = Step::beginning_anew;
               return command(command_abort);
            }
            m_first_call = false;
            return submit_call();
         case Op::undo:
            if (!m_finale.empty()) {
               m_finale.pop_back();
               answer(describe(Result(), false));
               break;
            }
            if (call_count() == 1) {
               m_outcome = Result();
               return go_home();
            }
            m_step = Step::undoing;
            return command(command_undo);
         case Op::reset:
            forget_finale();
            m_outcome = Result();
            return go_home();
         case Op::complete:
         case Op::split:
            m_start_prefix.clear();
            m_call_text = normalized(request.text);
            if (!m_finale.empty()) take_starting_couples();
            answer(describe(look_up(request, !m_finale.empty()), false));
            break;
         default:
            answer(describe(Result(), false));
         }
      }
   }

private:
   enum class Step {
      idle,
      starting,            // A start was chosen; the call text is still to be submitted.
      looking_up_at_home,  // A start was chosen only to use the matcher.
      submitted,           // Sd is executing a call.
      changing_order,      // Aborting the sequence in order to try m_other_order.
      beginning_anew,      // Aborting a finished sequence because of another call.
      starting_over,       // A start was chosen for m_other_order.
      trying_again,        // The call failed and is to be submitted for some of the dancers.
      cleaning_up,         // Discarding input that did not become a call.
      undoing,
      returning_home       // Aborting the sequence; m_outcome is the answer.
   };

   static Result failure(sq_status status, std::string message = "")
   {
      Result result;
      result.status = status;
      result.message = std::move(message);
      return result;
   }

   uims_reply_thing go_home()
   {
      m_step = Step::returning_home;
      return command(command_abort);
   }

   // Ends a failed request in the state in which it began.
   uims_reply_thing reject(Result outcome)
   {
      m_inputs.clear();
      m_follow_up.clear();
      if (m_other_order.start != start_select_exit) {
         // The other order is either being tried right now or comes next.
         if (m_step == Step::submitted && !m_order_changed) {
            m_order_changed = true;
            m_outcome = std::move(outcome);
            m_step = Step::changing_order;
            return command(command_abort);
         }
         return go_home();   // The first failure explains it better.
      }
      if (m_attempt == Attempt::as_called) {
         m_outcome = std::move(outcome);
         if (m_first_call) return go_home();
         if (m_outcome.status == SQ_ILLEGAL_CALL && may_mean_centers()) {
            // In a double pass thru, the ends only see the centers' backs.
            m_attempt = m_formation_before == call_list_dpt ? Attempt::by_centers : Attempt::by_ends;
            m_step = Step::trying_again;
            return command(command_erase);
         }
      }
      else if (m_attempt == Attempt::by_ends) {
         m_attempt = Attempt::by_centers;
         m_step = Step::trying_again;
         return command(command_erase);
      }
      m_attempt = Attempt::as_called;
      m_step = Step::cleaning_up;
      return command(command_erase);
   }

   // Removes a leading "heads" or "sides" from the call text.
   start_select_kind take_starting_couples()
   {
      static const std::pair<const char *, start_select_kind> starts[] = {
         {"heads ", start_select_heads_start}, {"sides ", start_select_sides_start}};
      for (const auto &start : starts) {
         if (starts_with(m_call_text, start.first)) {
            m_start_prefix = start.first;
            m_call_text.erase(0, m_start_prefix.size());
            return start.second;
         }
      }
      m_start_prefix.clear();
      return start_select_as_they_are;
   }

   // ---- Parsing ----

   int match(const std::string &text, int menu, bool list)
   {
      matcher_class &matcher = *gg77->matcher_p;
      matcher.m_active_result.valid = false;
      matcher.m_final_result.valid = false;
      matcher.m_final_result.exact = false;
      matcher.erase_matcher_input();
      matcher.copy_to_user_input(text.c_str());

      // Some searches change the list of calls that suits the formation.
      const call_list_kind here = parse_state.call_list_to_use;
      const int count = matcher.match_user_input(menu, list, false, false);
      parse_state.call_list_to_use = here;
      return count;
   }

   // True if the text is a complete call or concept in the given menu. Sd itself
   // would also accept any unambiguous beginning. That is handy for typing,
   // but would turn half-heard speech into calls.
   bool match_exactly(const std::string &text, int menu)
   {
      if (match(text, menu, false) == 0) return false;
      const match_result &found = gg77->matcher_p->m_final_result;
      return found.exact &&
         (found.match.kind == ui_call_select || found.match.kind == ui_concept_select);
   }

   // As above, but a mere concept such as "twice" is not enough.
   bool match_call(const std::string &text, int menu)
   {
      if (!match_exactly(text, menu)) return false;
      const modifier_block *part = &gg77->matcher_p->m_final_result.match;
      while (part && part->kind == ui_concept_select) part = part->packed_next_conc_or_subcall;
      return part && part->kind == ui_call_select;
   }

   // Empty if the text is too long for Sd.
   static std::vector<std::string> sd_wordings_of(const std::string &text)
   {
      std::vector<std::string> wordings;
      if (text.size() < MAX_TEXT_LINE_LENGTH) wordings = sd_wordings(normalized(text));
      wordings.erase(std::remove_if(wordings.begin(), wordings.end(), [](const std::string &wording) {
                        return wording.size() >= MAX_TEXT_LINE_LENGTH; }),
                     wordings.end());
      return wordings;
   }

   // The way to spell a call that Sd knows in any formation, or empty.
   std::string known_wording(const std::string &text)
   {
      // Finding the calls in a long text asks for the same ones over and over.
      constexpr size_t kMostRemembered = 50000;
      const auto remembered = m_known_wordings.find(text);
      if (remembered != m_known_wordings.end()) return remembered->second;
      if (m_known_wordings.size() >= kMostRemembered) m_known_wordings.clear();

      std::string &known = m_known_wordings[text];
      for (const std::string &wording : sd_wordings_of(text)) {
         if (wording.empty() || !match_call(wording, call_list_any)) continue;
         known = wording;
         break;
      }
      return known;
   }

   // Lists the completions of the first wording that has any.
   std::vector<std::string> completions(const std::vector<std::string> &wordings,
                                        const std::string &prefix, int menu)
   {
      m_candidates.clear();
      for (const std::string &wording : wordings) {
         m_listing = true;
         gg77->matcher_p->m_showing_has_stopped = false;
         match(wording, menu, true);
         m_listing = false;
         if (!m_candidates.empty()) break;
      }
      for (std::string &candidate : m_candidates) candidate.insert(0, prefix);
      return m_candidates;
   }

   std::vector<std::string> completions_of(const std::string &text)
   {
      std::vector<std::string> found = completions(sd_wordings_of(text), m_start_prefix,
                                                   static_cast<int>(parse_state.call_list_to_use));
      return found.empty() ? parse_simultaneous(text, true).candidates : found;
   }

   // ---- Calls that contain other calls ----

   // Some of Sd's calls have a slot for another call at the end, for example
   // "explode and <anything>". Returns Sd's inputs, or nothing.
   std::vector<std::string> parse_slot(const std::string &text)
   {
      for (size_t space = text.rfind(' '); space != std::string::npos && space > 0;
           space = text.rfind(' ', space - 1)) {
         const std::string outer = known_wording(text.substr(0, space) + " <anything>");
         if (outer.empty()) continue;
         const std::string inner = known_wording(text.substr(space + 1));
         if (!inner.empty()) return {outer, inner};
      }
      return {};
   }

   struct Group {
      std::string name;       // In Sd's wording; empty if there is none.
      selector_kind who = selector_uninitialized;
      std::string rest;       // What they do.
   };

   static std::string simultaneous_concept(const std::string &name) { return name + " (while the others)"; }

   // Splits "the men trade" into boys and trade. Prefers "center 4" to "center".
   Group leading_group(const std::string &text)
   {
      const std::string words = starts_with(text, "the ") ? text.substr(4) : text;
      constexpr int kLongestName = 6;
      std::vector<size_t> ends;
      for (size_t space = words.find(' '); space != std::string::npos && ends.size() < kLongestName;
           space = words.find(' ', space + 1))
         ends.push_back(space);
      if (ends.size() < kLongestName) ends.push_back(words.size());

      for (auto end = ends.rbegin(); end != ends.rend(); ++end) {
         for (const std::string &name : sd_wordings_of(words.substr(0, *end))) {
            if (name.empty() || !match_exactly(simultaneous_concept(name), call_list_any)) continue;
            const modifier_block &found = gg77->matcher_p->m_final_result.match;
            // "Twice centers" is more than a group.
            if (!found.concept_ptr || found.concept_ptr->kind != concept_some_vs_others) continue;
            return {name, found.call_conc_options.who.who[0],
                    *end < words.size() ? words.substr(*end + 1) : ""};
         }
      }
      return {};
   }

   // Calls such as run and fold, which Sd only knows together with who does
   // them, are danced around the others.
   bool involves_others(const Group &group)
   {
      return !group.rest.empty() && known_wording(group.rest).empty() &&
         !known_wording(group.name + " " + group.rest).empty();
   }

   bool has_call(const Group &group)
   {
      return !known_wording(group.rest).empty() || involves_others(group);
   }

   // Two groups dancing at once from the squared set. The first one goes into
   // the middle, the second one stays outside.
   struct Order {
      start_select_kind start = start_select_exit;   // Exit means that there is no order.
      std::string first, second;
   };

   struct Simultaneous {
      sq_status status = SQ_UNKNOWN_CALL;
      std::string message;
      std::vector<std::string> inputs;       // For Sd, one per prompt.
      Order orders[2];                       // Instead of inputs, from the squared set.
      bool is_understood = false;            // Both groups have a call, legal or not.
      std::vector<std::string> candidates;
   };

   // Understands "centers trade while the ends circulate". The second group must
   // be everyone not in the first one, because that is what Sd takes it for.
   // With only_complete, lists completions even if the text is a full call.
   Simultaneous parse_simultaneous(const std::string &text, bool only_complete = false)
   {
      Simultaneous result;
      static const std::regex separator("^(.+?),? (?:while(?: the)?|as the)( .*)?$");
      static const std::regex others("^(?:others|other dancers|other couples|other [246]|rest)(?: (.*))?$");
      std::smatch parts;
      if (!std::regex_match(text, parts, separator)) return result;
      const std::string first_text = parts[1], second_text = trimmed(parts[2]);

      Group first;
      if (m_start_prefix.empty()) first = leading_group(first_text);
      else {
         first = leading_group(trimmed(m_start_prefix));
         first.rest = first_text;
      }
      if (first.name.empty()) return result;

      const std::string beginning = m_start_prefix + first_text + " while the ";
      if (second_text.empty()) {
         result.status = SQ_INCOMPLETE_CALL;
         const selector_kind opposite = selector_list[first.who].opposite;
         result.candidates.push_back(beginning + (opposite == selector_uninitialized
                                                  ? "others" : selector_list[opposite].name) + " <ANYTHING>");
         return result;
      }

      Group second;
      std::smatch rest;
      if (std::regex_match(second_text, rest, others)) {
         second.who = selector_list[first.who].opposite;
         second.name = second.who == selector_uninitialized ? "others" : selector_list[second.who].name;
         second.rest = rest[1];
      }
      else {
         second = leading_group(second_text);
         if (second.name.empty()) return result;
         if (selector_list[first.who].opposite != second.who &&
             selector_list[second.who].opposite != first.who) {
            result.status = SQ_ILLEGAL_CALL;
            result.message = std::string("The ") + selector_list[second.who].name +
               " are not everyone else when the " + selector_list[first.who].name + " do something.";
            result.is_understood = has_call(first) && has_call(second);
            return result;
         }
      }

      const std::string second_call = known_wording(second.rest);

      // Sd has a few calls of its own for this, such as "promenade halfway,
      // while the others <anything>".
      const std::string outer = known_wording(first_text + " while the others <anything>");
      const std::string first_call = known_wording(first.rest);
      for (const Group &group : {first, second}) {
         if (!only_complete && outer.empty() && involves_others(group)) {
            result.status = SQ_ILLEGAL_CALL;
            result.message = "\"" + group.name + " " + group.rest + "\" needs the others, so they cannot do something else.";
            result.is_understood = has_call(first) && has_call(second);
            return result;
         }
      }
      if (!only_complete && !second_call.empty() && !(outer.empty() && first_call.empty())) {
         result.status = SQ_OK;
         result.is_understood = true;
         if (!outer.empty()) result.inputs = {outer, second_call};
         else if (m_start_prefix.empty())
            result.inputs = {simultaneous_concept(first.name), first_call, second_call};
         else {
            const bool heads_first = first.who == selector_heads;
            const std::string first_group = first.name + " ";
            const std::string second_group = heads_first ? "sides " : "heads ";
            result.orders[0] = {heads_first ? start_select_heads_start : start_select_sides_start,
                                known_wording(first.rest), known_wording(second_group + second.rest)};
            result.orders[1] = {heads_first ? start_select_sides_start : start_select_heads_start,
                                known_wording(second.rest), known_wording(first_group + first.rest)};
            for (const Order &order : result.orders)
               if (order.first.empty() || order.second.empty()) {
                  result.status = SQ_UNKNOWN_CALL;
                  result.is_understood = false;
               }
         }
         return result;
      }

      // Say what is missing in the first of the two that is not right.
      if (outer.empty() && first_call.empty()) {
         const std::string before = first_text.substr(0, first_text.size() - first.rest.size());
         result.candidates = completions(sd_wordings_of(first.rest), m_start_prefix + before, call_list_any);
         const size_t cut = beginning.size() - std::strlen(" while the ");
         for (std::string &candidate : result.candidates) candidate += (beginning + second_text).substr(cut);
      }
      else {
         const std::string before = second_text.substr(0, second_text.size() - second.rest.size());
         const std::string gap = second.rest.empty() ? " " : "";
         result.candidates = completions(sd_wordings_of(second.rest), beginning + before + gap, call_list_any);
      }
      if (!result.candidates.empty()) result.status = SQ_INCOMPLETE_CALL;
      return result;
   }

   // ---- The way home ----

   enum class Finale { none, left_allemande, right_and_left_grand, promenade, swing_and_promenade,
                       wrong_way_promenade };

   static const char *name_of(Finale finale)
   {
      switch (finale) {
      case Finale::left_allemande: return "left allemande";
      case Finale::right_and_left_grand: return "right and left grand";
      case Finale::promenade: return "promenade home";
      case Finale::swing_and_promenade: return "swing and promenade home";
      case Finale::wrong_way_promenade: return "wrong way promenade home";
      default: return "";
      }
   }

   static Finale finale_of(const std::string &text)
   {
      static const std::string partner = "(?: (?:your |the |with your )?(?:partner|own))?";
      static const std::pair<std::regex, Finale> finales[] = {
         {std::regex("(?:left allemande|allemande left|l\\.? ?a)(?: (?:with )?(?:your |the |that )?corner(?: girl)?)?"),
          Finale::left_allemande},
         {std::regex("(?:right and left|r and l|r\\.? ?l\\.?) ?(?:grand|g)"), Finale::right_and_left_grand},
         {std::regex("promenade" + partner + "(?: home)?"), Finale::promenade},
         {std::regex("swing" + partner + " and promenade" + partner + "(?: home)?"), Finale::swing_and_promenade},
         {std::regex("(?:wrong way|reverse) promenade(?: home)?"), Finale::wrong_way_promenade},
      };
      if (text.size() > 80) return Finale::none;
      const std::string wording = sd_wordings(text).front();
      for (const auto &finale : finales)
         if (std::regex_match(wording, finale.first)) return finale.second;
      return Finale::none;
   }

   // Whether it leads home from here, according to Sd.
   bool resolves(Finale finale)
   {
      if (!configuration::sequence_is_resolved()) return false;
      const std::string getout = joined(captured([] { gg77->write_resolve_text(false); }));
      const std::string main_part = getout.substr(0, getout.find("  ("));
      // In a circle, everyone has the partner on one side and the corner on the other.
      if (starts_with(getout, "circle ") || starts_with(getout, "in resolved facing lines") ||
          main_part == "at home" || main_part == "approximately at home") return finale != Finale::wrong_way_promenade;
      switch (finale) {
      case Finale::left_allemande: return main_part == "left allemande";
      case Finale::right_and_left_grand: return main_part == "right and left grand";
      case Finale::swing_and_promenade:
         if (main_part == "right and left grand") return true;   // Facing the partner.
         [[fallthrough]];
      case Finale::promenade: return main_part == "promenade" || main_part == "single file promenade";
      case Finale::wrong_way_promenade: return main_part == "reverse promenade";
      default: return false;
      }
   }

   Result dance_finale(Finale finale)
   {
      if (m_finale.empty()) {
         if (!resolves(finale))
            // Does not tell whether another finale would do. That would spoil a mental image.
            return failure(SQ_ILLEGAL_CALL, "This does not lead home from here.");
         m_calls_before_finale = call_count();
      }
      m_finale.push_back(name_of(finale));
      return Result();
   }

   void forget_finale()
   {
      m_finale.clear();
      m_calls_before_finale = 0;
   }

   static void add_finales(std::vector<std::string> &candidates, const std::string &beginning,
                           const std::string &before, const std::string &after)
   {
      if (beginning.size() < 2) return;
      size_t place = 0;
      for (const char *name : {"left allemande", "allemande left", "right and left grand", "promenade home",
                               "swing and promenade home", "wrong way promenade home"}) {
         const std::string candidate = before + name + after;
         if (starts_with(name, beginning.c_str()) &&
             std::find(candidates.begin(), candidates.end(), candidate) == candidates.end())
            candidates.insert(candidates.begin() + place++, candidate);
      }
   }

   // ---- Several calls in one text ----

   struct Word {
      std::string text;
      bool ends_phrase = false;   // Followed by a comma or the like.
   };

   static std::vector<Word> words_of(const std::string &text)
   {
      static const std::string marks = ",;.!?-";
      std::vector<Word> words;
      size_t begin = 0;
      while (begin < text.size()) {
         const size_t end = std::min(text.find(' ', begin), text.size());
         const std::string word = text.substr(begin, end - begin);
         const size_t last = word.find_last_not_of(marks);
         if (last != std::string::npos) words.push_back({word.substr(0, last + 1), last + 1 < word.size()});
         else if (!words.empty()) words.back().ends_phrase = true;
         begin = end + 1;
      }
      return words;
   }

   static std::string text_of(const std::vector<Word> &words, size_t begin, size_t end)
   {
      std::string text;
      for (size_t i = begin; i < end; i++) {
         if (!text.empty()) text += ' ';
         text += words[i].text;
         if (words[i].ends_phrase && i + 1 < end) text += ',';
      }
      return text;
   }

   // "Centers swing thru, others trade": the others are those who had nothing to
   // do in the previous call. Without one, the text stays as it is.
   std::string with_others_named(const std::string &text, std::string previous_call)
   {
      static const std::regex others("^(?:the )?others (.+)$");
      std::smatch rest;
      if (!std::regex_match(text, rest, others)) return text;
      previous_call.erase(0, previous_call.find_first_not_of("( "));
      std::replace(previous_call.begin(), previous_call.end(), ',', ' ');
      const Group group = leading_group(normalized(previous_call));
      if (group.name.empty() || selector_list[group.who].opposite == selector_uninitialized) return text;
      return std::string(selector_list[selector_list[group.who].opposite].name) + " " + rest[1].str();
   }

   // True if submit_call would understand the text, even if it is illegal.
   bool is_call(const std::string text, bool at_home)
   {
      const std::string call_text = std::exchange(m_call_text, text);
      const std::string start_prefix = std::exchange(m_start_prefix, "");
      if (at_home) take_starting_couples();
      if (finale_of(text) != Finale::none) {
         m_call_text = call_text;
         m_start_prefix = start_prefix;
         return true;
      }
      m_call_text = with_others_named(m_call_text, "centers");   // Anyone will do.
      const bool result = !m_call_text.empty() &&
         (!known_wording(m_call_text).empty() || !parse_slot(sd_wordings_of(m_call_text).front()).empty() ||
          parse_simultaneous(m_call_text).is_understood);
      m_call_text = call_text;
      m_start_prefix = start_prefix;
      return result;
   }

   struct Split {
      std::vector<std::string> calls;   // As many as are understood from the beginning.
      std::string before, unknown, after;   // Without unknown, everything is.
   };

   // "Tag the line, left" ends with a call of its own that callers shorten. "1/2
   // tag, right and left thru" does not.
   static std::string with_facing_named(const std::string &text)
   {
      static const std::regex shortened(
         "\\b((?:centers|ends|boys|men|girls|ladies) )?((?:(?:1/2|3/4|1/4|half) )?tag the line|(?:1/2|3/4|half) tag),? "
         "(in|out|(?:left|right)(?=$|,| then ))\\b");
      return std::regex_replace(text, shortened, "$1$2, $1face $3");
   }

   // Prefers few long calls to many short ones: "trade the wave" is not a trade.
   Split split(const std::string &text, bool at_home)
   {
      constexpr size_t kMostWords = 250, kLongestCall = 20;
      static const std::regex connector("and|then|now|&");
      const std::vector<Word> words = words_of(with_facing_named(text));
      const size_t count = words.size();
      Split result;
      if (count == 0 || count > kMostWords) {
         result.unknown = text;
         return result;
      }

      // The next call begins after "and then". Those words cannot be the last.
      const auto next_begin = [&](size_t end) {
         size_t begin = end;
         while (begin < count && std::regex_match(words[begin].text, connector)) begin++;
         return begin == count ? end : begin;
      };

      // First find all calls that can follow each other from the beginning.
      std::vector<std::vector<size_t>> ends(count);
      std::vector<bool> reachable(count + 1, false);
      std::vector<bool> begins_at_home(count + 1, false);
      begins_at_home[0] = at_home;
      reachable[0] = true;
      size_t farthest = 0;
      for (size_t begin = 0; begin < count; begin++) {
         if (!reachable[begin]) continue;
         farthest = begin;
         for (size_t end = std::min(count, begin + kLongestCall); end > begin; end--) {
            // "Swing thru, double pass thru" is not "swing thru double, pass thru".
            if (end < count && words[end - 1].text == "double" && !words[end - 1].ends_phrase &&
                words[end].text == "pass") continue;
            // Sd often refuses "ends trade and roll", but not one after the other.
            if (end - begin > 2 && words[end - 1].text == "roll" && words[end - 2].text == "and" &&
                !leading_group(text_of(words, begin, end)).name.empty()) continue;
            if (!is_call(text_of(words, begin, end), begins_at_home[begin])) continue;
            ends[begin].push_back(end);   // The longest comes first.
            reachable[next_begin(end)] = true;
            if (finale_of(text_of(words, begin, end)) != Finale::none) begins_at_home[next_begin(end)] = true;
            if (begin == 0 && end == count) break;
         }
      }
      const size_t goal = reachable[count] ? count : farthest;

      // Then choose the best way to the goal, starting there.
      struct Way {
         int calls = -1, commas_inside = 0;
         size_t end = 0;
      };
      std::vector<Way> ways(count + 1);
      ways[goal].calls = 0;
      for (size_t begin = goal; begin-- > 0;) {
         for (const size_t end : ends[begin]) {
            const Way &rest = ways[next_begin(end)];
            if (rest.calls < 0) continue;
            Way way{rest.calls + 1, rest.commas_inside, end};
            for (size_t i = begin; i + 1 < end; i++) way.commas_inside += words[i].ends_phrase;
            Way &best = ways[begin];
            if (best.calls < 0 || std::tie(way.calls, way.commas_inside) <
                std::tie(best.calls, best.commas_inside))
               best = way;
         }
      }
      for (size_t begin = 0; begin < goal; begin = next_begin(ways[begin].end))
         result.calls.push_back(text_of(words, begin, ways[begin].end));

      if (goal < count) {
         size_t end = goal + 1;
         while (end < count && !words[end - 1].ends_phrase) end++;
         result.before = text_of(words, 0, goal);
         if (goal > 0) result.before += words[goal - 1].ends_phrase ? ", " : " ";
         result.unknown = text_of(words, goal, end);
         if (end < count) result.after = ", " + text_of(words, end, count);
      }
      return result;
   }

   // Completes the first call that is not understood.
   std::vector<std::string> completions_of(const Split &split)
   {
      if (split.unknown.empty()) return {};
      const std::string start_prefix = std::exchange(m_start_prefix, "");
      if (split.before.empty() && !start_prefix.empty() && starts_with(split.unknown, start_prefix.c_str()))
         m_start_prefix = start_prefix;
      const std::string text = split.unknown.substr(m_start_prefix.size());
      std::vector<std::string> found = completions(sd_wordings_of(text), m_start_prefix, call_list_any);
      if (found.empty()) found = parse_simultaneous(text, true).candidates;
      for (std::string &candidate : found) candidate = split.before + candidate + split.after;
      add_finales(found, split.unknown, split.before, split.after);
      m_start_prefix = start_prefix;
      return found;
   }

   Result look_up(const Request &request, bool at_home)
   {
      const std::string text = normalized(request.text);
      Result result;
      if (request.op == Op::complete) {
         result.candidates = completions_of(m_call_text);
         add_finales(result.candidates, text, "", "");
         if (result.candidates.empty()) result.candidates = completions_of(split(text, at_home));
         return result;
      }
      const Split parts = split(text, at_home);
      if (parts.unknown.empty() && !parts.calls.empty()) {
         result.candidates = parts.calls;
         return result;
      }
      result.message = parts.unknown;
      result.candidates = completions_of(parts);
      result.status = result.candidates.empty() ? SQ_UNKNOWN_CALL : SQ_INCOMPLETE_CALL;
      return result;
   }

   // ---- Calls that only the centers can do ----

   enum class Attempt { as_called, by_ends, by_centers };

   // Whether the centers are in a different situation than the ends. In waves or
   // facing lines, a call that fails is a mistake, even if some could do it.
   static bool has_distinct_centers(int formation)
   {
      return formation == call_list_tby || formation == call_list_dpt ||
         formation == call_list_qtag || formation == call_list_any;
   }

   bool may_mean_centers()
   {
      static const std::regex for_all("\\b(?:all|split|grand|eight chain|double pass|trade by|ping pong|"
                                      "relay|gears|load the boat|others)\\b");
      static const std::regex names_girls("\\bladies chain\\b");
      return !m_first_call && !m_wording.empty() && has_distinct_centers(m_formation_before) &&
         !std::regex_search(m_wording, for_all) &&
         (leading_group(m_wording).name.empty() || std::regex_search(m_wording, names_girls)) &&
         !known_wording("centers " + m_wording).empty() && !known_wording("ends " + m_wording).empty();
   }

   // ---- Things that callers say but Sd does not check ----

   // Whether what was called does not fit what has just been danced.
   std::string contradiction()
   {
      static const std::regex direction("\\brun (left|right)$");
      static const std::regex cast("\\bcast (right|left) 3/4$");
      static const std::regex very_centers("\\bvery center (boy|man|men|girl|lady|ladies)");
      std::smatch said;
      const bool names_direction = std::regex_search(m_call_text, said, direction);
      const std::string side = names_direction ? said[1].str() : "";
      const bool names_hand = std::regex_search(m_call_text, said, cast);
      const bool is_right_hand = names_hand && said[1].str() == "right";
      const bool names_role = std::regex_search(m_call_text, said, very_centers);
      const std::string first_letter = names_role ? said[1].str().substr(0, 1) : "";
      if (!names_direction && !names_hand && !names_role) return "";

      const std::vector<sq_dancer> after = dancers_of(configuration::current_config().state);
      if (after.size() != m_dancers_before.size()) return "";
      for (size_t i = 0; i < after.size(); i++) {
         const sq_dancer &from = m_dancers_before[i], &to = after[i];
         const bool has_turned = std::fabs(std::fabs(to.facing - from.facing) - 180) < 1;
         if (names_direction && has_turned) {
            const double facing = from.facing * std::acos(-1.0) / 180;
            const double to_the_right = (to.x - from.x) * std::cos(facing) - (to.y - from.y) * std::sin(facing);
            if ((to_the_right > 0) != (side == "right"))
               return std::string("From here, they can only run ") + (side == "right" ? "left." : "right.");
         }
         // Three quarters clockwise look like one quarter the other way.
         const double turn = std::fmod(to.facing - from.facing + 360, 360);
         if (names_hand && std::fabs(turn - (is_right_hand ? 90 : 270)) < 1)
            return std::string("They do not have ") + (is_right_hand ? "right" : "left") + " hands joined.";
         const bool has_moved = to.facing != from.facing ||
            std::fabs(to.x - from.x) + std::fabs(to.y - from.y) > 0.1;
         if (names_role && has_moved && (from.role == SQ_BOY) != (first_letter == "b" || first_letter == "m"))
            return "The very centers are someone else.";
      }
      return "";
   }

   bool has_warnings()
   {
      std::vector<std::string> warnings;
      read_call(config_history_ptr, warnings);
      return !warnings.empty();
   }

   // ---- Submitting ----

   uims_reply_thing submit_call()
   {
      m_history_before = config_history_ptr;
      m_inputs.clear();
      m_follow_up.clear();
      m_other_order = Order();
      m_order_changed = false;
      if (m_first_call) m_calls_in_first = 1;

      m_dancers_before = dancers_of(configuration::current_config().state);
      if (!m_first_call) {
         std::vector<std::string> warnings;
         m_call_text = with_others_named(m_call_text, read_call(config_history_ptr, warnings));
      }

      const int here = static_cast<int>(parse_state.call_list_to_use);
      std::vector<std::string> wordings;
      if (!m_call_text.empty()) wordings = sd_wordings_of(m_call_text);

      // Sd's menu for this formation omits calls that cannot work. Trying those
      // anyway yields a proper explanation instead of "unknown call".
      const auto known = std::find_if(wordings.begin(), wordings.end(), [&](const std::string &wording) {
         return match_call(wording, here) || match_call(wording, call_list_any);
      });
      m_attempt = Attempt::as_called;
      m_formation_before = here;
      m_wording = known != wordings.end() ? *known : "";
      if (known != wordings.end()) m_inputs = {*known};
      else if (!wordings.empty()) m_inputs = parse_slot(wordings.front());

      if (m_inputs.empty()) {
         Simultaneous both = parse_simultaneous(m_call_text);
         if (both.status != SQ_OK) {
            Result outcome = failure(both.status, both.message);
            outcome.candidates = std::move(both.candidates);
            if (outcome.status == SQ_UNKNOWN_CALL) {
               outcome.candidates = completions(wordings, m_start_prefix, here);
               if (!outcome.candidates.empty()) outcome.status = SQ_INCOMPLETE_CALL;
            }
            return reject(std::move(outcome));
         }
         if (both.inputs.empty()) {
            m_other_order = both.orders[1];
            return submit_in_order(both.orders[0]);
         }
         m_inputs = std::move(both.inputs);
      }

      m_step = Step::submitted;
      m_lines.clear();
      return submit_next_input();
   }

   uims_reply_thing submit_in_order(const Order &order)
   {
      m_history_before = config_history_ptr;
      m_calls_in_first = 1;
      m_inputs = {order.first};
      m_follow_up = order.second;
      m_step = Step::submitted;
      m_lines.clear();
      return submit_next_input();
   }

   // Answers one prompt. Only for inputs that are known to match.
   uims_reply_thing submit_next_input()
   {
      const std::string input = m_inputs.front();
      m_inputs.erase(m_inputs.begin());
      if (!match_exactly(input, static_cast<int>(parse_state.call_list_to_use)) &&
          !match_exactly(input, call_list_any))
         return reject(failure(SQ_UNKNOWN_CALL));

      // Sd offers this call in Mainstream but then rejects one of its parts.
      if (input.find("single circle") != std::string::npos) calling_level = l_plus;

      // From here on, this is what Sd's own user interfaces do with a match.
      modifier_block &found = gg77->matcher_p->m_final_result.match;
      const call_conc_option_state saved_options = found.call_conc_options;
      there_is_a_call = false;
      uims_reply_kind kind = found.kind;
      const int index = found.index;
      const bool cancelled = deposit_call_tree(&found, nullptr,
                                               DFM1_CALL_MOD_MAND_ANYCALL / DFM1_CALL_MOD_BIT);
      found.call_conc_options = saved_options;
      if (there_is_a_call) {
         parse_state.topcallflags1 = the_topcallflags;
         kind = ui_call_select;
      }
      return uims_reply_thing(cancelled ? ui_user_cancel : kind, index);
   }

   // ---- Reading Sd's state ----

   // Since the squared set, as seen from outside.
   int call_count() const { return config_history_ptr - m_calls_in_first; }

   Result describe(Result result, bool squared_set)
   {
      const setup *state;
      if (!m_finale.empty()) {
         state = configuration::startinfolist[start_select_as_they_are].the_setup_p;
         result.formation = "squared set";
         result.call_count = m_calls_before_finale + static_cast<int>(m_finale.size());
         result.last_call = m_finale.back();
      }
      else if (squared_set) {
         state = configuration::startinfolist[start_select_as_they_are].the_setup_p;
         result.formation = "squared set";
      }
      else {
         state = &configuration::current_config().state;
         result.call_count = call_count();
         if (parse_state.call_list_to_use > call_list_any)
            result.formation = menu_names[parse_state.call_list_to_use];
         result.last_call = read_call(config_history_ptr, result.warnings);
         if (result.call_count == 1 && m_calls_in_first == 2) {
            const std::string before = read_call(config_history_ptr - 1, result.warnings);
            result.last_call = m_order_changed_in_first ? result.last_call + " WHILE THE " + before
               : before + " WHILE THE " + result.last_call;
         }
         if (configuration::sequence_is_resolved())
            result.getout = joined(captured([] { gg77->write_resolve_text(false); }));
      }
      result.dancers = dancers_of(*state);
      return result;
   }

   template <class Printer>
   std::vector<std::string> captured(Printer print)
   {
      gg77->newline();   // Flush whatever is on Sd's current line.
      m_lines.clear();
      print();
      gg77->newline();
      return std::move(m_lines);
   }

   // Sd prints " 2:   swing thru", followed by "  Warning:  ..." lines. Long
   // lines are continued on lines that begin with three blanks.
   std::string read_call(int index, std::vector<std::string> &warnings)
   {
      std::string call;
      std::string *target = &call;
      for (const std::string &line : captured([index] {
              gg77->write_history_line(index, false, false, file_write_no); })) {
         static const std::string warning = "  Warning:  ";
         std::string text = line;
         if (starts_with(line, warning.c_str())) {
            warnings.emplace_back();
            target = &warnings.back();
            text = line.substr(warning.size());
         }
         else if (target->empty()) {
            const size_t colon = line.find(':');
            if (colon != std::string::npos) text = line.substr(colon + 1);
         }
         text = trimmed(text);
         if (text.empty()) continue;
         if (!target->empty()) *target += ' ';
         *target += text;
      }
      return call;
   }

   // After a failure, Sd prints "Can't do this call:", the call, and the reason.
   std::vector<std::string>::const_iterator failure_report() const
   {
      return std::find(m_lines.begin(), m_lines.end(), "Can't do this call:");
   }

   bool call_failed() const { return failure_report() != m_lines.end(); }

   std::string error_text() const
   {
      const auto start = failure_report();
      const auto end = std::find(start, m_lines.end(), "");
      const std::string text = joined({std::next(start), end});

      // Cut off the call. The reason begins with one of these.
      size_t reason = text.rfind("Some people (");
      if (reason == std::string::npos) reason = text.rfind("Some person (");
      if (reason == std::string::npos && !error_message1.empty())
         reason = text.rfind(trimmed(error_message1));
      if (reason != std::string::npos) return text.substr(reason);
      return error_message1.empty() ? text : trimmed(error_message1);
   }

   // To Sd, diamonds and quarter tags are one setup. Only the facing directions
   // tell them apart: the points of diamonds stand between two centers, but
   // the outside couples of a quarter tag stand in front of the very centers.
   // Same test as in ui_utils::printsetup.
   static double quarter_tag_outside_x(const setup &state)
   {
      const personrec *p = state.people;
      const bool diamonds = (p[0].id1 & p[1].id1 & p[4].id1 & p[5].id1 & 1) &&
         (p[2].id1 & p[3].id1 & p[6].id1 & p[7].id1 & 010);
      return diamonds ? 4.0 : 2.0;
   }

   static std::vector<sq_dancer> dancers_of(const setup &state)
   {
      std::vector<sq_dancer> dancers(8);
      unsigned found = 0;
      const coordrec *coordinates = setup_attrs[state.kind].nice_setup_coords;
      if (!coordinates) return {};

      for (int place = 0; place <= attr::slimit(&state); place++) {
         const uint32_t id = state.people[place].id1;
         if (!(id & BIT_PERSON)) continue;

         const int who = (id >> 6) & 7;
         sq_dancer &dancer = dancers[who];
         dancer.couple = who / 2 + 1;
         dancer.role = (who & 1) ? SQ_GIRL : SQ_BOY;
         dancer.x = (state.kind == s_qtag && coordinates->yca[place] != 0
                     ? std::copysign(quarter_tag_outside_x(state), coordinates->xca[place])
                     : coordinates->xca[place]) / kSdUnitsPerDancer;
         dancer.y = coordinates->yca[place] / kSdUnitsPerDancer;
         dancer.facing = 90.0 * ((id + state.rotation) & 3);

         // The tables describe the setup in its standard orientation. Turn it
         // clockwise into its actual one.
         for (int quarter = 0; quarter < (state.rotation & 3); quarter++) {
            const double x = dancer.x;
            dancer.x = dancer.y;
            dancer.y = -x;
         }
         if (state.eighth_rotation & 1) {
            const double x = dancer.x, y = dancer.y, r = std::sqrt(0.5);
            dancer.x = r * (x + y);
            dancer.y = r * (y - x);
            dancer.facing = std::fmod(dancer.facing + 45.0, 360.0);
         }
         // Turn -0.0 into 0.0.
         dancer.x += 0.0;
         dancer.y += 0.0;
         found |= 1u << who;
      }
      if (found != 0xFF) return {};
      return dancers;
   }

   const sq_result *export_result()
   {
      const auto pointers = [](const std::vector<std::string> &from, std::vector<const char *> &to) {
         to.clear();
         for (const std::string &s : from) to.push_back(s.c_str());
      };
      pointers(m_result.warnings, m_warning_pointers);
      pointers(m_result.candidates, m_candidate_pointers);

      m_exported = sq_result();
      m_exported.status = m_result.status;
      m_exported.message = m_result.message.c_str();
      m_exported.dancer_count = static_cast<int>(m_result.dancers.size());
      std::copy(m_result.dancers.begin(), m_result.dancers.end(), m_exported.dancers);
      m_exported.call_count = m_result.call_count;
      m_exported.last_call = m_result.last_call.c_str();
      m_exported.formation = m_result.formation.c_str();
      m_exported.getout = m_result.getout.c_str();
      m_exported.warning_count = static_cast<int>(m_warning_pointers.size());
      m_exported.warnings = m_warning_pointers.data();
      m_exported.candidate_count = static_cast<int>(m_candidate_pointers.size());
      m_exported.candidates = m_candidate_pointers.data();
      return &m_exported;
   }

public:
   // ---- Output ----

   void add_new_line(std::string_view line, uint32_t) override { m_lines.emplace_back(line); }

   void show_match() override
   {
      const matcher_class &matcher = *gg77->matcher_p;
      // Skip commands such as "undo last call".
      if (!m_listing || matcher.m_final_result.match.kind == ui_command_select) return;
      std::string name = std::string(matcher.m_user_input) + matcher.m_full_extension;
      if (std::find(m_candidates.begin(), m_candidates.end(), name) == m_candidates.end())
         m_candidates.push_back(std::move(name));
      if (m_candidates.size() >= kMaxCandidates)
         gg77->matcher_p->m_showing_has_stopped = true;
   }

   // ---- Questions in the middle of a call. All are declined. ----

   uint32_t get_one_number(matcher_class &) override { return ~0U; }
   int do_circcer_popup() override { return 0; }
   int do_tagger_popup(int) override { return 0; }
   selector_kind do_selector_popup(matcher_class &) override { return selector_uninitialized; }
   direction_kind do_direction_popup(matcher_class &) override { return direction_uninitialized; }
   popup_return get_popup_string(std::string_view, std::string_view, std::string_view,
                                 std::string_view, std::string *) override
   {
      return POPUP_DECLINE;
   }
   int yesnoconfirm(Cstring, Cstring, Cstring, bool, bool) override { return POPUP_DECLINE; }
   int do_abort_popup() override { return POPUP_ACCEPT; }

   // ---- Startup and errors ----

   bool init_step(init_callback_state step, int) override
   {
      if (step == get_session_info) {   // Work without a session.
         session_index = 0;
         sequence_number = -1;
      }
      else if (step == init_database1) {
         // Sd would write a cache file to the current directory. Starting without
         // one takes a fraction of a second, so give it a name that cannot exist.
         getout_strings[calling_level] = "/dev/null/";
      }
      return false;
   }

   void fatal_error_exit(int, Cstring s1, Cstring s2) override
   {
      std::string message = s1 ? s1 : "unknown error";
      if (s2 && s2[0]) message += std::string(": ") + s2;
      throw std::runtime_error(message);
   }
   void bad_argument(Cstring s1, Cstring s2, Cstring) override { fatal_error_exit(1, s1, s2); }
   void serious_error_print(Cstring s1) override { fatal_error_exit(1, s1, nullptr); }
   void terminate(int) override { throw Shutdown(); }

   void set_utils_ptr(ui_utils *utils) override { m_utils = utils; }
   ui_utils *get_utils_ptr() override { return m_utils; }
   const char *version_string() override { return "sqwhere"; }

   // ---- Not needed ----

   void prepare_for_listing() override {}
   void set_window_title(Cstring) override {}
   void no_erase_before_n(int) override {}
   void reduce_line_count(int) override {}
   void update_resolve_menu(command_kind, int, int, resolver_display_state) override {}
   uims_reply_thing get_resolve_command() override
   {
      return uims_reply_thing(ui_resolve_select, static_cast<int>(resolve_command_abort));
   }
   bool choose_font() override { return false; }
   bool print_this() override { return false; }
   bool print_any() override { return false; }
   bool help_manual() override { return false; }
   bool help_faq() override { return false; }
   void create_menu(call_list_kind) override {}
   void dispose_of_abbreviation(const char *) override {}
   void set_pick_string(Cstring) override {}
   void display_help() override {}
   void process_command_line(int *, char ***) override {}
   void final_initialize() override {}

private:
   const std::string m_calls_path;
   const sq_level m_level;

   // Shared between the threads, guarded by m_mutex.
   std::mutex m_api_mutex;
   std::mutex m_mutex;
   std::condition_variable m_changed;
   Request m_request;
   bool m_has_request = false;
   bool m_shutdown = false;
   bool m_dead = false;
   std::string m_death_reason;
   Result m_result;

   // Used only by the application's side.
   pthread_t m_thread;
   bool m_thread_started = false;
   sq_result m_exported;
   std::vector<const char *> m_warning_pointers;
   std::vector<const char *> m_candidate_pointers;

   // Used only by Sd's thread.
   ui_utils *m_utils = nullptr;
   Step m_step = Step::idle;
   Result m_outcome;                    // The answer to give once Sd is tidy again.
   Request m_lookup;                    // The current request, if it only uses the matcher.
   std::string m_call_text;
   std::string m_start_prefix;          // "heads " or "sides " if removed from m_call_text.
   std::unordered_map<std::string, std::string> m_known_wordings;   // Empty if unknown.
   std::vector<std::string> m_inputs;   // What Sd still has to be told about the current call.
   std::vector<sq_dancer> m_dancers_before;   // Before the current call.
   std::vector<std::string> m_finale;   // The latest calls, if they have led home.
   int m_calls_before_finale = 0;
   std::string m_wording;               // The current call in Sd's words, if it is a simple one.
   int m_formation_before = call_list_any;
   Attempt m_attempt = Attempt::as_called;
   std::string m_follow_up;             // The second of two calls to Sd that are one to us.
   Order m_other_order;                 // To try if the current one does not work.
   bool m_order_changed = false;        // The current request is trying m_other_order.
   bool m_order_changed_in_first = false;
   int m_calls_in_first = 1;            // Sd's calls that make up the first of ours.
   bool m_first_call = false;           // The current request left the squared set.
   int m_history_before = 0;
   bool m_listing = false;
   std::vector<std::string> m_candidates;
   std::vector<std::string> m_lines;    // What Sd has printed.
};

struct sq_engine {
   SdFrontend frontend;
};

extern "C" {

sq_engine *sq_engine_create(const char *calls_path, sq_level level, char *error, int error_size)
{
   static std::mutex mutex;
   static bool used = false;
   try {
      std::lock_guard<std::mutex> lock(mutex);
      if (used) throw std::runtime_error("only one engine can be created per process");

      // Check this first, so that a wrong path does not use up the only attempt.
      std::FILE *file = std::fopen(calls_path, "rb");
      if (!file) throw std::runtime_error(std::string("cannot open the call database: ") + calls_path);
      std::fclose(file);

      used = true;
      std::unique_ptr<sq_engine> engine(new sq_engine{{calls_path, level}});
      engine->frontend.start();
      return engine.release();
   }
   catch (const std::exception &e) {
      if (error && error_size > 0) std::snprintf(error, error_size, "%s", e.what());
      return nullptr;
   }
}

void sq_engine_destroy(sq_engine *engine) { delete engine; }

const sq_result *sq_engine_state(sq_engine *engine)
{
   return engine->frontend.execute({Op::state, ""});
}

const sq_result *sq_engine_call(sq_engine *engine, const char *text)
{
   return engine->frontend.execute({Op::call, text});
}

const sq_result *sq_engine_undo(sq_engine *engine)
{
   return engine->frontend.execute({Op::undo, ""});
}

const sq_result *sq_engine_reset(sq_engine *engine)
{
   return engine->frontend.execute({Op::reset, ""});
}

const sq_result *sq_engine_complete(sq_engine *engine, const char *prefix)
{
   return engine->frontend.execute({Op::complete, prefix});
}

const sq_result *sq_engine_split(sq_engine *engine, const char *text)
{
   return engine->frontend.execute({Op::split, text});
}

}
