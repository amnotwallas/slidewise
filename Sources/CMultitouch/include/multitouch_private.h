// Data layouts used by the private MultitouchSupport framework.
//
// These are not documented by Apple. They were checked on macOS 27.0 with the
// built-in trackpad of a MacBook Air (M4); see docs/FEASIBILITY.md. The app
// resolves every function at runtime and validates each frame before using it.
#ifndef MULTITOUCH_PRIVATE_H
#define MULTITOUCH_PRIVATE_H

#include <stdint.h>

typedef struct {
    float x, y;
} MTPoint;

typedef struct {
    MTPoint position, velocity;
} MTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;
    int32_t state;
    int32_t fingerID;
    int32_t handID;
    MTVector normalized; // Origin at the bottom left.
    float size;
    float pressure;
    float angle;
    float majorAxis; // Millimeters.
    float minorAxis;
    MTVector absolute;
    int32_t reserved[2];
    float density;
} MTContact;

_Static_assert(sizeof(MTContact) == 96, "unexpected contact layout");

enum {
    MTContactStateMakeTouch = 3,
    MTContactStateTouching = 4,
    MTContactStateMax = 7,
};

typedef void *MTDeviceRef;
typedef int (*MTFrameCallback)(MTDeviceRef device, const MTContact *contacts, int count,
                               double timestamp, int frame, void *context);

#endif
