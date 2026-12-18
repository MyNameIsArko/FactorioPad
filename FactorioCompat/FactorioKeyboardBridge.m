#import "FactorioKeyboardBridge.h"

#import <dlfcn.h>
#import <stdint.h>
#import <string.h>


// ============================================================
// Minimal SDL2 ABI
// ============================================================

typedef uint8_t  FPUint8;
typedef uint16_t FPUint16;
typedef uint32_t FPUint32;
typedef int32_t  FPSint32;


enum {
    FP_SDL_KEYDOWN   = 0x300,
    FP_SDL_KEYUP     = 0x301,
    FP_SDL_TEXTINPUT = 0x303,

    FP_SDL_RELEASED = 0,
    FP_SDL_PRESSED  = 1,

    FP_SDL_SCANCODE_RETURN    = 40,
    FP_SDL_SCANCODE_ESCAPE    = 41,
    FP_SDL_SCANCODE_BACKSPACE = 42,
    FP_SDL_SCANCODE_TAB       = 43,
    FP_SDL_SCANCODE_F1        = 58,
    FP_SDLK_SCANCODE_MASK     = 1 << 30,

    FP_SDL_MOUSEMOTION     = 0x400,
    FP_SDL_MOUSEBUTTONDOWN = 0x401,
    FP_SDL_MOUSEBUTTONUP   = 0x402,
    FP_SDL_MOUSEWHEEL      = 0x403,

    FP_SDL_BUTTON_LEFT  = 1,
    FP_SDL_BUTTON_RIGHT = 3,

    FP_KMOD_LSHIFT = 0x0001,
    FP_KMOD_LCTRL  = 0x0040
};

enum {
    FP_SDL_SCANCODE_A = 4,

    FP_KMOD_LGUI = 0x0400
};

typedef struct {
    FPSint32 scancode;
    FPSint32 sym;
    FPUint16 mod;
    FPUint16 padding;
    FPUint32 unused;
} FPSDLKeysym;


typedef struct {
    FPUint32 type;
    FPUint32 timestamp;
    FPUint32 windowID;

    FPUint8 state;
    FPUint8 repeat;
    FPUint8 padding2;
    FPUint8 padding3;

    FPSDLKeysym keysym;
} FPSDLKeyboardEvent;


typedef struct {
    FPUint32 type;
    FPUint32 timestamp;
    FPUint32 windowID;

    char text[32];
} FPSDLTextInputEvent;

typedef struct {
    FPUint32 type;
    FPUint32 timestamp;
    FPUint32 windowID;
    FPUint32 which;
    FPUint32 state;

    FPSint32 x;
    FPSint32 y;
    FPSint32 xrel;
    FPSint32 yrel;
} FPSDLMouseMotionEvent;


typedef struct {
    FPUint32 type;
    FPUint32 timestamp;
    FPUint32 windowID;
    FPUint32 which;

    FPUint8 button;
    FPUint8 state;
    FPUint8 clicks;
    FPUint8 padding1;

    FPSint32 x;
    FPSint32 y;
} FPSDLMouseButtonEvent;


typedef struct {
    FPUint32 type;
    FPUint32 timestamp;
    FPUint32 windowID;
    FPUint32 which;

    FPSint32 x;
    FPSint32 y;

    FPUint32 direction;

    float preciseX;
    float preciseY;

    FPSint32 mouseX;
    FPSint32 mouseY;
} FPSDLMouseWheelEvent;

typedef union {
    FPUint32 type;

    FPSDLKeyboardEvent key;
    FPSDLTextInputEvent text;

    FPSDLMouseMotionEvent motion;
    FPSDLMouseButtonEvent button;
    FPSDLMouseWheelEvent wheel;

    FPUint8 padding[56];
} FPSDLEvent;

typedef int (*FPSDLSendKeyboardKeyFn)(
    FPUint8 state,
    FPSint32 scancode
);

typedef void (*FPSDLSetModStateFn)(
    FPUint16 modstate
);

// ============================================================
// SDL functions from FactorioGuest
// ============================================================

typedef int (*FPSDLPushEventFn)(
    FPSDLEvent *event
);

typedef void *(*FPSDLGetKeyboardFocusFn)(void);

typedef FPUint32 (*FPSDLGetWindowIDFn)(
    void *window
);

typedef FPUint32 (*FPSDLGetTicksFn)(void);
typedef int (*FPSDLShowCursorFn)(int toggle);
static FPSDLShowCursorFn gShowCursor = NULL;
static bool (*gCursorVisible3)(void);


static FPSDLPushEventFn
    gPushEvent = NULL;

static FPSDLGetKeyboardFocusFn
    gGetKeyboardFocus = NULL;

static FPSDLGetWindowIDFn
    gGetWindowID = NULL;

static FPSDLGetTicksFn
    gGetTicks = NULL;

static FPSDLSendKeyboardKeyFn
    gSendKeyboardKey = NULL;

static FPSDLSetModStateFn
    gSetModState = NULL;

static bool (*gSendKeyboardKey3)(uint64_t timestamp, uint32_t keyboardID, int rawcode, int32_t scancode, bool down);
static void (*gSendKeyboardText3)(const char *text);
static void (*gSendMouseMotion3)(uint64_t timestamp, void *window, uint32_t mouseID, bool relative, float x, float y);
static void (*gSendMouseButton3)(uint64_t timestamp, void *window, uint32_t mouseID, uint8_t button, bool down);
static void (*gSendMouseWheel3)(uint64_t timestamp, void *window, uint32_t mouseID, float x, float y, int direction);

static void (*gSetKeyboardFocus)(void *window);
static void *(*gGetWindowFromID)(uint32_t windowID);
static void (*gLockJoysticks)(void);
static void (*gUnlockJoysticks)(void);
static int (*gNumJoysticks)(void);
static int32_t (*gJoystickGetDeviceInstanceID)(int index);
static void *(*gJoystickFromInstanceID)(int32_t instanceID);
static void (*gRecenterJoystick)(void *joystick);
static int (*gSetHintWithPriority)(const char *name, const char *value, int priority);
static bool (*gSetKeyboardFocus3)(void *window);
static uint32_t *(*gGetJoysticks3)(int *count);
static void *(*gGetJoystickFromID3)(uint32_t instanceID);
static void (*gFree3)(void *memory);
static bool (*gSetHintWithPriority3)(const char *name, const char *value, int priority);
static uint32_t gSuspendedWindowID;

static FPUint16
    gSyntheticModifiers = 0;

static FPUint16
    gPhysicalModifiers = 0;

static FPUint16 gTouchModifiers = 0;

static FPUint32
    gSyntheticMouseButtons = 0;

static FPUint32 gTouchMouseButtons = 0;

enum { FP_KEY_SYNTHETIC = 1, FP_KEY_PHYSICAL = 2, FP_KEY_TOUCH = 4, FP_KEY_COUNT = 512 };
static FPUint8 gKeySources[FP_KEY_COUNT];

static NSObject *FPInputLock(void)
{
    static NSObject *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ lock = [NSObject new]; });
    return lock;
}

void FactorioInputPerform(dispatch_block_t operation)
{
    @synchronized (FPInputLock()) { operation(); }
}

// ============================================================
// Helpers
// ============================================================

static FPUint32
FPKeyboardTimestamp(void)
{
    if (gGetTicks) {
        return gGetTicks();
    }

    return 0;
}

static BOOL FPHasInput(void)
{
    return gPushEvent || gSendKeyboardKey3;
}

static void FPSendKeyboardKey3(int32_t scancode, bool down, uint16_t modifiers)
{
    gSetModState(modifiers);
    gSendKeyboardKey3(0, 0, 0, scancode, down);
}

static BOOL FPSetKeyboardFocus(void *window)
{
    if (gSetKeyboardFocus3) return gSetKeyboardFocus3(window);
    gSetKeyboardFocus(window);
    return YES;
}


static FPUint32
FPKeyboardWindowID(void)
{
    if (!gGetKeyboardFocus ||
        !gGetWindowID) {

        return 0;
    }

    void *window =
        gGetKeyboardFocus();

    if (!window) {
        return 0;
    }

    return gGetWindowID(window);
}

static void
FPPushUTF8Chunk(
    const char *bytes,
    size_t length
)
{
    if (!gPushEvent ||
        !bytes ||
        length == 0 ||
        length > 31) {

        return;
    }

    FPSDLEvent event;
    memset(
        &event,
        0,
        sizeof(event)
    );

    event.text.type =
        FP_SDL_TEXTINPUT;

    event.text.timestamp =
        FPKeyboardTimestamp();

    event.text.windowID =
        FPKeyboardWindowID();

    memcpy(
        event.text.text,
        bytes,
        length
    );

    event.text.text[length] = '\0';

    gPushEvent(&event);
}


// ============================================================
// Public
// ============================================================

BOOL
FactorioKeyboardBridgeSetGuestHandle(
    void *handle,
    BOOL nativeController
)
{
    @synchronized (FPInputLock()) {
        BOOL sdl3 = handle && dlsym(handle, "SDL_GetPrimaryDisplay");
        gPushEvent =
            (FPSDLPushEventFn)
            (handle && !sdl3 ? dlsym(
                handle,
                "SDL_PushEvent"
            ) : NULL);

        gGetKeyboardFocus =
            (FPSDLGetKeyboardFocusFn)
            (handle ? dlsym(
                handle,
                "SDL_GetKeyboardFocus"
            ) : NULL);

        gGetWindowID =
            (FPSDLGetWindowIDFn)
            (handle ? dlsym(
                handle,
                "SDL_GetWindowID"
            ) : NULL);

        gGetTicks =
            (FPSDLGetTicksFn)
            (handle && !sdl3 ? dlsym(
                handle,
                "SDL_GetTicks"
            ) : NULL);

        gSendKeyboardKey =
            (FPSDLSendKeyboardKeyFn)
            (handle && !sdl3 ? dlsym(
                handle,
                "SDL_SendKeyboardKey"
            ) : NULL);

        gSetModState =
            (FPSDLSetModStateFn)
            (handle ? dlsym(
                handle,
                "SDL_SetModState"
            ) : NULL);
        // Optional: cursor queries must not prevent otherwise working input.
        gShowCursor = (FPSDLShowCursorFn)(handle && !sdl3 ? dlsym(handle, "SDL_ShowCursor") : NULL);
        void *sdl3Handle = sdl3 ? handle : NULL;
        gCursorVisible3 = sdl3Handle ? dlsym(sdl3Handle, "SDL_CursorVisible") : NULL;
        gSendKeyboardKey3 = sdl3Handle ? dlsym(sdl3Handle, "SDL_SendKeyboardKey") : NULL;
        gSendKeyboardText3 = sdl3Handle ? dlsym(sdl3Handle, "SDL_SendKeyboardText") : NULL;
        gSendMouseMotion3 = sdl3Handle ? dlsym(sdl3Handle, "SDL_SendMouseMotion") : NULL;
        gSendMouseButton3 = sdl3Handle ? dlsym(sdl3Handle, "SDL_SendMouseButton") : NULL;
        gSendMouseWheel3 = sdl3Handle ? dlsym(sdl3Handle, "SDL_SendMouseWheel") : NULL;
        void *nativeHandle = nativeController ? handle : NULL;
        void *native2 = sdl3 ? NULL : nativeHandle;
        void *native3 = sdl3 ? nativeHandle : NULL;
        gSetKeyboardFocus = native2 ? dlsym(native2, "SDL_SetKeyboardFocus") : NULL;
        gGetWindowFromID = nativeHandle ? dlsym(nativeHandle, "SDL_GetWindowFromID") : NULL;
        gLockJoysticks = nativeHandle ? dlsym(nativeHandle, "SDL_LockJoysticks") : NULL;
        gUnlockJoysticks = nativeHandle ? dlsym(nativeHandle, "SDL_UnlockJoysticks") : NULL;
        gNumJoysticks = native2 ? dlsym(native2, "SDL_NumJoysticks") : NULL;
        gJoystickGetDeviceInstanceID = native2 ? dlsym(native2, "SDL_JoystickGetDeviceInstanceID") : NULL;
        gJoystickFromInstanceID = native2 ? dlsym(native2, "SDL_JoystickFromInstanceID") : NULL;
        gRecenterJoystick = nativeHandle ? dlsym(nativeHandle, "SDL_PrivateJoystickForceRecentering") : NULL;
        gSetHintWithPriority = native2 ? dlsym(native2, "SDL_SetHintWithPriority") : NULL;
        gSetKeyboardFocus3 = native3 ? dlsym(native3, "SDL_SetKeyboardFocus") : NULL;
        gGetJoysticks3 = native3 ? dlsym(native3, "SDL_GetJoysticks") : NULL;
        gGetJoystickFromID3 = native3 ? dlsym(native3, "SDL_GetJoystickFromID") : NULL;
        gFree3 = native3 ? dlsym(native3, "SDL_free") : NULL;
        gSetHintWithPriority3 = native3 ? dlsym(native3, "SDL_SetHintWithPriority") : NULL;
        BOOL joystickReady = sdl3
            ? gSetKeyboardFocus3 && gGetJoysticks3 && gGetJoystickFromID3 && gFree3 && gSetHintWithPriority3
            : gSetKeyboardFocus && gNumJoysticks && gJoystickGetDeviceInstanceID && gJoystickFromInstanceID && gSetHintWithPriority;
        BOOL nativeReady = joystickReady && gGetWindowFromID && gLockJoysticks && gUnlockJoysticks && gRecenterJoystick;
        BOOL inputReady = sdl3
            ? gSendKeyboardKey3 && gSendKeyboardText3 && gSendMouseMotion3 && gSendMouseButton3 && gSendMouseWheel3
            : gPushEvent && gGetTicks && gSendKeyboardKey;
        BOOL ready = inputReady && gGetKeyboardFocus && gGetWindowID && gSetModState &&
            (!nativeController || nativeReady);
        if (ready && nativeController) {
            // Focus loss must block native input even if Factorio requests background events.
            ready = sdl3
                ? gSetHintWithPriority3("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS", "0", 2)
                : gSetHintWithPriority("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS", "0", 2) != 0;
        }
        if (!ready) {
            // Do not leave a partially initialized bridge available to other input sources.
            gPushEvent = NULL;
            gShowCursor = NULL;
            gCursorVisible3 = NULL;
            gSendKeyboardKey = NULL;
            gSetModState = NULL;
            gSetKeyboardFocus = NULL;
            gSetKeyboardFocus3 = NULL;
            gSendKeyboardKey3 = NULL;
            gSendKeyboardText3 = NULL;
            gSendMouseMotion3 = NULL;
            gSendMouseButton3 = NULL;
            gSendMouseWheel3 = NULL;
            if (handle) NSLog(@"[FactorioPad] The guest is missing required SDL input functions.");
        }
        gSuspendedWindowID = 0;
        gSyntheticModifiers = 0;
        gPhysicalModifiers = 0;
        gTouchModifiers = 0;
        gSyntheticMouseButtons = 0;
        gTouchMouseButtons = 0;
        memset(gKeySources, 0, sizeof(gKeySources));
        return ready;
    }
}

int FactorioMouseCursorVisibility(void)
{
    @synchronized (FPInputLock()) {
        if (gCursorVisible3) { return gCursorVisible3() ? 1 : 0; }
        // SDL_QUERY (-1) reads the game's state without changing visibility,
        // cursor images, input method, or capture/relative mouse mode.
        if (!gShowCursor) { return -1; }
        int visibility = gShowCursor(-1);
        return visibility == 0 || visibility == 1 ? visibility : -1;
    }
}

void FactorioInputSetActive(BOOL active)
{
    @synchronized (FPInputLock()) {
        if ((!gSetKeyboardFocus && !gSetKeyboardFocus3) || (active && !gSuspendedWindowID)) return;
        gLockJoysticks();
        if (!active) {
            void *window = gGetKeyboardFocus();
            if (window) {
                uint32_t windowID = gGetWindowID(window);
                if (!FPSetKeyboardFocus(NULL)) {
                    gUnlockJoysticks();
                    return;
                }
                gSuspendedWindowID = windowID;
                // Focus loss blocks new presses; recentering also releases controls already held.
                if (gGetJoysticks3) {
                    int count = 0;
                    uint32_t *ids = gGetJoysticks3(&count);
                    if (ids) {
                        for (int index = 0; index < count; index++) {
                            void *joystick = gGetJoystickFromID3(ids[index]);
                            if (joystick) gRecenterJoystick(joystick);
                        }
                        gFree3(ids);
                    }
                } else {
                    int count = gNumJoysticks();
                    for (int index = 0; index < count; index++) {
                        void *joystick = gJoystickFromInstanceID(gJoystickGetDeviceInstanceID(index));
                        if (joystick) gRecenterJoystick(joystick);
                    }
                }
            }
        } else {
            void *window = gGetWindowFromID(gSuspendedWindowID);
            if (!window || gGetKeyboardFocus() || FPSetKeyboardFocus(window)) gSuspendedWindowID = 0;
        }
        gUnlockJoysticks();
    }
}



void
FactorioKeyboardInsertText(
    NSString *text
)
{
    @synchronized (FPInputLock()) {
        if (!text ||
            text.length == 0 ||
            !FPHasInput()) {

            return;
        }

        if (gSendKeyboardText3) {
            gSendKeyboardText3(text.UTF8String);
            return;
        }

        NSData *data =
            [text
                dataUsingEncoding:NSUTF8StringEncoding];

        if (!data ||
            data.length == 0) {

            return;
        }

        const uint8_t *bytes =
            data.bytes;

        size_t length =
            data.length;

        size_t offset = 0;


        /*
         * SDL_TextInputEvent has text[32],
         * which holds up to 31 UTF-8 bytes plus NUL.
         *
         * Do not split a UTF-8 character.
         */
        while (offset < length) {

            size_t remaining =
                length - offset;

            size_t chunk =
                remaining < 31
                    ? remaining
                    : 31;

            if (offset + chunk < length) {

                while (
                    chunk > 0 &&
                    (bytes[offset + chunk] & 0xC0) == 0x80
                ) {
                    --chunk;
                }
            }

            if (chunk == 0) {
                return;
            }

            FPPushUTF8Chunk(
                (const char *)(bytes + offset),
                chunk
            );

            offset += chunk;
        }
    }
}


static void
FPPushKeyWithMod(
    FPSint32 scancode,
    FPSint32 keycode,
    FPUint16 mod
)
{
    if (!FPHasInput()) {
        return;
    }

    if (gSendKeyboardKey3) {
        FPSendKeyboardKey3(scancode, true, mod);
        FPSendKeyboardKey3(scancode, false, mod);
        gSetModState(gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers);
        return;
    }

    FPUint32 windowID =
        FPKeyboardWindowID();

    FPSDLEvent event;
    memset(&event, 0, sizeof(event));

    // DOWN
    event.key.type = FP_SDL_KEYDOWN;
    event.key.timestamp = FPKeyboardTimestamp();
    event.key.windowID = windowID;
    event.key.state = FP_SDL_PRESSED;
    event.key.repeat = 0;

    event.key.keysym.scancode = scancode;
    event.key.keysym.sym = keycode;
    event.key.keysym.mod = mod;

    gPushEvent(&event);


    // UP
    memset(&event, 0, sizeof(event));

    event.key.type = FP_SDL_KEYUP;
    event.key.timestamp = FPKeyboardTimestamp();
    event.key.windowID = windowID;
    event.key.state = FP_SDL_RELEASED;

    event.key.keysym.scancode = scancode;
    event.key.keysym.sym = keycode;
    event.key.keysym.mod = mod;

    gPushEvent(&event);
}

static void
FPPushKey(
    FPSint32 scancode,
    FPSint32 keycode
)
{
    FPPushKeyWithMod(
        scancode,
        keycode,
        0
    );
}

void FactorioKeyboardTypeKey(NSString *text)
{
    @synchronized (FPInputLock()) {
        if (text.length == 1) {
            NSString *plain = @"abcdefghijklmnopqrstuvwxyz1234567890-=[]\\;'`,./ ";
            NSString *shifted = @"ABCDEFGHIJKLMNOPQRSTUVWXYZ!@#$%^&*()_+{}|:\"~<>? ";
            const uint8_t scancodes[] = {
                4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29,
                30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 45, 46, 47, 48, 49, 51, 52, 53, 54, 55, 56, 44
            };
            NSRange key = [plain rangeOfString:text];
            BOOL shift = key.location == NSNotFound;
            if (shift) key = [shifted rangeOfString:text];
            // A tap must not release the same key held by another input source.
            if (key.location != NSNotFound && !gKeySources[scancodes[key.location]]) {
                FPPushKeyWithMod(scancodes[key.location], [plain characterAtIndex:key.location],
                    gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers | (shift ? FP_KMOD_LSHIFT : 0));
            }
        }
        // Text fields still need Unicode text, separately from shortcut key events.
        FactorioKeyboardInsertText(text);
    }
}


void
FactorioKeyboardBackspace(void)
{
    @synchronized (FPInputLock()) {
        FPPushKey(
            FP_SDL_SCANCODE_BACKSPACE,
            '\b'
        );
    }
}



void
FactorioKeyboardReturn(void)
{
    @synchronized (FPInputLock()) {
        FPPushKey(
            FP_SDL_SCANCODE_RETURN,
            '\r'
        );
    }
}



void
FactorioKeyboardTab(void)
{
    @synchronized (FPInputLock()) {
        FPPushKey(
            FP_SDL_SCANCODE_TAB,
            '\t'
        );
    }
}


void FactorioKeyboardFunctionKey(int32_t number)
{
    if (number < 1 || number > 12) return;
    int32_t scancode = FP_SDL_SCANCODE_F1 + number - 1;
    @synchronized (FPInputLock()) {
        FPPushKey(scancode, FP_SDLK_SCANCODE_MASK | scancode);
    }
}

void
FactorioKeyboardSetModifierState(
    uint16_t modifiers
)
{
    @synchronized (FPInputLock()) {
        gSyntheticModifiers =
            modifiers;

        if (gSetModState) {
            gSetModState(
                gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers
            );
        }
    }
}

void
FactorioKeyboardSetPhysicalModifierState(uint16_t modifiers)
{
    @synchronized (FPInputLock()) {
        gPhysicalModifiers = modifiers;
        if (gSetModState) gSetModState(gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers);
    }
}

void FactorioKeyboardSetTouchModifierState(uint16_t modifiers)
{
    @synchronized (FPInputLock()) {
        gTouchModifiers = modifiers;
        if (gSetModState) gSetModState(gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers);
    }
}



static void
FPPushKeyboardState(
    FPSint32 scancode,
    FPSint32 keycode,
    FPUint8 state
)
{
    if (gSendKeyboardKey3) {
        FPSendKeyboardKey3(scancode, state == FP_SDL_PRESSED,
            gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers);
        return;
    }

    /*
     * Prefer the internal SDL path,
     * because it also updates SDL_GetKeyboardState().
     */
    if (gSendKeyboardKey) {

        if (gSetModState) {
            gSetModState(
                gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers
            );
        }

        gSendKeyboardKey(
            state,
            scancode
        );

        return;
    }


    /*
     * Fallback.
     */
    if (!gPushEvent) {
        return;
    }

    FPSDLEvent event;
    memset(
        &event,
        0,
        sizeof(event)
    );

    event.key.type =
        state == FP_SDL_PRESSED
            ? FP_SDL_KEYDOWN
            : FP_SDL_KEYUP;

    event.key.timestamp =
        FPKeyboardTimestamp();

    event.key.windowID =
        FPKeyboardWindowID();

    event.key.state =
        state;

    event.key.repeat = 0;

    event.key.keysym.scancode =
        scancode;

    event.key.keysym.sym =
        keycode;

    event.key.keysym.mod =
        gSyntheticModifiers | gPhysicalModifiers | gTouchModifiers;

    gPushEvent(
        &event
    );
}


static void
FPSetKeySource(int32_t scancode, int32_t keycode, FPUint8 source, FPUint8 state)
{
    if (scancode < 0 || scancode >= FP_KEY_COUNT) return;
    FPUint8 previous = gKeySources[scancode];
    if (state == FP_SDL_PRESSED) {
        if (previous & source) return;
        gKeySources[scancode] = previous | source;
        if (!previous) FPPushKeyboardState(scancode, keycode, state);
    } else {
        if (!(previous & source)) return;
        gKeySources[scancode] = previous & ~source;
        if (!gKeySources[scancode]) FPPushKeyboardState(scancode, keycode, state);
    }
}

void FactorioKeyboardKeyDown(int32_t scancode, int32_t keycode)
{
    @synchronized (FPInputLock()) { FPSetKeySource(scancode, keycode, FP_KEY_SYNTHETIC, FP_SDL_PRESSED); }
}

void FactorioKeyboardKeyUp(int32_t scancode, int32_t keycode)
{
    @synchronized (FPInputLock()) { FPSetKeySource(scancode, keycode, FP_KEY_SYNTHETIC, FP_SDL_RELEASED); }
}

void FactorioKeyboardPhysicalKeyDown(int32_t scancode, int32_t keycode)
{
    @synchronized (FPInputLock()) { FPSetKeySource(scancode, keycode, FP_KEY_PHYSICAL, FP_SDL_PRESSED); }
}

void FactorioKeyboardPhysicalKeyUp(int32_t scancode, int32_t keycode)
{
    @synchronized (FPInputLock()) { FPSetKeySource(scancode, keycode, FP_KEY_PHYSICAL, FP_SDL_RELEASED); }
}

void FactorioKeyboardTouchKeyDown(int32_t scancode, int32_t keycode)
{
    @synchronized (FPInputLock()) { FPSetKeySource(scancode, keycode, FP_KEY_TOUCH, FP_SDL_PRESSED); }
}

void FactorioKeyboardTouchKeyUp(int32_t scancode, int32_t keycode)
{
    @synchronized (FPInputLock()) { FPSetKeySource(scancode, keycode, FP_KEY_TOUCH, FP_SDL_RELEASED); }
}



void
FactorioMouseMove(
    int32_t x,
    int32_t y,
    int32_t xrel,
    int32_t yrel
)
{
    @synchronized (FPInputLock()) {
        if (!FPHasInput()) {
            return;
        }

        if (gSendMouseMotion3) {
            gSendMouseMotion3(0, gGetKeyboardFocus(), 0, false, x, y);
            return;
        }

        FPSDLEvent event;
        memset(
            &event,
            0,
            sizeof(event)
        );

        event.motion.type =
            FP_SDL_MOUSEMOTION;

        event.motion.timestamp =
            FPKeyboardTimestamp();

        event.motion.windowID =
            FPKeyboardWindowID();

        event.motion.which = 0;

        event.motion.state =
            gSyntheticMouseButtons | gTouchMouseButtons;

        event.motion.x = x;
        event.motion.y = y;
        event.motion.xrel = xrel;
        event.motion.yrel = yrel;

        gPushEvent(
            &event
        );
    }
}



static void
FPSetMouseButton(
    uint8_t button,
    bool pressed,
    int32_t x,
    int32_t y,
    FPUint32 *source
)
{
    @synchronized (FPInputLock()) {
        if (button < 1 || button > 32) return;
        if (!FPHasInput()) {
            return;
        }

        FPUint32 mask = 1u << (button - 1);
        BOOL wasPressed = ((gSyntheticMouseButtons | gTouchMouseButtons) & mask) != 0;
        if (pressed) *source |= mask; else *source &= ~mask;
        BOOL isPressed = ((gSyntheticMouseButtons | gTouchMouseButtons) & mask) != 0;
        if (wasPressed == isPressed) return;

        if (gSendMouseButton3) {
            void *window = gGetKeyboardFocus();
            gSendMouseMotion3(0, window, 0, false, x, y);
            gSendMouseButton3(0, window, 0, button, pressed);
            return;
        }

        FPSDLEvent event;
        memset(
            &event,
            0,
            sizeof(event)
        );

        event.button.type =
            pressed
                ? FP_SDL_MOUSEBUTTONDOWN
                : FP_SDL_MOUSEBUTTONUP;

        event.button.timestamp =
            FPKeyboardTimestamp();

        event.button.windowID =
            FPKeyboardWindowID();

        event.button.which = 0;
        event.button.button = button;

        event.button.state =
            pressed
                ? FP_SDL_PRESSED
                : FP_SDL_RELEASED;

        event.button.clicks = 1;

        event.button.x = x;
        event.button.y = y;

        gPushEvent(
            &event
        );
    }
}



void FactorioMouseButton(uint8_t button, bool pressed, int32_t x, int32_t y)
{
    FPSetMouseButton(button, pressed, x, y, &gSyntheticMouseButtons);
}

void FactorioTouchMouseButton(uint8_t button, bool pressed, int32_t x, int32_t y)
{
    FPSetMouseButton(button, pressed, x, y, &gTouchMouseButtons);
}

void
FactorioMouseWheel(
    int32_t x,
    int32_t y
)
{
    @synchronized (FPInputLock()) {
        if (!FPHasInput()) {
            return;
        }

        if (gSendMouseWheel3) {
            gSendMouseWheel3(0, gGetKeyboardFocus(), 0, x, y, 0);
            return;
        }

        FPSDLEvent event;
        memset(
            &event,
            0,
            sizeof(event)
        );

        event.wheel.type =
            FP_SDL_MOUSEWHEEL;

        event.wheel.timestamp =
            FPKeyboardTimestamp();

        event.wheel.windowID =
            FPKeyboardWindowID();

        event.wheel.which = 0;

        event.wheel.x = x;
        event.wheel.y = y;

        event.wheel.direction = 0;

        event.wheel.preciseX =
            (float)x;

        event.wheel.preciseY =
            (float)y;

        gPushEvent(
            &event
        );
    }
}
