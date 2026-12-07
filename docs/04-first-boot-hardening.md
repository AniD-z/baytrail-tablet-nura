# 04 — First boot and hardening

After the flash, boot is: Internal Shell → startup.nsh → systemd-boot → Nura.
First boot runs a partition resize — give it ~10 silent minutes.

## Getting in

- sshd was injected into the image (docs/02): `ssh root@<ip>` with your key.
- Console login `user` / `147147` (root is locked by design).
- If sshd is somehow not active: `rc-update add sshd default && rc-service sshd start`.

## The default-DENY firewall (the #1 "it doesn't work" trap)

Nura console images ship an nftables ruleset that accepts only lo, established,
ICMP, DHCP, DNS and SSH — **everything else is silently dropped**. A service
that starts fine is still unreachable from the LAN, and from your PC it looks
exactly like a dead listener.

Signature: `curl 127.0.0.1:<port>` on the device returns 200, LAN curls time
out (no RST — it's a drop, not a refusal).

Fix: a drop-in file in `/etc/nftables.d/` (each adds rules to
`table inet filter chain input`), then `nft -f /etc/nftables.nft` (drop-ins
persist across reboots). Examples in `configs/nftables/`:

```nft
# 52_kodi.nft — Kodi from LAN (adjust subnet to yours)
table inet filter {
  chain input {
    iifname "wlan*" ip saddr 192.168.29.0/24 tcp dport { 8080, 9090 } accept comment "Kodi webserver + JSON-RPC from LAN"
    iifname "wlan*" ip saddr 192.168.29.0/24 udp dport 9777 accept comment "Kodi event server from LAN"
    ip daddr 224.0.0.251 udp dport 5353 accept comment "mDNS for zeroconf discovery"
  }
}
```

A LAN-side 200 is the ONLY proof a service is reachable — localhost success
proves nothing.

## Wifi and DNS

- RTL8723BS works on the Nura LTS kernel (in-tree + firmware). Verify per
  image: `zcat /proc/config.gz | grep RTL8723BS`, `ls /lib/firmware/rtlwifi`.
  Any other RTL8723BS device (Compute Stick, CHIP, many Atom tablets) gets the
  same behavior.
- DNS: the ISP (Jio) poisons `api.themoviedb.org` with a dead answer — pin a
  real resolver (AdGuard) per connection:
  `nmcli con mod <name> ipv4.dns <ip> ipv4.ignore-auto-dns yes ipv6.ignore-auto-dns yes`
  (note: `ipv6.dns` rejects IPv4 addresses and aborts the whole modification).

## /boot fstab + ESP: self-heal so boot never blocks

`/etc/fstab` mounts /boot by FAT serial (`UUID=E540-4BE6`). Empty/missing ESP
→ emergency mode. The initramfs hook `initramfs/99-fstab-fix.sh` keeps the
line in sync automatically: ESP present → active; ESP broken → commented. Boot
can no longer drop to emergency.

## The "I must press random keys to boot" loop (fixed)

The symptom: keyboard-less tablet sits at the splash forever; mashing
Left-Shift / Volume-Up lets it boot. Root cause:

1. Every unclean shutdown (power kill, charging loop) sets the ext4
   `needs_full_check` flag.
2. The initramfs `check_filesystem()` runs `e2fsck -p`, which REFUSES preen on
   such a filesystem (`rc ≥ 4`, "Please run 'e2fsck -f' first") → `status=fail`.
3. The fail block waits **forever** for a keypress that a keyboard-less tablet
   never delivers.

Three fixes (all in `initramfs/`):

- **`98-fsck-repair.sh`** — a hooks-extra hook that runs `e2fsck -f -y` on the
  root (by fs label, never by mmc name — numbering shifts) BEFORE init's own
  check, so the flag is cleared first. Clean boots are instant (no `-f` was
  the original bug — the forced check is what clears the flag).
- **`init_functions.sh.patched`** — the initramfs source with two changes:
  the ext branch now runs `e2fsck -f -y` as a repair pass when `-p` returns
  ≥ 4, and the fail block is a **bounded 10-second wait** that boots anyway.
- Cosmetic: the `mount: mounting configfs on /sys/kernel/config failed` error
  is fixed with `mkdir -p $(dirname $CONFIGFS) || true`.

### Repacking the initramfs

The image initramfs is a gzip cpio: `unxz`/`gunzip` + `cpio -idm`, drop
executables into `hooks-extra/` (they run via plain `sh` before
`wait_root_partition`; hook failures are non-fatal), or patch
`init_functions.sh`, then repack:
`find . -print0 | cpio --null -o -H newc | gzip -9`.

Two field caveats:

- Verify the stick copy actually flushed — a first deploy silently booted the
  OLD initramfs (hash-verified cache reads are not disk reads). Recopy and
  re-verify.
- Hooks that wait on mmc names are fragile — with no USB attached the eMMC can
  enumerate as mmcblk2 and the wait burns its full timeout every boot. Match
  partitions by fs UUID/label.

**REINJECT AFTER EVERY KERNEL UPDATE:** `apk upgrade` regenerates the
initramfs via mkinitfs and wipes BOTH the hooks-extra dir AND the
init_functions.sh patch. Keep the patched sources; re-apply or accept the
stock initramfs (fstab is fixed on disk; Ctrl+D at an emergency prompt still
gets wifi+sshd up).

## Kernel cmdline (final, production)

`configs/pmos.conf.prod`:

```
options quiet plymouth.enable=0 fbcon=nodefer pmos.force-partition-resize psi=1 pmos_boot_uuid=E540-4BE6 pmos_root_uuid=... pmos_rootfsopts=defaults
```

- `plymouth.enable=0` + `fbcon=nodefer` — kills the plymouth/fbcon DRM-master
  fight that blanks the screen under weston (docs/05). Both apply to ANY
  Baytrail i915 box running a compositor.
- Recovery sticks use `configs/pmos.conf.recovery` (adds
  `systemd.debug_shell=tty2` — passwordless root console on tty2; remove for
  production, it is a backdoor).

## Verified boot health

```sh
journalctl -b | grep -iE "ordering cycle|deleted"   # must be empty
systemctl list-units --state=failed                  # empty
```