#!/bin/sh
# TWG10 boot self-heal: keep the /boot fstab entry in sync with ESP presence.
# ESP present (FAT serial E540-4BE6)  -> ensure the /boot line is ACTIVE.
# ESP missing/broken                  -> ensure it is COMMENTED, so systemd
#                                        never drops to emergency mode.
# No mmc-name matching (numbering shifts), no sleeps (zero boot delay).
DEV=$(blkid --label pmOS_root 2>/dev/null)
[ -z "$DEV" ] && exit 0
mkdir -p /twg10fix
mount -t ext4 "$DEV" /twg10fix 2>/dev/null || exit 0
if [ -e /dev/disk/by-uuid/E540-4BE6 ]; then
    sed -i 's|^#UUID=E540-4BE6 /boot|UUID=E540-4BE6 /boot|' /twg10fix/etc/fstab
else
    sed -i 's|^UUID=E540-4BE6 /boot|#&|' /twg10fix/etc/fstab
fi
sync
umount /twg10fix
rmdir /twg10fix
