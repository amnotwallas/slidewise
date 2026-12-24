// C interface between the Swift host and the Rust gesture engine.
// Mirrors `engine/src/ffi.rs`; keep both files in sync.
//
// An engine is not thread safe: serialize every call. Times are seconds from
// any monotonic clock, as long as the same clock is always used.
#ifndef PADKEYS_ENGINE_H
#define PADKEYS_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define PK_MAX_EVENTS 4

typedef struct PKEngine PKEngine;

typedef struct {
    uint32_t id;
    float x, y, width, height; // Normalized, origin at the top left.
    float step;
    uint32_t modifiers;
    uint8_t gesture;
    uint8_t fingers;
} PKZone;

typedef struct {
    int32_t id;
    float x, y;
    float size_mm;
} PKContact;

typedef struct {
    uint8_t kind; // 0 slide began, 1 slide stepped, 2 slide ended, 3 triggered.
    uint32_t zone;
    int32_t steps;
} PKEvent;

typedef struct {
    PKEvent events[PK_MAX_EVENTS];
    uint32_t event_count;
    bool armed;
    bool capturing;
    bool failed;
    double deadline; // Zero when no tick is needed.
} PKOutput;

typedef struct {
    uint8_t decision; // 0 pass, 1 swallow, 2 trigger.
    uint32_t zone;
    PKOutput output;
} PKButtonResult;

typedef struct {
    uint8_t kind;
    uint32_t zone;
    uint32_t other;
    bool has_other;
} PKIssue;

PKEngine *pk_engine_new(float width_mm, float height_mm);
void pk_engine_free(PKEngine *engine);
PKOutput pk_engine_set_zones(PKEngine *engine, const PKZone *zones, size_t count);
PKOutput pk_engine_frame(PKEngine *engine, double time, const PKContact *contacts, size_t count,
                         uint32_t modifiers, bool suppressed);
PKOutput pk_engine_tick(PKEngine *engine, double time);
PKOutput pk_engine_reset(PKEngine *engine);
PKButtonResult pk_engine_button_down(PKEngine *engine, double time, uint32_t modifiers);
size_t pk_validate(const PKZone *zones, size_t count, uint32_t native_gestures, float width_mm,
                   float height_mm, PKIssue *issues, size_t capacity);

#endif
