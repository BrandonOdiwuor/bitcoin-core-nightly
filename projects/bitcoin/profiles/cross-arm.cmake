set(CDASH_CROSS_LABEL arm)
set(CDASH_CROSS_HOST arm-linux-gnueabihf)
set(CDASH_CROSS_EMU_KIND qemu)
set(CDASH_CROSS_EMU_NAMES qemu-arm-static qemu-arm)
set(CDASH_CROSS_BINFMT qemu-arm)
set(CDASH_CROSS_SYSROOT /usr/arm-linux-gnueabihf)
set(CDASH_CROSS_LOADER lib/ld-linux-armhf.so.3)
set(CDASH_CROSS_CXX_FLAGS "-Wno-psabi") # silence GCC psabi notes on 32-bit ARM
cdash_use(cross)
