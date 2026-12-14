// Inspect the staged file without loading it or invoking Xcode tools. A
// universal dependency only constrains the slice used by this launcher.
#include <mach-o/utils.h>
#include <mach-o/loader.h>
#include <mach-o/ldsyms.h>

uint32_t nsh_macos_minimum(int fd, bool library) {
    __block uint32_t minimum = 0;
    int err = macho_for_each_slice_in_fd(fd, ^(const struct mach_header *h,
        uint64_t offset, size_t size, bool *stop) {
        (void)offset;
        if (size < sizeof(struct mach_header_64) || h->magic != MH_MAGIC_64 ||
            h->cputype != _mh_execute_header.cputype ||
            h->filetype != (library ? MH_DYLIB : MH_EXECUTE)) return;
        const uint8_t *p = (const uint8_t *)h + sizeof(struct mach_header_64);
        size_t left = h->sizeofcmds;
        if (left > size - sizeof(struct mach_header_64)) return;
        for (uint32_t i = 0; i < h->ncmds; ++i) {
            if (left < sizeof(struct load_command)) return;
            const struct load_command *lc = (const struct load_command *)p;
            if (lc->cmdsize < sizeof(*lc) || lc->cmdsize > left || lc->cmdsize % 8) return;
            if (lc->cmd == LC_BUILD_VERSION && lc->cmdsize >= sizeof(struct build_version_command)) {
                const struct build_version_command *v = (const struct build_version_command *)lc;
                if (v->platform == PLATFORM_MACOS) minimum = v->minos;
            } else if (lc->cmd == LC_VERSION_MIN_MACOSX && lc->cmdsize >= sizeof(struct version_min_command)) {
                minimum = ((const struct version_min_command *)lc)->version;
            }
            if (minimum) {
                *stop = true;
                return;
            }
            p += lc->cmdsize;
            left -= lc->cmdsize;
        }
    });
    return err ? 0 : minimum;
}
