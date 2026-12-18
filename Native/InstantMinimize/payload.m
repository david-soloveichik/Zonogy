// instantmini payload - turns Dock's minimize/unminimize animations off and on in-process
//
// Injected into Dock via LLDB or the Mach loader. Loading finds the ARM64 instructions that set
// minimize/unminimize durations, and the methods that go with them, and installs only a guard on
// the lifetime of Dock's minimize/restore Space. Zonogy then zeroes those durations, or puts them
// back, through its command server (dock_commands.m), preserving Dock's control flow either way.
//
// Built by scripts/build-instant-minimize.sh, not by swift build (see README.md in this folder).

#import <Cocoa/Cocoa.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <libkern/OSCacheControl.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <os/log.h>
#include "status.h"

// ============================================================================
#pragma mark - Pattern Specification
// ============================================================================

typedef struct {
    const char   *pattern;       // Hex pattern with ?? wildcards
    int           patch_offset;  // Byte offset to instruction to replace
    const char   *name;          // Identifier for logging
    int           min_matches;   // Required sites before reporting full success
} PatternSpec;

// ============================================================================
#pragma mark - Pattern Definitions
// ============================================================================

static PatternSpec g_patterns[] = {
    // Preserve the min/max branches: their animated paths also handle window
    // preparation and transition completion. Only duration values are patched.
    // ========================================================================
    // Minimize-to-app-icon: zero the per-effect animation duration
    // ========================================================================
    // With "Minimize windows into application icon" enabled, the Dock bypasses
    // effectDur and animates in a separate minimize/unminimize function pair.
    // Each effect hardcodes its duration into d8, then moves it into d0
    // (fmov d0, d8 on Sequoia; mov v0.16b, v8.16b on 27) and calls the global
    // animation duration setter. d8 is reused for prepareWindowForMinMax:duration:,
    // so we patch the d8 assignment itself. Each pattern matches twice
    // (minimize + unminimize).
    //
    // Genie: fcsel s0, s0, s1, ne; fcvt d8, s0 (genie-speed pref, default 0.5)
    {
        .pattern       = "00 1C 21 1E 08 C0 22 1E ?? ?? ?? ?? ?? ?? ?? 97",
        .patch_offset  = 4,
        .name          = "minimize-to-app-genie",
        .min_matches   = 2,
    },
    // Scale: fmov d1, #0.25; fcsel d8, d1, d0, ne
    {
        .pattern       = "01 10 6A 1E 28 1C 60 1E ?? ?? ?? ?? ?? ?? ?? 97",
        .patch_offset  = 4,
        .name          = "minimize-to-app-scale",
        .min_matches   = 2,
    },
    // Suck: fmov d1, #4.0; fcsel d8, d0, d1, ne (d0 = 0.4)
    {
        .pattern       = "01 10 62 1E 08 1C 61 1E ?? ?? ?? ?? ?? ?? ?? 97",
        .patch_offset  = 4,
        .name          = "minimize-to-app-suck",
        .min_matches   = 2,
    },
};

static const int g_pattern_count = sizeof(g_patterns) / sizeof(g_patterns[0]);

// ============================================================================
#pragma mark - Global State
// ============================================================================

// An instruction that sets a duration: the word Dock has there, and the one that zeroes the duration.
typedef struct {
    uint64_t addr;
    uint32_t original;
    uint32_t patched;
} PatchSite;

// Everything below is guarded by g_patch_lock.
static pthread_mutex_t g_patch_lock = PTHREAD_MUTEX_INITIALIZER;
static PatchSite g_sites[64];
static int g_site_count = 0;
static Method g_effect_dur_method = NULL;
static IMP g_orig_effect_dur = NULL;
typedef void (*PrepareMinMaxIMP)(id, SEL, uint32_t, double);
static PrepareMinMaxIMP g_orig_prepare_min_max = NULL;
static Method g_prepare_min_max_method = NULL;
// Success once every site and method is found. A failed change stays a failure: it may have left
// the change half made, which only a Dock restart undoes.
static InstantminiStatus g_status = INSTANTMINI_NOT_READY;
// Whether the zero durations are in place.
static BOOL g_instant = NO;

// ============================================================================
#pragma mark - Logging
// ============================================================================

static void log_line(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);

    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("com.dsemeas.zonogy", "InstantMinimizePayload"); });
    os_log_info(log, "%{public}s", buf);
}

// ============================================================================
#pragma mark - ARM64 Instructions
// ============================================================================

// MOVI d_, #0: OR with the destination register number (bits 0-4).
#define ARM64_MOVI_D_ZERO 0x2f00e400u

// Zeroes the d-register that the original instruction sets (bits 0-4 in both encodings).
static uint32_t zero_duration_instruction(uint32_t original) {
    return ARM64_MOVI_D_ZERO | (original & 0x1f);
}

// ============================================================================
#pragma mark - Pattern Matching
// ============================================================================

static int hexval(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

// Parse hex pattern string into bytes and mask arrays
// Returns number of bytes parsed
static size_t parse_pattern(const char *hex, uint8_t *bytes, uint8_t *mask, size_t capacity) {
    size_t n = 0;
    const char *p = hex;

    while (*p && n < capacity) {
        while (*p == ' ') p++;
        if (!*p) break;

        if (p[0] == '?' && p[1] == '?') {
            bytes[n] = 0;
            mask[n] = 0;  // Wildcard - don't compare
            n++;
            p += 2;
        } else {
            int hi = hexval(p[0]);
            int lo = hexval(p[1]);
            if (hi < 0 || lo < 0) break;
            bytes[n] = (uint8_t)((hi << 4) | lo);
            mask[n] = 1;  // Must match
            n++;
            p += 2;
        }
        if (*p == ' ') p++;
    }
    return n;
}

// Search buffer for pattern, respecting mask. Returns offset or SIZE_MAX if not found.
static size_t find_pattern(const uint8_t *buf, size_t buflen,
                           const uint8_t *pattern, const uint8_t *mask, size_t patlen,
                           size_t start_offset) {
    if (!buf || patlen == 0 || buflen < patlen || start_offset > buflen - patlen) {
        return SIZE_MAX;
    }

    size_t limit = buflen - patlen;
    for (size_t i = start_offset; i <= limit; i++) {
        BOOL match = YES;
        for (size_t j = 0; j < patlen; j++) {
            if (mask[j] && buf[i + j] != pattern[j]) {
                match = NO;
                break;
            }
        }
        if (match) return i;
    }
    return SIZE_MAX;
}

// ============================================================================
#pragma mark - Mach-O Parsing
// ============================================================================

// Locate Dock's __TEXT segment in memory
static BOOL find_dock_text(uint64_t *text_start, uint64_t *text_size) {
    uint32_t image_count = _dyld_image_count();

    for (uint32_t i = 0; i < image_count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || !strstr(name, "/Dock.app/Contents/MacOS/Dock")) continue;

        const struct mach_header_64 *header = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!header || header->magic != MH_MAGIC_64) continue;

        intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        const uint8_t *cmd_ptr = (const uint8_t *)(header + 1);

        for (uint32_t c = 0; c < header->ncmds; c++) {
            const struct load_command *cmd = (const struct load_command *)cmd_ptr;
            if (cmd->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *seg = (const struct segment_command_64 *)cmd_ptr;
                if (strcmp(seg->segname, "__TEXT") == 0) {
                    *text_start = seg->vmaddr + (uint64_t)slide;
                    *text_size = seg->vmsize;
                    return YES;
                }
            }
            cmd_ptr += cmd->cmdsize;
        }
    }
    return NO;
}

// ============================================================================
#pragma mark - Memory Patching
// ============================================================================

static inline uint64_t page_start(uint64_t addr) {
    return addr & ~(uint64_t)(vm_page_size - 1);
}

// ============================================================================
#pragma mark - Finding the Sites
// ============================================================================

// Finds every site of every pattern without changing anything. Unsupported Dock builds must not
// get a mixture of changed and unchanged effect paths merely because a match is absent, so one
// pattern short of its required sites rejects them all.
static BOOL find_sites(uint64_t text_start, uint64_t text_size) {
    g_site_count = 0;
    for (int i = 0; i < g_pattern_count; i++) {
        PatternSpec *spec = &g_patterns[i];
        uint8_t bytes[128], mask[128];
        size_t length = parse_pattern(spec->pattern, bytes, mask, sizeof(bytes));
        if (!length) {
            log_line("[%s] invalid empty pattern", spec->name);
            return NO;
        }
        int count = 0;
        size_t offset = 0, match;
        while ((match = find_pattern((const uint8_t *)(uintptr_t)text_start, (size_t)text_size,
                                      bytes, mask, length, offset)) != SIZE_MAX) {
            uint64_t address = text_start + match + spec->patch_offset;
            if (spec->patch_offset < 0 || (address & 3) || text_size < sizeof(uint32_t) ||
                match + (size_t)spec->patch_offset > text_size - sizeof(uint32_t)) {
                log_line("[%s] invalid patch address", spec->name);
                return NO;
            }
            if (g_site_count >= (int)(sizeof(g_sites) / sizeof(g_sites[0]))) {
                log_line("Patch site capacity exceeded");
                return NO;
            }
            uint32_t original = *(volatile uint32_t *)address;
            uint32_t patched = zero_duration_instruction(original);
            if (patched == original) {
                log_line("[%s] instruction already zeroes its duration: 0x%08x", spec->name, original);
                return NO;
            }
            g_sites[g_site_count++] = (PatchSite){address, original, patched};
            count++;
            offset = match + 1;
        }
        if (count < spec->min_matches) {
            log_line("Unsupported Dock: [%s] has %d sites; needs %d", spec->name, count, spec->min_matches);
            return NO;
        }
        log_line("[%s] %d site(s) found", spec->name, count);
    }
    return YES;
}

static float effect_dur_zero(id self, SEL _cmd) {
    return 0.0f;
}

// Keep Dock's temporary minimize/restore Space alive while it finishes ordering
// the window. Without this minimum lifetime, quitting an app with a minimized
// window and relaunching it can leave that window inaccessible: macOS treats it
// as being in another Space, but it cannot be brought back normally.
// Dock manages this lifetime; visual animation durations remain zero.
#define MIN_MAX_SPACE_MIN_LIFETIME 0.25

static void prepare_window_for_min_max(id self, SEL _cmd, uint32_t wid, double duration) {
    g_orig_prepare_min_max(self, _cmd, wid, fmax(duration, MIN_MAX_SPACE_MIN_LIFETIME));
}

// Finds -[DockBar effectDur], which feeds the min/max paths that don't go to the app icon, and
// -[Spaces prepareWindowForMinMax:duration:], keeping their implementations to put back.
// Overriding the methods avoids build-specific bytes.
static BOOL find_methods(void) {
    char return_type[16] = {0};
    Method effect = class_getInstanceMethod(objc_getClass("DockBar"), sel_registerName("effectDur"));
    if (!effect || method_getNumberOfArguments(effect) != 2) {
        log_line("Missing or unexpected -[DockBar effectDur]");
        return NO;
    }
    method_getReturnType(effect, return_type, sizeof(return_type));
    if (strcmp(return_type, @encode(float)) != 0) {
        log_line("Unsupported -[DockBar effectDur] return type: %s", return_type);
        return NO;
    }

    Method prepare = class_getInstanceMethod(objc_getClass("Spaces"),
                                             sel_registerName("prepareWindowForMinMax:duration:"));
    if (!prepare || method_getNumberOfArguments(prepare) != 4) {
        log_line("Missing or unexpected -[Spaces prepareWindowForMinMax:duration:]");
        return NO;
    }
    char window_type[16] = {0};
    char duration_type[16] = {0};
    method_getReturnType(prepare, return_type, sizeof(return_type));
    method_getArgumentType(prepare, 2, window_type, sizeof(window_type));
    method_getArgumentType(prepare, 3, duration_type, sizeof(duration_type));
    if (strcmp(return_type, @encode(void)) != 0 ||
        strcmp(window_type, @encode(uint32_t)) != 0 ||
        strcmp(duration_type, @encode(double)) != 0) {
        log_line("Unsupported prepareWindowForMinMax signature: return=%s, window=%s, duration=%s",
                 return_type, window_type, duration_type);
        return NO;
    }

    IMP effect_original = method_getImplementation(effect);
    IMP prepare_original = method_getImplementation(prepare);
    if (!effect_original || effect_original == (IMP)effect_dur_zero ||
        !prepare_original || prepare_original == (IMP)prepare_window_for_min_max) {
        log_line("Cannot capture Dock's own method implementations");
        return NO;
    }
    g_effect_dur_method = effect;
    g_orig_effect_dur = effect_original;
    g_prepare_min_max_method = prepare;
    g_orig_prepare_min_max = (PrepareMinMaxIMP)prepare_original;
    return YES;
}

// Caller holds g_patch_lock. The Space lifetime guard goes in now and stays: it changes nothing
// while Dock's own durations apply, and taking it out later could cut short the Space of a
// minimize that already took a zero duration.
static InstantminiStatus prepare_locked(uint64_t text_start, uint64_t text_size) {
    if (!find_sites(text_start, text_size) || !find_methods()) {
        log_line("Dock preflight failed; nothing will change");
        return INSTANTMINI_UNSUPPORTED;
    }
    method_setImplementation(g_prepare_min_max_method, (IMP)prepare_window_for_min_max);
    log_line("Ready: %d duration sites and both methods found; Space lifetime guard installed", g_site_count);
    return INSTANTMINI_SUCCESS;
}

// ============================================================================
#pragma mark - Changing the Durations
// ============================================================================

// Caller holds g_patch_lock. Checks that every site and method holds what the current state puts there.
static InstantminiStatus verify_locked(void) {
    if (g_status != INSTANTMINI_SUCCESS) return g_status;
    for (int i = 0; i < g_site_count; i++) {
        PatchSite site = g_sites[i];
        uint32_t expected = g_instant ? site.patched : site.original;
        uint32_t actual = *(volatile uint32_t *)site.addr;
        if (actual != expected) {
            log_line("Verification failed @0x%llx: expected 0x%08x, found 0x%08x",
                     (unsigned long long)site.addr, expected, actual);
            return INSTANTMINI_VERIFY_FAILED;
        }
    }
    IMP effect = g_instant ? (IMP)effect_dur_zero : g_orig_effect_dur;
    if (method_getImplementation(g_effect_dur_method) != effect ||
        method_getImplementation(g_prepare_min_max_method) != (IMP)prepare_window_for_min_max) {
        log_line("Verification failed: a Dock method implementation changed");
        return INSTANTMINI_VERIFY_FAILED;
    }
    return INSTANTMINI_SUCCESS;
}

// Builds a changed copy of one code page aside and swaps it in. The copy starts as a private alias
// of the page, and is made writable, changed, and made executable again while nothing runs it; it is
// then mapped over the page in one step. Dock's threads see either the old page or the new one, both
// executable, so none has to stop. A failure before the swap leaves the page as it was, and the
// kernel keeps the old mapping if the swap itself fails.
static kern_return_t swap_page(uint64_t page, BOOL on) {
    mach_port_t task = mach_task_self();
    mach_vm_address_t alias = 0;
    vm_prot_t current = VM_PROT_NONE, maximum = VM_PROT_NONE;
    kern_return_t kr = mach_vm_remap(task, &alias, vm_page_size, 0, VM_FLAGS_ANYWHERE, task, page, TRUE,
                                     &current, &maximum, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS) return kr;
    kr = mach_vm_protect(task, alias, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr == KERN_SUCCESS) {
        for (int i = 0; i < g_site_count; i++) {
            PatchSite site = g_sites[i];
            if (page_start(site.addr) == page) {
                *(volatile uint32_t *)(uintptr_t)(alias + (site.addr - page)) = on ? site.patched : site.original;
            }
        }
        kr = mach_vm_protect(task, alias, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    }
    if (kr == KERN_SUCCESS) {
        mach_vm_address_t target = page;
        kr = mach_vm_remap(task, &target, vm_page_size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, task, alias,
                           FALSE, &current, &maximum, VM_INHERIT_COPY);
        if (kr == KERN_SUCCESS) sys_icache_invalidate((void *)(uintptr_t)page, vm_page_size);
    }
    mach_vm_deallocate(task, alias, vm_page_size);
    return kr;
}

// Writes every site's word for the given state, swapping in each code page that holds sites once.
static BOOL write_sites(BOOL on) {
    for (int i = 0; i < g_site_count; i++) {
        uint64_t page = page_start(g_sites[i].addr);
        BOOL swapped = NO;
        for (int j = 0; j < i && !swapped; j++) swapped = page_start(g_sites[j].addr) == page;
        if (swapped) continue;
        kern_return_t kr = swap_page(page, on);
        if (kr != KERN_SUCCESS) {
            log_line("Swapping in the changed page @0x%llx failed: %d", (unsigned long long)page, kr);
            return NO;
        }
    }
    return YES;
}

// Caller holds g_patch_lock. Zeroes the durations (on) or puts Dock's own back (off), after checking
// that nothing else changed them. A failure stays: the change may be half made, or something else
// changed Dock's code, and only a Dock restart sets either right.
static InstantminiStatus set_instant_locked(BOOL on) {
    InstantminiStatus status = verify_locked();
    if (status == INSTANTMINI_SUCCESS && on != g_instant) {
        if (!on) method_setImplementation(g_effect_dur_method, g_orig_effect_dur);
        if (write_sites(on)) {
            if (on) method_setImplementation(g_effect_dur_method, (IMP)effect_dur_zero);
            g_instant = on;
            status = verify_locked();
        } else {
            status = INSTANTMINI_PATCH_FAILED;
        }
        log_line("Animations %s at %d sites: %s", on ? "turned off" : "restored", g_site_count,
                 instantmini_status_message(status));
    }
    if (status != INSTANTMINI_SUCCESS) g_status = status;
    return status;
}

// ============================================================================
#pragma mark - Public API
// ============================================================================

// Called by the command server (dock_commands.m) for Zonogy's "instant" command.
int instantmini_set_instant(int on) {
    pthread_mutex_lock(&g_patch_lock);
    InstantminiStatus status = set_instant_locked(on != 0);
    pthread_mutex_unlock(&g_patch_lock);
    return status;
}

// The loader's verification: every site and method was found and holds what the current state puts
// there, and the command server runs, since Zonogy makes every change through it.
__attribute__((visibility("default")))
int instantmini_verify_v2(void) {
    pthread_mutex_lock(&g_patch_lock);
    InstantminiStatus status = verify_locked();
    pthread_mutex_unlock(&g_patch_lock);
    if (status == INSTANTMINI_SUCCESS && !dock_commands_serving()) status = INSTANTMINI_NO_COMMANDS;
    log_line("Verification result: %s (status=%d)", instantmini_status_message(status), status);
    return status;
}

#ifndef INSTANTMINIMIZE_TEST
// Loading only finds the sites; Zonogy turns the change on and off.
__attribute__((constructor))
static void payload_init(void) {
    log_line("Payload loaded into Dock (pid=%d)", getpid());
#if defined(__arm64__)
    @autoreleasepool {
        pthread_mutex_lock(&g_patch_lock);
        uint64_t text_start = 0, text_size = 0;
        NSOperatingSystemVersion os = [[NSProcessInfo processInfo] operatingSystemVersion];
        if (os.majorVersion != 27) {
            log_line("Unsupported macOS version: %ld", (long)os.majorVersion);
            g_status = INSTANTMINI_UNSUPPORTED;
        } else if (!find_dock_text(&text_start, &text_size)) {
            log_line("Failed to locate Dock __TEXT segment");
            g_status = INSTANTMINI_UNSUPPORTED;
        } else {
            log_line("Dock __TEXT: 0x%llx - 0x%llx (%llu bytes)",
                     (unsigned long long)text_start,
                     (unsigned long long)(text_start + text_size),
                     (unsigned long long)text_size);
            g_status = prepare_locked(text_start, text_size);
        }
        pthread_mutex_unlock(&g_patch_lock);
    }
#else
    g_status = INSTANTMINI_UNSUPPORTED;
#endif
}
#endif
