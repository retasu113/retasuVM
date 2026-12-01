#!/bin/bash
# Clamp test build for the KernelCache wall (2026-12-01) — DIAGNOSTIC ONLY, not a fix.
# Builds a TEST restore binary in restore/build_test_clamp/, based on the H2
# test build tree (restore/build_test_kc/, whose obj/idr/recovery.o carries the
# KC_DELAY_SEC diagnostic), with the libusb shim's clamp_timeout() floor raised
# from 3,600,000 ms (60 min) to 14,400,000 ms (4 h) — see the patch comment in
# src_patched/libusb_shim.c. Both diagnostics coexist in the resulting binary.
# Production restore/build/restore is NEVER touched by this script.
# Re-run safe: re-copies the H2 test tree, re-applies the patch, recompiles
# only libusb_shim.c, relinks.
set -e
R=~/workspace/retasuvm/restore
H=~/workspace/retasuvm/tools/henge/Henge-main/third_party
SB=$R/build_test_kc
TB=$R/build_test_clamp

echo "== copy H2 test build tree -> $TB (KC_DELAY_SEC diagnostic preserved via obj/idr/recovery.o)"
rm -rf "$TB"
mkdir -p "$TB"
cp -r "$SB/obj" "$SB/config" "$SB/libzip-build" "$SB/src_patched" "$TB/"
cp "$SB"/*.a "$TB/" 2>/dev/null || true
cp "$SB/restore.prod-20261128" "$TB/restore.prod-20261128"
cp "$SB/restore" "$TB/restore.h2-20261201"
ls -la "$TB/restore.prod-20261128" "$TB/restore.h2-20261201"

echo "== patch libusb_shim.c: clamp floor 3600000 -> 14400000 ms (DIAGNOSTIC ONLY)"
cp "$R/libusb_shim.c" "$TB/src_patched/libusb_shim.c.orig"
cp "$R/libusb_shim.c" "$TB/src_patched/libusb_shim.c"
python3 - "$TB/src_patched/libusb_shim.c" <<'EOF'
import sys
path = sys.argv[1]
src = open(path).read()
old = """/* The emulated guest answers at interpreter speed; caller timeouts sized for
   real hardware (100-5000 ms) expire spuriously. Enforce a 30 s floor on sync
   transfers (timeout 0 keeps its libusb meaning of no timeout). */
static unsigned int clamp_timeout(unsigned int timeout) {
    return (timeout && timeout < 3600000) ? 3600000 : timeout;
}"""
assert old in src, "clamp_timeout anchor not found in libusb_shim.c"
assert "14400000" not in src, "patch already applied?"
new = """/* The emulated guest answers at interpreter speed; caller timeouts sized for
   real hardware (100-5000 ms) expire spuriously. Enforce a floor on sync
   transfers (timeout 0 keeps its libusb meaning of no timeout).
   DIAGNOSTIC ONLY -- KernelCache wall clamp test (2026-12-01). NOT a fix.
   Floor raised 3600000 ms (60 min) -> 14400000 ms (4 h): desk analysis
   (tests/logs/kernelcache_buffer_bound_20261201.md) proved the guest hashes
   a >46 MB buffer after the KernelCache initiate (ramdisk-scale, ~1.36B
   instructions, ~136 min at the observed pace), so the 60-minute floor
   fired mid-work. This build lets a cycle that reaches KernelCache give
   the guest time to finish. */
static unsigned int clamp_timeout(unsigned int timeout) {
    return (timeout && timeout < 14400000) ? 14400000 : timeout;
}"""
src = src.replace(old, new, 1)
open(path, "w").write(src)
print("patched OK")
EOF

echo "== compile libusb_shim.c (same flags as build.sh)"
CFLAGS="-O2 -w -DHAVE_CONFIG_H -I$TB/config -I$H"
INC5="-I$H/libplist/include -I$H/libimobiledevice-glue/include -I$H/libusbmuxd/include -I$H/libimobiledevice -I$H/libimobiledevice/include"
INC6="$INC5 -I$H/libtatsu/include -I$H/curl_include -I$TB/libzip-build -I$H/libzip/lib -I$H/libusb-1.0 -I$H/libirecovery/include"
gcc $CFLAGS $INC6 -I$R -c "$TB/src_patched/libusb_shim.c" -o "$TB/obj/libusb_shim.o"
echo "libusb_shim.o compiled: 0 errors (set -e would have stopped otherwise)"

echo "== relink test binary"
gcc -O2 -o "$TB/restore" "$TB/obj/main_restore.o" "$TB/obj/install.o" "$TB/obj/libusb_shim.o" "$TB/obj/usb_host.o" "$TB/obj/vusb_socket.o" \
  -Wl,--start-group "$TB"/obj/idr/*.o "$TB"/obj/irecv/*.o "$TB"/obj/muxdaemon/*.o \
  "$TB/libimobiledevice.a" "$TB/libtatsu.a" "$TB/libusbmuxd.a" "$TB/libimobiledevice-glue.a" "$TB/libplist.a" "$TB/libzip-build/lib/libzip.a" \
  -Wl,--end-group -l:libcurl.so.4 -lssl -lcrypto -lz -lbz2 -lpthread -lm -ldl
echo "== built $TB/restore"
ls -la "$TB/restore" "$TB/restore.prod-20261128" "$TB/restore.h2-20261201"
md5sum "$TB/restore" "$TB/restore.prod-20261128" "$TB/restore.h2-20261201"
echo "KC_DELAY_SEC strings count (H2 diagnostic must still be present):"
strings "$TB/restore" | grep -c KC_DELAY_SEC
echo "new clamp constant 14400000 = 0xDBBA00 in libusb_shim.o disassembly:"
objdump -d "$TB/obj/libusb_shim.o" | grep -ci dbba00 || true
