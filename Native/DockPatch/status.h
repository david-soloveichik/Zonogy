#ifndef DOCKPATCH_STATUS_H
#define DOCKPATCH_STATUS_H

// A new symbol keeps an older payload, whose verification meant something else, from passing as this one.
#define DOCKPATCH_VERIFY_SYMBOL "dockpatch_verify_v2"

typedef enum {
    DOCKPATCH_SUCCESS = 0,
    DOCKPATCH_NOT_READY = 1,
    DOCKPATCH_WRITE_FAILED = 3,
    DOCKPATCH_VERIFY_FAILED = 4,
    DOCKPATCH_UNSUPPORTED = 5,
    DOCKPATCH_NO_COMMANDS = 6,
} DockPatchStatus;

static inline const char *dockpatch_status_message(int status) {
    switch (status) {
        case DOCKPATCH_SUCCESS: return "verified";
        case DOCKPATCH_NOT_READY: return "the payload has not finished loading";
        case DOCKPATCH_WRITE_FAILED: return "changing Dock's code failed";
        case DOCKPATCH_VERIFY_FAILED: return "a patched instruction or method changed";
        case DOCKPATCH_UNSUPPORTED: return "unsupported Dock build or architecture";
        case DOCKPATCH_NO_COMMANDS: return "the command server did not start";
        default: return "unknown payload status";
    }
}

// The loader calls the verifier; the command server switches the durations.
int dockpatch_verify_v2(void);
int dockpatch_set_instant(int on);
int dock_commands_serving(void);

#endif
