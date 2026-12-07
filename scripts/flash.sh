#!/bin/sh
# Write the staged image to the tablet's eMMC over adb, verify hashes, reboot.
# Region1 = sectors 0..5191679 (GPT+ESP+root). Tail = last 33 sectors (backup GPT at LBA 30310367).
# /data (old p13, LBA 3.42GB+) never touched -> staging file read stays valid.
# NOTE: the sector layout and expected hashes are device/build-specific —
# derive the layout from /proc/partitions and the hashes from build_artifacts.sh hashes.txt.
set -e

# ---- config: adjust for your setup ----
# adb binary: plain "adb" if on PATH, or a Windows path like /mnt/c/.../platform-tools/adb.exe
ADB="${ADB:-adb}"

s() { $ADB shell "$@" 2>&1 | tr -d '\r'; }

echo "=== pre: quiet Android writeback + sync"
s 'sync; echo 30000 > /proc/sys/vm/dirty_writeback_centisecs 2>/dev/null; sync'

echo "=== dd region1 (2.53GB eMMC->eMMC, ~1-2min)"
s 'dd if=/data/local/tmp/region1.bin of=/dev/block/mmcblk0 bs=1048576'

echo "=== dd tail GPT (33 sectors at end)"
s 'dd if=/data/local/tmp/tail.bin of=/dev/block/mmcblk0 bs=512 seek=30310367'

echo "=== sync + drop caches"
s 'sync; echo 3 > /proc/sys/vm/drop_caches; sync'

echo "=== verify region1 hash (expect: see hashes.txt)"
s 'dd if=/dev/block/mmcblk0 bs=1048576 count=2535 2>/dev/null | /system/xbin/sha256sum'

echo "=== verify tail hash (expect: see hashes.txt)"
s 'dd if=/dev/block/mmcblk0 bs=512 skip=30310367 count=33 2>/dev/null | /system/xbin/sha256sum'