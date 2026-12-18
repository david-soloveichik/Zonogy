// Exercises finding, switching, and verifying the duration sites with synthetic bytes and stand-in
// classes; never injects into or changes the real Dock.
#define INSTANTMINIMIZE_TEST
#include "payload.m"
#include <assert.h>
#include <sys/mman.h>

@interface DockBar : NSObject
- (float)effectDur;
@end
@implementation DockBar
- (float)effectDur { return 0.5f; }
@end

@interface Spaces : NSObject
- (void)prepareWindowForMinMax:(uint32_t)window duration:(double)duration;
@end
@implementation Spaces
- (void)prepareWindowForMinMax:(uint32_t)window duration:(double)duration {}
@end

int dock_commands_serving(void) { return 1; }

static vm_prot_t protection(uint64_t address) {
    mach_vm_address_t region = address;
    mach_vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    kern_return_t kr = mach_vm_region(mach_task_self(), &region, &size, VM_REGION_BASIC_INFO_64,
                                      (vm_region_info_t)&info, &count, &object);
    return kr == KERN_SUCCESS && region <= address ? info.protection : VM_PROT_NONE;
}

static IMP implementation(const char *class_name, const char *selector) {
    return method_getImplementation(class_getInstanceMethod(objc_getClass(class_name), sel_registerName(selector)));
}

int main(void) {
    @autoreleasepool {
        uint64_t unused_start = 0, unused_size = 0;
        assert(!find_dock_text(&unused_start, &unused_size));

        // Synthetic code: every effect's minimize and restore sites, in a page like Dock's __TEXT.
        uint8_t *text = mmap(NULL, vm_page_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        assert(text != MAP_FAILED);
        size_t offset = 0;
        for (int i = 0; i < g_pattern_count; i++) {
            uint8_t pattern[128], mask[128];
            size_t length = parse_pattern(g_patterns[i].pattern, pattern, mask, sizeof(pattern));
            assert(length > 0 && (length & 3) == 0);
            for (int site = 0; site < 2; site++) {
                memcpy(text + offset, pattern, length);
                offset += length + 16;
            }
        }
        uint64_t start = (uint64_t)text, size = vm_page_size;
        uint8_t *original = malloc(vm_page_size);
        memcpy(original, text, vm_page_size);

        // Finding changes nothing, and missing the restore site of any one effect rejects them all.
        assert(find_sites(start, size) && g_site_count == 2 * g_pattern_count);
        assert(!memcmp(text, original, vm_page_size));
        for (int i = 0; i < g_pattern_count; i++) {
            uint8_t pattern[128], mask[128];
            size_t length = parse_pattern(g_patterns[i].pattern, pattern, mask, sizeof(pattern));
            size_t match = find_pattern(text, vm_page_size, pattern, mask, length, 0);
            assert(match != SIZE_MAX);
            text[match] ^= 0xff;
            assert(!find_sites(start, size));
            text[match] ^= 0xff;
        }
        assert(mprotect(text, vm_page_size, PROT_READ | PROT_EXEC) == 0);

        // Preparing installs only the Space lifetime guard. Turning the change on zeroes every site
        // and overrides effectDur; turning it off puts back exactly what was there, guard aside.
        IMP effect = implementation("DockBar", "effectDur");
        g_status = prepare_locked(start, size);
        assert(g_status == INSTANTMINI_SUCCESS && verify_locked() == INSTANTMINI_SUCCESS);
        assert(!memcmp(text, original, vm_page_size));
        assert(implementation("DockBar", "effectDur") == effect);
        assert(implementation("Spaces", "prepareWindowForMinMax:duration:") == (IMP)prepare_window_for_min_max);
        assert(set_instant_locked(YES) == INSTANTMINI_SUCCESS);
        for (int i = 0; i < g_site_count; i++) {
            assert(*(volatile uint32_t *)g_sites[i].addr == g_sites[i].patched);
            assert(g_sites[i].patched != g_sites[i].original);
        }
        assert([[DockBar new] effectDur] == 0.0f);
        assert(set_instant_locked(YES) == INSTANTMINI_SUCCESS);
        // Each switch swaps in a fresh copy of the page, which stays readable and executable.
        for (int round = 0; round < 5; round++) {
            assert(set_instant_locked(NO) == INSTANTMINI_SUCCESS && !memcmp(text, original, vm_page_size));
            assert(set_instant_locked(YES) == INSTANTMINI_SUCCESS);
            assert(protection(start) == (VM_PROT_READ | VM_PROT_EXECUTE));
        }
        assert(set_instant_locked(NO) == INSTANTMINI_SUCCESS);
        assert(!memcmp(text, original, vm_page_size));
        assert([[DockBar new] effectDur] == 0.5f);
        assert(implementation("DockBar", "effectDur") == effect);
        assert(implementation("Spaces", "prepareWindowForMinMax:duration:") == (IMP)prepare_window_for_min_max);
        assert(instantmini_verify_v2() == INSTANTMINI_SUCCESS);

        // A site changed behind the payload's back fails verification, and the next switch then
        // changes nothing and keeps failing.
        assert(mprotect(text, vm_page_size, PROT_READ | PROT_WRITE) == 0);
        *(volatile uint32_t *)g_sites[0].addr = g_sites[0].patched;
        assert(mprotect(text, vm_page_size, PROT_READ | PROT_EXEC) == 0);
        assert(instantmini_verify_v2() == INSTANTMINI_VERIFY_FAILED);
        assert(set_instant_locked(YES) == INSTANTMINI_VERIFY_FAILED);
        for (int i = 1; i < g_site_count; i++) {
            assert(*(volatile uint32_t *)g_sites[i].addr == g_sites[i].original);
        }
        assert([[DockBar new] effectDur] == 0.5f);
        // Putting the word back doesn't clear the failure: only a Dock restart does.
        assert(mprotect(text, vm_page_size, PROT_READ | PROT_WRITE) == 0);
        *(volatile uint32_t *)g_sites[0].addr = g_sites[0].original;
        assert(mprotect(text, vm_page_size, PROT_READ | PROT_EXEC) == 0);
        assert(g_status == INSTANTMINI_VERIFY_FAILED && set_instant_locked(NO) == INSTANTMINI_VERIFY_FAILED);

        assert(find_pattern(text, 1, text, text, 2, 0) == SIZE_MAX);
        assert(find_pattern(text, vm_page_size, text, text, 0, 0) == SIZE_MAX);
        puts("InstantMinimize native tests: all tests passed");
        return 0;
    }
}
