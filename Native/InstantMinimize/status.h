#ifndef INSTANTMINI_STATUS_H
#define INSTANTMINI_STATUS_H

// A new symbol keeps an older payload, whose verification meant something else, from passing as this one.
#define INSTANTMINI_VERIFY_SYMBOL "instantmini_verify_v2"

typedef enum {
    INSTANTMINI_SUCCESS = 0,
    INSTANTMINI_NOT_READY = 1,
    INSTANTMINI_PATCH_FAILED = 3,
    INSTANTMINI_VERIFY_FAILED = 4,
    INSTANTMINI_UNSUPPORTED = 5,
    INSTANTMINI_NO_COMMANDS = 6,
} InstantminiStatus;

static inline const char *instantmini_status_message(int status) {
    switch (status) {
        case INSTANTMINI_SUCCESS: return "verified";
        case INSTANTMINI_NOT_READY: return "the payload has not finished loading";
        case INSTANTMINI_PATCH_FAILED: return "changing Dock's code failed";
        case INSTANTMINI_VERIFY_FAILED: return "a patched instruction or method changed";
        case INSTANTMINI_UNSUPPORTED: return "unsupported Dock build or architecture";
        case INSTANTMINI_NO_COMMANDS: return "the command server did not start";
        default: return "unknown payload status";
    }
}

// The loader calls the verifier; the command server switches the durations.
int instantmini_verify_v2(void);
int instantmini_set_instant(int on);
int dock_commands_serving(void);

#endif
