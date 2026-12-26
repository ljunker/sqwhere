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
// submitted it.
//
// Between two requests, Sd is always in one of two places:
//   - at the startup prompt. This is our squared set.
//   - at the call prompt with at least one completed call and nothing pending.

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
#include <stdexcept>
#include <string>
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

enum class Op { none, state, call, undo, reset, complete };

struct Request {
   Op op = Op::none;
   std::string text;
};

// Lower case, single spaces, none at the ends. This is what Sd's matcher expects.
std::string normalized(const std::string &text)
{
   std::string out;
   for (unsigned char c : text) {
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
      default:
         throw std::runtime_error("Sd left the sequence unexpectedly");
      }

      for (;;) {
         const Request request = next_request();
         switch (request.op) {
         case Op::call:
            m_call_text = normalized(request.text);
            m_step = Step::starting;
            return uims_reply_thing(ui_start_select, static_cast<int>(take_starting_couples()));
         case Op::undo:
            answer(describe(failure(SQ_NOTHING_TO_UNDO), true));
            break;
         case Op::complete: {
            // The matcher only knows calls while a sequence is running, so
            // briefly start one.
            m_call_text = normalized(request.text);
            m_step = Step::completing_at_home;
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
      case Step::completing_at_home:
         m_outcome = Result();
         m_outcome.candidates = completions(sd_wordings_of(m_call_text), m_start_prefix);
         return go_home();
      case Step::submitted:
         if (config_history_ptr == m_history_before + 1) {
            m_step = Step::idle;
            answer(describe(Result(), false));
            break;
         }
         // Either the call was executed and failed, or Sd wants more input.
         return reject(call_failed() ? failure(SQ_ILLEGAL_CALL, error_text())
                       : failure(SQ_INCOMPLETE_CALL));
      case Step::cleaning_up:
         m_step = Step::idle;
         answer(describe(m_outcome, false));
         break;
      case Step::undoing:
         if (config_history_ptr <= 1) {
            m_outcome = Result();
            return go_home();
         }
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
            m_first_call = false;
            return submit_call();
         case Op::undo:
            m_step = Step::undoing;
            return command(command_undo);
         case Op::reset:
            m_outcome = Result();
            return go_home();
         case Op::complete: {
            Result result;
            result.candidates = completions(sd_wordings_of(request.text), "");
            answer(describe(std::move(result), false));
            break;
         }
         default:
            answer(describe(Result(), false));
         }
      }
   }

private:
   enum class Step {
      idle,
      starting,            // A start was chosen; the call text is still to be submitted.
      completing_at_home,  // A start was chosen only to look up completions.
      submitted,           // Sd is executing a call.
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
      m_outcome = std::move(outcome);
      if (m_first_call) return go_home();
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
      return matcher.match_user_input(menu, list, false, false);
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

   // Lists the completions of the first wording that has any.
   std::vector<std::string> completions(const std::vector<std::string> &wordings,
                                        const std::string &prefix)
   {
      m_candidates.clear();
      for (const std::string &wording : wordings) {
         m_listing = true;
         gg77->matcher_p->m_showing_has_stopped = false;
         match(wording, static_cast<int>(parse_state.call_list_to_use), true);
         m_listing = false;
         if (!m_candidates.empty()) break;
      }
      for (std::string &candidate : m_candidates) candidate.insert(0, prefix);
      return m_candidates;
   }

   uims_reply_thing submit_call()
   {
      m_history_before = config_history_ptr;

      const int here = static_cast<int>(parse_state.call_list_to_use);
      std::vector<std::string> wordings;
      if (!m_call_text.empty()) wordings = sd_wordings_of(m_call_text);

      // Sd's menu for this formation omits calls that cannot work. Trying those
      // anyway yields a proper explanation instead of "unknown call".
      const bool known = std::any_of(wordings.begin(), wordings.end(), [&](const std::string &wording) {
         return match_exactly(wording, here) ||
            match_exactly(wording, static_cast<int>(call_list_any));
      });
      if (!known) {
         Result outcome = failure(SQ_UNKNOWN_CALL);
         outcome.candidates = completions(wordings, m_start_prefix);
         if (!outcome.candidates.empty()) outcome.status = SQ_INCOMPLETE_CALL;
         return reject(std::move(outcome));
      }

      m_step = Step::submitted;
      m_lines.clear();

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

   Result describe(Result result, bool squared_set)
   {
      const setup *state;
      if (squared_set) {
         state = configuration::startinfolist[start_select_as_they_are].the_setup_p;
         result.formation = "squared set";
      }
      else {
         state = &configuration::current_config().state;
         result.call_count = config_history_ptr - 1;
         if (parse_state.call_list_to_use > call_list_any)
            result.formation = menu_names[parse_state.call_list_to_use];
         read_last_call(result);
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
   void read_last_call(Result &result)
   {
      std::string *target = &result.last_call;
      for (const std::string &line : captured([] {
              gg77->write_history_line(config_history_ptr, false, false, file_write_no); })) {
         static const std::string warning = "  Warning:  ";
         std::string text = line;
         if (starts_with(line, warning.c_str())) {
            result.warnings.emplace_back();
            target = &result.warnings.back();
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
   std::string m_call_text;
   std::string m_start_prefix;          // "heads " or "sides " if removed from m_call_text.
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

}
