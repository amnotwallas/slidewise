// C interface between the Swift host and the Rust gesture engine.
// Mirrors `engine/src/ffi.rs`; keep both files in sync.
//
// An engine is not thread safe: serialize every call. Times are seconds from
// any monotonic clock, as long as the same clock is always used.
#ifndef SLIDEWISE_ENGINE_H
#define SLIDEWISE_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define SW_MAX_EVENTS 4

typedef struct SWEngine SWEngine;

typedef struct {
    uint32_t id;
    float x, y, width, height; // Normalized, origin at the top left.
    float step;
    uint32_t modifiers;
    uint8_t gesture;
    uint8_t fingers;
} SWZone;

typedef struct {
    int32_t id;
    float x, y;
    float size_mm;
} SWContact;

typedef struct {
    uint8_t kind; // 0 slide began, 1 slide stepped, 2 slide ended, 3 triggered.
    uint32_t zone;
    int32_t steps;
} SWEvent;

typedef struct {
    SWEvent events[SW_MAX_EVENTS];
    uint32_t event_count;
    bool armed;
    bool capturing;
    bool failed;
    double deadline; // Zero when no tick is needed.
} SWOutput;

typedef struct {
    uint8_t decision; // 0 pass, 1 swallow, 2 trigger.
    uint32_t zone;
    SWOutput output;
} SWButtonResult;

typedef struct {
    uint8_t kind;
    uint32_t zone;
    uint32_t other;
    bool has_other;
} SWIssue;

SWEngine *sw_engine_new(float width_mm, float height_mm);
void sw_engine_free(SWEngine *engine);
SWOutput sw_engine_set_zones(SWEngine *engine, const SWZone *zones, size_t count);
SWOutput sw_engine_frame(SWEngine *engine, double time, const SWContact *contacts, size_t count,
                         uint32_t modifiers, bool suppressed);
SWOutput sw_engine_tick(SWEngine *engine, double time);
SWOutput sw_engine_reset(SWEngine *engine);
SWButtonResult sw_engine_button_down(SWEngine *engine, double time, uint32_t modifiers);
size_t sw_validate(const SWZone *zones, size_t count, uint32_t native_gestures, float width_mm,
                   float height_mm, SWIssue *issues, size_t capacity);
/// The room a gesture has where its zone is: 0 fits, 1 narrow, 2 only down or
/// right, 3 only up or left, 4 none. `travel_mm` receives what it needs.
uint8_t sw_room(const SWZone *zone, float width_mm, float height_mm, float *travel_mm);

#endif
