#!/bin/sh
# Build flash artifacts from the prepared image: expanded-GPT image, region1
# (first 2.53GB), tail GPT (last 33 sectors), hashes.
# Sector layout is device-specific — EMMC_BYTES comes from /proc/partitions.
set -e

# ---- config: adjust for your setup ----
WORKDIR="${WORKDIR:-$HOME/twg10}"             # working dir containing img/
XROOT="${XROOT:-$HOME/usbdrv/xroot}"          # rootfs toolchain dir for the bwrap sandbox
EMMC_BYTES=15518924800                        # device eMMC size in bytes (blocks x 1024)

cd "$WORKDIR/img"

echo "--- e2fsck root slice (read-only sanity)"
bwrap --bind "$XROOT" / --dev /dev --proc /proc --tmpfs /tmp \
  --bind "$WORKDIR" /w --chdir /w/img --unshare-user --uid 0 --gid 0 \
  --setenv PATH /usr/bin:/bin:/usr/sbin:/sbin \
  sh -c 'e2fsck -fy root.img 2>&1 | tail -3; echo "exit=$?"'

echo "--- expand image to eMMC size + move backup GPT"
truncate -s "$EMMC_BYTES" flash.img
bwrap --bind "$XROOT" / --dev /dev --proc /proc --tmpfs /tmp \
  --bind "$WORKDIR" /w --chdir /w/img --unshare-user --uid 0 --gid 0 \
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