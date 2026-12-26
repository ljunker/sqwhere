/* sqwhere engine: a small C interface around Sd, the square dance checker.
 *
 * Copyright (C) 2026 Lars Junker
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Send a call as text, get back the positions of all eight dancers or the
 * reason why the call does not work. Every request is atomic: if it fails,
 * the square stays exactly where it was.
 *
 * Sd keeps its state in global variables. Therefore a process can create one
 * engine in its lifetime; a second sq_engine_create() fails.
 *
 * All functions block until Sd has answered and may be used from any thread.
 */
#ifndef SQWHERE_ENGINE_H
#define SQWHERE_ENGINE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct sq_engine sq_engine;

typedef enum { SQ_LEVEL_MAINSTREAM, SQ_LEVEL_PLUS } sq_level;

typedef enum { SQ_BOY, SQ_GIRL } sq_role;

typedef enum {
   SQ_OK,              /* Done. The result describes the new formation. */
   SQ_UNKNOWN_CALL,    /* Sd does not know this text at the current level. */
   SQ_INCOMPLETE_CALL, /* A valid beginning, but something is missing. See candidates. */
   SQ_ILLEGAL_CALL,    /* Known call, but not possible from here. See message. */
   SQ_NOTHING_TO_UNDO, /* The dancers are already in the squared set. */
   SQ_ENGINE_FAILED    /* Sd gave up; the engine is unusable. See message. */
} sq_status;

/* Seen from above. The caller stands at the bottom edge (negative y).
 * One unit is the distance between two dancers standing side by side. */
typedef struct {
   int couple;    /* 1 to 4 */
   sq_role role;
   double x;      /* positive to the right */
   double y;      /* positive away from the caller */
   double facing; /* degrees clockwise; 0 faces away from the caller */
} sq_dancer;

/* Owned by the engine and valid until the next call to it. Strings are UTF-8
 * and never NULL. After a failure, the dancers are those of the unchanged
 * formation. */
typedef struct {
   sq_status status;
   const char *message;             /* Sd's explanation, empty on success */

   int dancer_count;                /* 8, or 0 if Sd has no coordinates */
   sq_dancer dancers[8];            /* always ordered 1B 1G 2B 2G 3B 3G 4B 4G */

   int call_count;                  /* calls since the squared set */
   const char *last_call;           /* the latest call in Sd's own wording */
   const char *formation;           /* e.g. "waves"; empty if Sd has no name */
   const char *getout;              /* e.g. "left allemande  (at home)"; empty if unresolved */

   int warning_count;               /* warnings about the latest call */
   const char *const *warnings;

   int candidate_count;             /* completions, for SQ_INCOMPLETE_CALL and sq_engine_complete;
                                       the calls, for sq_engine_split */
   const char *const *candidates;
} sq_result;

/* calls_path points to the compiled call database (sd_calls.dat).
 * Returns NULL on failure and copies the reason to error, if given. */
sq_engine *sq_engine_create(const char *calls_path, sq_level level,
                            char *error, int error_size);
void sq_engine_destroy(sq_engine *engine);

/* The current state, without changing anything. */
const sq_result *sq_engine_state(sq_engine *engine);

/* Executes one complete call, e.g. "swing thru". From the squared set, a call
 * beginning with "heads" or "sides" makes those couples active.
 *
 * "Left allemande", "right and left grand" and "promenade home" are accepted
 * where they resolve the square. They count as calls and lead to the squared
 * set. The next call begins a new sequence, so call_count is 1 after it. */
const sq_result *sq_engine_call(sq_engine *engine, const char *text);

/* Takes back the latest call. */
const sq_result *sq_engine_undo(sq_engine *engine);

/* Back to the squared set. */
const sq_result *sq_engine_reset(sq_engine *engine);

/* Lists calls in the current formation that begin with prefix (at most 50).
 * Being listed does not guarantee that the call is legal. */
const sq_result *sq_engine_complete(sq_engine *engine, const char *prefix);

/* Finds the calls in a text such as "recycle, sweep 1/4, boys run", with or
 * without commas. Dances nothing. On success, the candidates are the calls,
 * ready for sq_engine_call one after the other. Whether they are legal only
 * shows then. Otherwise, the message is the part that is not understood, and
 * the candidates are completions of the whole text, if there are any. */
const sq_result *sq_engine_split(sq_engine *engine, const char *text);

#ifdef __cplusplus
}
#endif

#endif
