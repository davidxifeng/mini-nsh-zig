#ifndef MINI_NSH_NATIVE_H
#define MINI_NSH_NATIVE_H
// In-process ABI for explicitly trusted extensions. A call and its arguments
// are borrowed for that call only. All JS operations run on the engine thread.
// No Rust layouts or VM symbols cross the dynamic library boundary.
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include "quickjs.h"
typedef struct MiniPlugin MiniPlugin;
typedef struct MiniSet MiniSet;
typedef struct MiniCall MiniCall;
// v6. Delivered on the engine thread while the module context is alive.
// The token belongs to the module. Context destruction drops pending replies.
typedef void (*MiniAnswer)(void *context, uint32_t token, int32_t status, const uint8_t*, size_t);
typedef struct {
    uint8_t appearance; // 0 light, 1 dark, 2 system
    bool system_dark;
    char locale[16]; // NSH Locale, NUL terminated. Empty restores the system tag.
} MiniEnvironment;
typedef JSValue (*MiniClosure)(void*, const MiniCall*);

typedef struct {
    const char *name;
    uint32_t kind; // 0 method, 1 static, 2 getter, 3 setter, 4 constructor, 5 module getter, 6 constant
    uint32_t arity;
    uint32_t mode; // 0 sync, 1 task, v5 adds 2 void op and 3 promise op
    const void *data;
} MiniMember;

typedef struct {
    const char *name;
    uint32_t kind; // 0 module, 1 class, 2 flat module, 3 flat + default
    size_t count;
    const MiniMember *members;
} MiniExport;

// Kinds 0..8 match undefined, null, bool, number, string, array, function,
// object, other. 9 marks an exception. make also accepts 10 bytes, 11 Date,
// 12 parsed JSON. set, array and wrap consume the supplied values.
typedef struct {
    uint32_t (*kind)(JSContext*, JSValue);
    double (*number)(JSContext*, JSValue);
    const char* (*string)(JSContext*, size_t*, JSValue);
    void (*free_string)(JSContext*, const char*);
    const uint8_t* (*bytes)(JSContext*, size_t*, JSValue);
    int64_t (*len)(JSContext*, JSValue);
    JSValue (*index)(JSContext*, JSValue, uint32_t);
    JSValue (*field)(JSContext*, JSValue, const char*, size_t);
    JSValue (*keys)(JSContext*, JSValue);
    JSValue (*stringify)(JSContext*, JSValue);
    void (*free)(JSContext*, JSValue);
    JSValue (*make)(JSContext*, uint32_t, double, const void*, size_t);
    int (*set)(JSContext*, JSValue, const char*, size_t, JSValue);
    void* (*instance)(MiniSet*, JSValue);
    JSValue (*wrap)(MiniSet*, const char*, size_t, void*);
    JSValue (*fail)(JSContext*, uint32_t, const char*, size_t);
    // v3. Retained values are invalidated before the VM is destroyed.
    // A borrowed call holds the retained value in self, until release.
    void* (*hold)(MiniSet*, JSValue);
    const MiniCall* (*borrow)(void*);
    void (*release)(void*);
    JSValue (*dup)(JSContext*, JSValue);
    JSValue (*function)(MiniSet*, void*, MiniClosure, void (*drop)(void*));
    int (*cleanup)(JSContext*, JSValue);
    int (*enqueue)(JSContext*, JSValue);
    JSValue (*call)(JSContext*, JSValue, JSValue, int, JSValue*);
    JSValue (*exception)(JSContext*);
    int (*is_promise)(JSValue);
    JSValue (*then)(JSContext*, JSValue, JSValue, JSValue);
    int (*background)(MiniSet*, void*);
    // v5. On success the mount owns the task, including on reload failure.
    bool (*main_task)(JSContext*, void*, void (*finish)(void*, bool));
    // Native module actions use the same desktop permissions as JS.
    bool (*action)(JSContext*, uint32_t, const uint8_t*, size_t, const uint8_t*, size_t);
    // Same operation codes as action, with 5 for an alert and 6 to cancel it by token.
    bool (*request)(MiniSet*, uint32_t, const uint8_t*, size_t, const uint8_t*, size_t, uint32_t, MiniAnswer);
    // v7. Write changes (bit 0 appearance, bit 1 locale), then read the current settings.
    void (*environment)(JSContext*, uint32_t changes, MiniEnvironment*);
} MiniApi;

struct MiniCall {
    const MiniApi *api;
    JSContext *ctx;
    MiniSet *set;
    JSValue self;
    const JSValue *args;
    size_t argc;
    void *context; // v2, per module and VM
};

typedef void (*MiniWake)(void*, uint64_t);
typedef bool (*MiniReadRoot)(void*, bool host, const uint8_t*, size_t);
struct MiniPlugin {
    uint32_t abi;
    const char *specifier;
    const char *declarations; // TypeScript exports, without an ambient module wrapper
    size_t count;
    const MiniExport *exports;
    JSValue (*invoke)(const MiniCall*, const void*, void**);
    void (*drop_instance)(void*);
    // A pending call owns a task until drop_task. On returning from drop_task
    // the plugin may never call the supplied wake callback again.
    int (*poll)(const MiniCall*, void*, MiniWake, void*, uint64_t, JSValue*);
    void (*drop_task)(void*);
    // v2. The data directory is borrowed for open_context only.
    void* (*open_context)(const char*);
    void (*close_context)(void*);
    // v3. Visit only callbacks exclusively owned by this JS wrapper.
    void (*trace_instance)(void*, void (*visit)(void*, void*), void*);
    // v4. Borrowed absolute paths, delivered before the first native call.
    MiniReadRoot read_root;
};
typedef const MiniPlugin* (*MiniLoad)(void);
#endif
