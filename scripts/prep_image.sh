#!/bin/sh
# Assemble prepared TWG10 flash image from stock Nura image.
# Lean: reuse Claude's rootfs slice + xroot toolchain. No sudo needed.
set -e
cd "$HOME/twg10/img"

# payload files
mkdir -p payload
cp "$HOME/.ssh/id_ed25519.pub" payload/authorized_keys
printf 'twg10\n' > payload/hostname
cp "$HOME/yogatab/wifi.nmconnection" payload/home.nmconnection
chmod 600 payload/home.nmconnection

R="$HOME/yogatab/usbdrv/xroot"
bwrap --bind "$R" / --dev /dev --proc /proc --tmpfs /tmp \
  --bind "$HOME/twg10" /w --chdir /w/img --unshare-user --uid 0 --gid 0 \
  --setenv PATH /usr/bin:/bin:/usr/sbin:/sbin \
  sh -c '
set -e
d() { debugfs -R "$1" root.img 2>/dev/null; }

# 1) enable sshd (image ships it preset-disabled)
debugfs -w -R "symlink /etc/systemd/system/multi-user.target.wants/sshd.service /usr/lib/systemd/system/sshd.service" root.img

# 2) root ssh key
debugfs -w -R "mkdir /root/.ssh" root.img
debugfs -w -R "write payload/authorized_keys /root/.ssh/authorized_keys" root.img
debugfs -w -R "sif /root/.ssh mode 040700" root.img
debugfs -w -R "sif /root/.ssh/authorized_keys mode 0100600" root.img
debugfs -w -R "sif /root/.ssh/authorized_keys uid 0" root.img
debugfs -w -R "sif /root/.ssh/authorized_keys gid 0" root.img

# 3) hostname
debugfs -w -R "rm /etc/hostname" root.img
debugfs -w -R "write payload/hostname /etc/hostname" root.img
debugfs -w -R "sif /etc/hostname mode 0100644" root.img

# 4) timezone
debugfs -w -R "rm /etc/localtime" root.img
debugfs -w -R "symlink /etc/localtime /usr/share/zoneinfo/Asia/Kolkata" root.img

# 5) wifi keyfile
debugfs -w -R "write payload/home.nmconnection /etc/NetworkManager/system-connections/home.nmconnection" root.img
debugfs -w -R "sif /etc/NetworkManager/system-connections/home.nmconnection mode 0100600" root.img
debugfs -w -R "sif /etc/NetworkManager/system-connections/home.nmconnection uid 0" root.img
debugfs -w -R "sif /etc/NetworkManager/system-connections/home.nmconnection gid 0" root.img

# verify
echo "=== VERIFY ==="
d "ls -l /etc/systemd/system/multi-user.target.wants" | grep sshd
d "ls -l /root/.ssh"
d "cat /root/.ssh/authorized_keys" | cut -c1-20
d "cat /etc/hostname"
d "stat /etc/localtime" | grep -E "Type|Size"
d "ls -l /etc/NetworkManager/system-connections"
'
