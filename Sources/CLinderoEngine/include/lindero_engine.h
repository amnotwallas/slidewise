// C interface between the Swift host and the Rust gesture engine.
// Mirrors `engine/src/ffi.rs`; keep both files in sync.
//
// An engine is not thread safe: serialize every call. Times are seconds from
// any monotonic clock, as long as the same clock is always used.
#ifndef LINDERO_ENGINE_H
#define LINDERO_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define LN_MAX_EVENTS 4

typedef struct LNEngine LNEngine;

typedef struct {
    uint32_t id;
    float x, y, width, height; // Normalized, origin at the top left.
    float step;
    uint32_t modifiers;
    uint8_t gesture;
    uint8_t fingers;
} LNZone;

typedef struct {
    int32_t id;
    float x, y;
    float size_mm;
} LNContact;

typedef struct {
    uint8_t kind; // 0 slide began, 1 slide stepped, 2 slide ended, 3 triggered.
    uint32_t zone;
    int32_t steps;
} LNEvent;

typedef struct {
    LNEvent events[LN_MAX_EVENTS];
    uint32_t event_count;
    bool armed;
    bool capturing;
    bool failed;
    double deadline; // Zero when no tick is needed.
} LNOutput;

typedef struct {
    uint8_t decision; // 0 pass, 1 swallow, 2 trigger.
    uint32_t zone;
    LNOutput output;
} LNButtonResult;

typedef struct {
    uint8_t kind;
    uint32_t zone;
    uint32_t other;
    bool has_other;
} LNIssue;

LNEngine *ln_engine_new(float width_mm, float height_mm);
void ln_engine_free(LNEngine *engine);
LNOutput ln_engine_set_zones(LNEngine *engine, const LNZone *zones, size_t count);
LNOutput ln_engine_frame(LNEngine *engine, double time, const LNContact *contacts, size_t count,
                         uint32_t modifiers, bool suppressed);
LNOutput ln_engine_tick(LNEngine *engine, double time);
LNOutput ln_engine_reset(LNEngine *engine);
LNButtonResult ln_engine_button_down(LNEngine *engine, double time, uint32_t modifiers);
size_t ln_validate(const LNZone *zones, size_t count, uint32_t native_gestures, float width_mm,
                   float height_mm, LNIssue *issues, size_t capacity);

#endif
