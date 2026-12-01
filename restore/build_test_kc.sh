#!/bin/bash
# H2 test build for the KernelCache wall (2026-11-28) — DIAGNOSTIC ONLY, not a fix.
# Builds a TEST restore binary in restore/build_test_kc/ from a copy of the
# production build tree, with a KC_DELAY_SEC env-var delay at the top of
# recovery_send_kernelcache() (see the patch comment in src_patched/recovery.c).
# Production restore/build/restore is NEVER touched by this script.
# Re-run safe: re-copies the production tree, re-applies the patch, recompiles
# only recovery.c, relinks.
set -e
R=~/workspace/retasuvm/restore
H=~/workspace/retasuvm/tools/henge/Henge-main/third_party
PB=$R/build
TB=$R/build_test_kc

echo "== copy production build tree -> $TB (production binary kept as restore.prod-20261128)"
rm -rf "$TB"
mkdir -p "$TB"
cp -r "$PB/obj" "$PB/config" "$PB/libzip-build" "$PB/src_patched" "$TB/"
cp "$PB"/*.a "$TB/" 2>/dev/null || true
cp "$PB/restore" "$TB/restore.prod-20261128"
ls -la "$TB/restore.prod-20261128"

echo "== apply KC_DELAY_SEC patch to test copy of recovery.c"
python3 - "$TB/src_patched/recovery.c" <<'EOF'
import sys
path = sys.argv[1]
src = open(path).read()
anchor = "int recovery_send_kernelcache(struct idevicerestore_client_t* client, plist_t build_identity)\n{\n\tconst char* component = \"RestoreKernelCache\";"
assert anchor in src, "anchor not found in recovery.c"
assert "KC_DELAY_SEC" not in src, "patch already applied?"
patch = """int recovery_send_kernelcache(struct idevicerestore_client_t* client, plist_t build_identity)
{
\tconst char* component = "RestoreKernelCache";
\t/* DIAGNOSTIC ONLY -- KernelCache wall H2 test (2026-11-28). NOT a fix.
\t   KC_DELAY_SEC=N sleeps N seconds of wall time before the KernelCache
\t   send starts, to test whether iBEC is still applying the device tree
\t   when the initiate arrives (timing race). Default 0 = production
\t   behaviour (no delay). Set only in the test build's environment. */
\t{
\t\tconst char *kc_delay_env = getenv("KC_DELAY_SEC");
\t\tlong kc_delay = kc_delay_env ? strtol(kc_delay_env, NULL, 10) : 0;
\t\tif (kc_delay > 0) {
\t\t\tlogger(LL_INFO, "KC_DELAY_SEC=%ld: delaying KernelCache send by %ld s (H2 diagnostic, not a fix)\\n", kc_delay, kc_delay);
\t\t\tsleep((unsigned int)kc_delay);
\t\t}
\t}
"""
src = src.replace(anchor, patch, 1)
open(path, "w").write(src)
print("patched OK")
EOF

echo "== compile recovery.c (same flags as build.sh)"
CFLAGS="-O2 -w -DHAVE_CONFIG_H -I$TB/config -I$H"
INC5="-I$H/libplist/include -I$H/libimobiledevice-glue/include -I$H/libusbmuxd/include -I$H/libimobiledevice -I$H/libimobiledevice/include"
INC6="$INC5 -I$H/libtatsu/include -I$H/curl_include -I$TB/libzip-build -I$H/libzip/lib -I$H/libusb-1.0 -I$H/libirecovery/include"
gcc $CFLAGS $INC6 -I$H/idevicerestore/src -DIDEVICERESTORE_NOMAIN -DPACKAGE_NAME='"idevicerestore"' -DPACKAGE_VERSION='"1.0.0-henge"' -c "$TB/src_patched/recovery.c" -o "$TB/obj/idr/recovery.o"
echo "recovery.o compiled: 0 errors (set -e would have stopped otherwise)"

echo "== relink test binary"
gcc -O2 -o "$TB/restore" "$TB/obj/main_restore.o" "$TB/obj/install.o" "$TB/obj/libusb_shim.o" "$TB/obj/usb_host.o" "$TB/obj/vusb_socket.o" \
  -Wl,--start-group "$TB"/obj/idr/*.o "$TB"/obj/irecv/*.o "$TB"/obj/muxdaemon/*.o \
  "$TB/libimobiledevice.a" "$TB/libtatsu.a" "$TB/libusbmuxd.a" "$TB/libimobiledevice-glue.a" "$TB/libplist.a" "$TB/libzip-build/lib/libzip.a" \
  -Wl,--end-group -l:libcurl.so.4 -lssl -lcrypto -lz -lbz2 -lpthread -lm -ldl
echo "== built $TB/restore"
ls -la "$TB/restore" "$TB/restore.prod-20261128"
md5sum "$TB/restore" "$TB/restore.prod-20261128"
strings "$TB/restore" | grep -c KC_DELAY_SEC
