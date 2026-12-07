#!/bin/sh
# Build flash artifacts: expanded-GPT image, region1 (first 2.53GB), tail GPT, hashes.
set -e
cd "$HOME/twg10/img"
EMMC_BYTES=15518924800   # 15155200 KiB per /proc/partitions

echo "--- e2fsck root slice (read-only sanity)"
R="$HOME/yogatab/usbdrv/xroot"
bwrap --bind "$R" / --dev /dev --proc /proc --tmpfs /tmp \
  --bind "$HOME/twg10" /w --chdir /w/img --unshare-user --uid 0 --gid 0 \
  --setenv PATH /usr/bin:/bin:/usr/sbin:/sbin \
  sh -c 'e2fsck -fy root.img 2>&1 | tail -3; echo "exit=$?"'

echo "--- expand image to eMMC size + move backup GPT"
truncate -s "$EMMC_BYTES" flash.img
bwrap --bind "$R" / --dev /dev --proc /proc --tmpfs /tmp \
  --bind "$HOME/twg10" /w --chdir /w/img --unshare-user --uid 0 --gid 0 \
  --setenv PATH /usr/bin:/bin:/usr/sbin:/sbin \
  sh -c 'sgdisk -e flash.img && sgdisk -p flash.img | tail -6'

echo "--- splice new rootfs back (sector 999424)"
dd if=root.img of=flash.img bs=512 seek=999424 conv=notrunc status=none

echo "--- extract regions"
head -c 2658140160 flash.img > region1.bin
tail -c 16896 flash.img > tail.bin
ls -la region1.bin tail.bin

echo "--- hashes (for on-device verify)"
sha256sum region1.bin tail.bin | tee hashes.txt
echo "--- tail sector count check"
$(( $(stat -c%s tail.bin) / 512 )) sectors
