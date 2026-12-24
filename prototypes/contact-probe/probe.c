// Feasibility probe for the private MultitouchSupport framework.
//
// Prints device information and contact frames from the built-in trackpad.
// Everything is resolved at runtime, so a missing symbol is reported instead
// of crashing. Nothing here intercepts or modifies input.
//
// Build: clang -O2 -Wall -framework CoreFoundation probe.c -o probe
// Usage: ./probe [seconds]
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position, velocity; } MTVector;
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t path_index;
    int32_t state;
    int32_t finger_id;
    int32_t hand_id;
    MTVector normalized;
    float z_total;
    float pressure;
    float angle, major_axis, minor_axis;
    MTVector absolute;
    int32_t unknown[2];
    float z_density;
} MTTouch;

typedef void *MTDeviceRef;
typedef int (*FrameCallback)(MTDeviceRef, MTTouch *, int, double, int, void *);

static long frames, contacts_seen;
static int max_contacts;
static float min_x = 9, max_x = -9, min_y = 9, max_y = -9;
static int states[16];
static double last_ts, min_dt = 9;

static int on_frame(MTDeviceRef dev, MTTouch *t, int n, double ts, int frame, void *ref) {
    frames++;
    if (last_ts > 0 && ts - last_ts > 0 && ts - last_ts < min_dt) min_dt = ts - last_ts;
    last_ts = ts;
    if (n > max_contacts) max_contacts = n;
    for (int i = 0; i < n; i++) {
        contacts_seen++;
        float x = t[i].normalized.position.x, y = t[i].normalized.position.y;
        if (x < min_x) min_x = x;
        if (x > max_x) max_x = x;
        if (y < min_y) min_y = y;
        if (y > max_y) max_y = y;
        if (t[i].state >= 0 && t[i].state < 16) states[t[i].state]++;
        if (frames <= 5 || frames % 25 == 0)
            printf("f=%d t=%.4f id=%d state=%d x=%.3f y=%.3f size=%.2f major=%.1f minor=%.1f\n",
                   frame, ts, t[i].path_index, t[i].state, x, y, t[i].z_total,
                   t[i].major_axis, t[i].minor_axis);
    }
    fflush(stdout);
    return 0;
}

#define LOAD(name) void *name = dlsym(lib, #name); printf("%-46s %s\n", #name, name ? "ok" : "MISSING")

int main(int argc, char **argv) {
    double seconds = argc > 1 ? atof(argv[1]) : 10;
    void *lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    if (!lib) { printf("dlopen failed: %s\n", dlerror()); return 1; }
    LOAD(MTDeviceCreateList);
    LOAD(MTDeviceIsBuiltIn);
    LOAD(MTDeviceIsRunning);
    LOAD(MTDeviceGetFamilyID);
    LOAD(MTDeviceGetSensorSurfaceDimensions);
    LOAD(MTRegisterContactFrameCallbackWithRefcon);
    LOAD(MTUnregisterContactFrameCallback);
    LOAD(MTDeviceStart);
    LOAD(MTDeviceStop);
    if (!MTDeviceCreateList || !MTRegisterContactFrameCallbackWithRefcon || !MTDeviceStart || !MTDeviceStop) return 1;

    CFArrayRef list = ((CFArrayRef(*)(void))MTDeviceCreateList)();
    long count = list ? CFArrayGetCount(list) : 0;
    printf("sizeof(MTTouch)=%zu devices=%ld\n", sizeof(MTTouch), count);
    for (long i = 0; i < count; i++) {
        MTDeviceRef dev = (void *)CFArrayGetValueAtIndex(list, i);
        int fam = 0, w = 0, h = 0;
        if (MTDeviceGetFamilyID) ((int (*)(MTDeviceRef, int *))MTDeviceGetFamilyID)(dev, &fam);
        if (MTDeviceGetSensorSurfaceDimensions)
            ((int (*)(MTDeviceRef, int *, int *))MTDeviceGetSensorSurfaceDimensions)(dev, &w, &h);
        printf("device %ld builtin=%d family=%d surface=%dx%d (1/100 mm)\n", i,
               MTDeviceIsBuiltIn ? ((bool (*)(MTDeviceRef))MTDeviceIsBuiltIn)(dev) : -1, fam, w, h);
        ((void (*)(MTDeviceRef, FrameCallback, void *))MTRegisterContactFrameCallbackWithRefcon)(dev, on_frame, NULL);
        int rc = ((int (*)(MTDeviceRef, int))MTDeviceStart)(dev, 0);
        printf("start rc=%d running=%d\n", rc,
               MTDeviceIsRunning ? ((bool (*)(MTDeviceRef))MTDeviceIsRunning)(dev) : -1);
    }
    fflush(stdout);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
    for (long i = 0; i < count; i++) {
        MTDeviceRef dev = (void *)CFArrayGetValueAtIndex(list, i);
        if (MTUnregisterContactFrameCallback)
            ((void (*)(MTDeviceRef, FrameCallback))MTUnregisterContactFrameCallback)(dev, on_frame);
        ((int (*)(MTDeviceRef))MTDeviceStop)(dev);
    }
    printf("SUMMARY frames=%ld contacts=%ld max_simultaneous=%d x=[%.3f,%.3f] y=[%.3f,%.3f] min_dt=%.4f\nstates:",
           frames, contacts_seen, max_contacts, min_x, max_x, min_y, max_y, min_dt);
    for (int i = 0; i < 16; i++) if (states[i]) printf(" %d:%d", i, states[i]);
    printf("\n");
    return 0;
}
