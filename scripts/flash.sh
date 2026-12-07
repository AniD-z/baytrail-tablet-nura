#!/bin/sh
# TWG10: write staged image to eMMC, verify hashes, reboot.
# Region1 = sectors 0..5191679 (GPT+ESP+root). Tail = last 33 sectors (backup GPT at LBA 30310367).
# /data (old p13, LBA 3.42GB+) never touched -> staging file read stays valid.
set -e
A=/mnt/c/Users/KATANA/platform-tools/adb.exe
s() { $A shell "$@" 2>&1 | tr -d '\r'; }

echo "=== pre: quiet Android writeback + sync"
s 'sync; echo 30000 > /proc/sys/vm/dirty_writeback_centisecs 2>/dev/null; sync'

echo "=== dd region1 (2.53GB eMMC->eMMC, ~1-2min)"
s 'dd if=/data/local/tmp/region1.bin of=/dev/block/mmcblk0 bs=1048576'

echo "=== dd tail GPT (33 sectors at end)"
s 'dd if=/data/local/tmp/tail.bin of=/dev/block/mmcblk0 bs=512 seek=30310367'

echo "=== sync + drop caches"
s 'sync; echo 3 > /proc/sys/vm/drop_caches; sync'

echo "=== verify region1 hash (expect 4c8ca74e9222c11ec00bdc92b81ffbab8a4f6650306dea688dfd280d34fa3c1a)"
s 'dd if=/dev/block/mmcblk0 bs=1048576 count=2535 2>/dev/null | /system/xbin/sha256sum'

echo "=== verify tail hash (expect 517a7c30d5b705c7e5cbbde5310725c240cf88ea880948e5d8b2337e4bd6cb15)"
s 'dd if=/dev/block/mmcblk0 bs=512 skip=30310367 count=33 2>/dev/null | /system/xbin/sha256sum'
