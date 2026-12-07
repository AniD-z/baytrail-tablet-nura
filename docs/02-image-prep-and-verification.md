# 02 — Image prep and verification

The whole flash depends on one idea: **verify every byte that crossed
`/mnt/c`**. WSL reads the Windows filesystem through 9p, and large transfers
corrupt silently. A corrupted intermediate looks identical to a good one until
the tablet won't boot.

## Verify the download

```sh
curl -sL -o nura.img.xz  https://images.nura.eco/bpo/v26.06/generic-x86_64/console/<build>/<file>.img.xz
curl -sL -o nura.img.xz.sha256 <...>.sha256
sha256sum nura.img.xz            # compare against the .sha256 content directly
unxz -k nura.img.xz
```

`sha256sum -c` breaks when the local filename differs from the published one —
compare outputs instead.

## Structural verification (the gates)

Hashing your own copy proves nothing when the reference read is the same
corrupted one. Verify STRUCTURALLY:

```sh
sgdisk -p flash.img                  # GPT must read
e2fsck -n <extracted-root-slice>     # every extracted slice clean
mdir -i <fat-slice> ::/              # ESP must list files
```

Zero-filled or short slices = re-read from the original. Extract slices with
`dd bs=1M iflag=fullblock` (bs=512 over 9p is glacial); read each critical
slice twice and require identical hashes.

## Inject first-boot access (no sudo needed)

Nura console images ship sshd **preset-disabled** and the root password
**locked**. Console login is impossible — SSH key auth is the only way in. Both
fixes go into the ext4 root slice with `debugfs`:

```sh
debugfs -w -R "symlink /etc/systemd/system/multi-user.target.wants/sshd.service /usr/lib/systemd/system/sshd.service" root.img
debugfs -w -R "mkdir /root/.ssh" root.img
debugfs -w -R "write authorized_keys /root/.ssh/authorized_keys" root.img
debugfs -w -R "sif /root/.ssh mode 040700" root.img
debugfs -w -R "sif /root/.ssh/authorized_keys mode 0100600" root.img
debugfs -w -R "sif /root/.ssh/authorized_keys uid 0" root.img
debugfs -w -R "sif /root/.ssh/authorized_keys gid 0" root.img
# hostname, timezone, wifi keyfile — same pattern
```

`scripts/prep_image.sh` does all of this end-to-end inside a bwrap sandbox
with a rootfs toolchain (no host sudo). Then **`e2fsck -fy` MUST exit clean**
before the slice goes back into the image.

Wifi keyfile (`/etc/NetworkManager/system-connections/<name>.nmconnection`,
mode 0600): see `configs/NetworkManager/home.nmconnection.example`.

## Match the image to the real eMMC

```sh
truncate -s <blocks × 1024> flash.img   # from /proc/partitions, e.g. 15518924800
sgdisk -e flash.img                     # move backup GPT to the real end
sgdisk -p flash.img                     # GATE: every partition row must still list
```

`sgdisk -e` can silently wipe the partition ENTRIES and regenerate the disk
GUID — if `Total free space` ≈ whole disk after it, the entries are gone and
the device will drop to the initramfs debug shell with no `mmcblkXpN` nodes.
Fix before flashing (recovery in docs/03).

Root slice: `dumpe2fs -h` must show an ext4 UUID equal to `pmos_root_uuid` in
the loader entry (`configs/pmos.conf.prod`), or the initramfs never finds
root. Re-verify against the FINAL image right before it goes to the device.

`scripts/build_artifacts.sh` assembles all of this: expanded image, `region1`
(first 2.53 GB = GPT + ESP + root), `tail.bin` (last 33 sectors = backup GPT),
and the hashes you verify on-device during the flash.