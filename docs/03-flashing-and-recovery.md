# 03 — Flashing over adb (no fastboot, no buttons)

For eng builds (`adb root` = uid 0): whole-disk Linux image, no fastboot, no
pmbootstrap needed for prebuilt images.

## 0. Back up first

```sh
adb exec-out "dd if=/dev/block/mmcblk0pN bs=1048576 2>/dev/null" > file.img
```

for the ESP / factory / config partitions + the first 2 MB (GPT). Old toybox
`dd` rejects `bs=1M` — always numeric blocks. `sha256sum` lives in
`/system/xbin`. Partition map reference: `probe/device-partitions.txt`.

## 1. Stage, then dd locally — never stream

**Phase 1 — stage on /data/local/tmp:** `adb push` the write region (first N
bytes of the image), then on-device `sha256sum` must equal the local hash. A
USB drop here is harmless and retryable — that is the point of staging.

**Phase 2 — ONE adb shell invocation** containing dd + sync + drop_caches +
read-back hash verify. From the moment dd overwrites old `/system`, no new
binary can exec: every later `adb shell` returns EMPTY output, and pipes mask
exit codes so `set -e` never fires. `adb shell echo hi` printing nothing =
device binaries dead.

```sh
adb shell 'dd if=/data/local/tmp/region1.bin of=/dev/block/mmcblk0 bs=1048576; \
  dd if=/data/local/tmp/tail.bin of=/dev/block/mmcblk0 bs=512 seek=30310367; \
  sync; echo 3 > /proc/sys/vm/drop_caches; sync; \
  dd if=/dev/block/mmcblk0 bs=1048576 count=2535 2>/dev/null | /system/xbin/sha256sum; \
  dd if=/dev/block/mmcblk0 bs=512 skip=30310367 count=33 2>/dev/null | /system/xbin/sha256sum'
```

`scripts/flash.sh` is the exact, verified version with expected hashes.

Safety rules:

- Staging on /data is safe against page-cache staleness only because the
  source region (old p13, LBAs > 3.4 GB) never overlaps the write region
  (≤ 2.53 GB) — compute the overlap from /proc/partitions before assuming it
  on a different layout.
- Write the backup-GPT tail in the SAME invocation or it is lost when the
  shell dies.
- Shell dead with dirty pages outstanding: force a flush by `adb push`ing a
  ≥ 500 MB file (push = adbd sync service, needs no shell binaries), then
  `adb reboot` (also shell-free).

## 2. Recovery: partition entries missing/wiped

If `wait_root_partition` times out into the pmOS debug shell ("run
pmos_continue_boot"), the kernel is up. Diagnose:

```sh
ls /sys/block          # eMMC enumerated? can appear as mmcblk1 with a stick attached
blkid                  # PTTYPE=gpt but no p1/p2 nodes = entries area dead, header fine
```

Recreate the table in the shell — `parted` ships in the pmOS initramfs:

```sh
parted -s /dev/mmcblk1 mktable gpt
parted -s --align none /dev/mmcblk1 unit s mkpart ESP fat32 2048s 999423s
parted -s --align none /dev/mmcblk1 unit s mkpart pmOS_root ext2 999424s <last-sector>s
parted -s /dev/mmcblk1 set 1 esp on
pmos_continue_boot
```

`--align none` + `unit s` forces exact placement (parted's default snaps start
sectors). If `pmos_continue_boot` then sits silent, it is likely the first-boot
resize — give Atom-class eMMC ~10 silent minutes before declaring a hang; the
ext4 journal protects data across a forced power cycle mid-resize.

## 3. The boot chain: Insyde UEFI pins partition GUIDs

The stock "EFI Embedded MMC" boot entry embeds the OLD ESP partition GUID — a
fresh GPT with new GUIDs breaks it and UEFI falls through to the Internal EFI
Shell. **Validated fix, no NVRAM/bcfg edits, no brick risk:**

```
Internal EFI Shell → auto-runs startup.nsh from the first mapped FAT FS →
\EFI\BOOT\BOOTX64.EFI → systemd-boot → Nura
```

`configs/startup.nsh` (with FS0:/FS1:/FS2: fallback lines) lives on the eMMC
ESP. Write it with the rest of the ESP file set: `EFI/BOOT/BOOTX64.EFI`
(+ BOOTIA32), `loader/entries/pmos.conf`, `vmlinuz-lts`, `initramfs`,
`amd-ucode.img`, `intel-ucode.img`.

### USB-stick rescue (validated)

- Insyde refuses **superfloppy** sticks (FAT volume spanning the whole device,
  no MBR partition — Windows mounts them happily, so detect with
  `Get-Partition`, not drive letter). Fix: `diskpart clean` + `create
  partition primary` + `format fs=fat quick` + `active` (elevated).
- The Internal EFI Shell auto-runs `startup.nsh` after its 1-second countdown
  — put the FS0: line on the stick and it boots with NO keyboard. That is the
  only way in on a one-USB-port tablet; swap the stick for a keyboard only
  after the initramfs is up (kernel + initramfs load fully into RAM).
- Strip `quiet splash` from the stick's pmos.conf for a visible console on
  HDMI (`configs/pmos.conf.recovery` is the debug variant — it also carries
  `systemd.debug_shell=tty2`, a passwordless root console on tty2; recovery
  only, remove for production).
- Copy via `Copy-Item \\wsl.localhost\<distro>\... E:\` and re-verify every
  file hash on the stick — the same 9p rules apply.

### Initramfs partition logic

Root is found by ext4 fs UUID (`pmos_root_uuid`); a missing boot partition is
non-fatal — root still mounts. `/etc/fstab` mounts /boot by FAT serial
(`UUID=E540-4BE6` style) — see docs/04 for the self-heal hooks that keep this
from ever dropping you to emergency mode.

## 4. The Nura boot quirks that will bite

- `/boot` fstab line with an empty/missing ESP → `boot.mount` fails → systemd
  drops to EMERGENCY MODE. Ctrl+D continues the boot (wifi + sshd still come
  up). Permanent fix: match the ESP FAT serial exactly (`mkfs.vfat -n pmOS_boot
  -i E5404BE6`) or the self-heal hook in docs/04.
- **After first boot, on the tablet:** write the eMMC ESP (`mkfs.vfat -n
  pmOS_boot -i <SERIAL> /dev/mmcblkXp1`), copy the boot file set from the
  stick, un-comment the /boot fstab line. Then kernel updates flow
  end-to-end: `apk add` of anything kernel-touching runs mkinitfs +
  boot-deploy and deploys to the mounted ESP automatically.
- scp over RTL8723BS wifi dies instantly on large files while small ssh
  commands work. Stream medium payloads through the exec channel
  (`ssh root@ip 'cat > /root/file' < localfile`); for big payloads use the
  USB-A port (xhci works under Linux) and a FAT stick.