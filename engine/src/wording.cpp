// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#include "wording.h"

#include <algorithm>
#include <regex>

namespace {

struct Rule {
   std::regex pattern;
   const char *replacement;
};

std::string apply(const std::vector<Rule> &rules, std::string text)
{
   for (const Rule &rule : rules) text = std::regex_replace(text, rule.pattern, rule.replacement);
   return text;
}

// Applied from top to bottom. Later rules rely on earlier ones, in particular
// on numbers being digits.
const std::vector<Rule> &synonyms()
{
   static const std::vector<Rule> rules = [] {
      static const std::pair<const char *, const char *> table[] = {
         // Punctuation. Sd does not miss the commas in its own call names.
         {" ?& ?", " and "},
         {",", " "},
         {"[.!?]+$", ""},
         {" +", " "},
         {"^ | $", ""},

         // Numbers
         {"\\bone\\b", "1"},
         {"\\btwo\\b", "2"},
         {"\\bthree\\b", "3"},
         {"\\bfour\\b", "4"},
         {"\\bfive\\b", "5"},
         {"\\bsix\\b", "6"},
         {"\\bseven\\b", "7"},
         {"\\beight\\b", "8"},
         {"\\b8 chain\\b", "eight chain"},
         {"\\b3[- ]quarters?\\b", "3/4"},
         {"\\b(?:a|1) quarter\\b", "1/4"},
         {"\\b(\\d) and (?:a |1 )?(?:half|1/2)(?= |$)", "$1-1/2"},
         {"\\b(\\d) (?:a half|1/2)(?= |$)", "$1-1/2"},
         {"\\b(?:a|1) half\\b", "1/2"},

         // Spelling
         {"\\bthrough\\b", "thru"},
         {"\\bcentres\\b", "centers"},
         {"\\bflutterwheel\\b", "flutter wheel"},
         {"\\bdo ?s[ai] ?do\\b", "do-sa-do"},

         // Dancers
         {"\\b2 ladies chain\\b", "ladies chain"},
         {"^4 ladies chain\\b", "all 4 ladies chain"},
         {"\\b(?:all )?(?:the |4 )?ladies\\b(?! chain)", "girls"},
         {"\\bmen\\b", "boys"},
         {"^all (?:the )?(boys|girls)\\b", "$1"},
         {"^(boys|girls|centers|ends) only\\b", "$1"},
         {"^(?:everybody|everyone|each side|all(?! [48]\\b)) ", ""},
         {"\\bdo an? ", ""},

         // Calls
         {"\\ball 8 circulate\\b", "circulate"},
         {"\\bsingle file circulate\\b", "column circulate"},
         {"\\bsingle hinge\\b", "hinge"},
         {"\\b(?:half|1/2) way\\b", "halfway"},
         {"\\bcome into the middle\\b", "come in to the middle"},
         {"\\b(?:do )?(?:the |your )?center(?:s|'s|s')? part (?:of |in )?(?:the |a )?load the boat$",
          "do the centers part of load the boat"},
         // Without saying who, because heads or sides are already in the center.
         {"^do your part (?:of |in |on )?(?:the |a )?load the boat$", "do the centers part of load the boat"},
         {"\\b(?:step to an ocean wave|do-sa-do to (?:a|an ocean) wave)\\b", "step to a wave"},
         {"^(.*\\brun) (?:left|right)$", "$1"},   // The engine checks the direction.
         {"\\bcast (?:right|left) (3/4|1/2|1/4)$", "cast off $1"},   // Also checked.
         {"\\bvery center (?:boys|girls)\\b", "very centers"},   // Also checked.
         {"^ends face$", "ends face in"},
         {"\\bcircle 4 (\\S+/\\S+)$", "circle 4 left $1"},
         // Hand in hand or not, everyone ends up in the same place.
         {"^(.* )?(?:right |left )?pull by$", "$1pass thru"},
         {"^(?:forward and back|change hands)$", "nothing"},
         // What is left when the next call is not one of Sd's, such as "allemande left".
         {"\\bsquare thru (?:but )?on (?:the )?(?:4th|fourth|4)(?: hand)?$", "square thru 3"},
         {"\\bsquare thru (?:but )?on (?:the )?(?:3rd|third|3)(?: hand)?$", "square thru 2"},
         {"\\broll ?away(?: with a (?:half|1/2) sashay)?$", "roll away"},
         {"\\b(?:half|1/2) square thru$", "square thru 2"},
         {"\\b3/4 square thru$", "square thru 3"},
         {"\\bsquare thru 3/4$", "square thru 3"},
         {"\\b(1/4|1/2|half|3/4) tag the line$", "$1 tag"},
         // Below C1, everyone adjusts to a box or a column after folding.
         {" fold$", " fold (and adjust)"},
         {"^(?:centers )?split (?:the )?(?:2|outsides?(?: 2)?)(?: separate)? around 1 to (?:a )?line$",
          "split the outsides around 1 to a line"},
         {"^first (?:couple )?(?:go )?(left|right) next (?:couple )?(?:go )?(left|right)$",
          "first couple go $1 next go $2"},
         {"^(first couple go (left|right) next go \\2)$", "$1 keep walking"},
      };
      std::vector<Rule> compiled;
      for (const auto &entry : table) compiled.push_back({std::regex(entry.first), entry.second});
      return compiled;
   }();
   return rules;
}

// Callers say how often after the call. Sd takes that as part of the name only
// for circulates, but in front of any call.
const std::vector<Rule> &repetition_first()
{
   static const std::vector<Rule> rules = {
      {std::regex("^(.+) (?:twice|double|2 times|2 places)$"), "twice $1"},
      {std::regex("^(.+) (\\d) (?:times|places)$"), "$2 times $1"},
      {std::regex("^(.+) (\\d-1/2)(?: times| places)?$"), "$2 $1"},
   };
   return rules;
}

}  // namespace

std::vector<std::string> sd_wordings(const std::string &text)
{
   std::vector<std::string> wordings;
   const auto add = [&](const std::string &wording) {
      if (std::find(wordings.begin(), wordings.end(), wording) == wordings.end())
         wordings.push_back(wording);
   };
   const std::string translated = apply(synonyms(), text);
   add(translated);
   add(apply(repetition_first(), translated));
   // A square thru is a full one unless the caller says otherwise. The number is
   // only added here so that completions still offer the others.
   static const std::regex full("^(?!.*split square thru$)(?:.* )?square thru$");
   if (std::regex_match(translated, full)) add(translated + " 4");
   add(text);
   return wordings;
}
