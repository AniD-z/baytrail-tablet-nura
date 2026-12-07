# initramfs surgery

These files modify the Nura/pmOS initramfs (a gzip cpio archive) so the tablet
boots hands-off, forever:

| File | What it does |
|---|---|
| `98-fsck-repair.sh` | hooks-extra hook: runs `e2fsck -f -y` on the root (by fs label) BEFORE init's own check, so a damaged fs never triggers the "press keys to boot" prompt. |
| `99-fstab-fix.sh` | hooks-extra hook: keeps the /boot fstab line in sync with ESP presence — ESP broken ⇒ line commented ⇒ no emergency mode. |
| `init_functions.sh.patched` | The stock `init_functions.sh` with three changes: (1) configfs mount no longer errors (mkdir + `|| true`), (2) the ext fsck branch runs `e2fsck -f -y` as a repair pass when `e2fsck -p` returns ≥ 4, (3) the "filesystem needs manual repair" block is a BOUNDED 10 s wait that boots anyway. |

## Repack procedure

```sh
# from inside a copy of the extracted initramfs tree:
# hooks go into hooks-extra/ (executable, plain sh, failures non-fatal)
cp 98-fsck-repair.sh 99-fstab-fix.sh hooks-extra/
# or replace the stock source file:
cp init_functions.sh.patched init_functions.sh
# repack:
find . -print0 | cpio --null -o -H newc | gzip -9 > ../initramfs.new
```

## Two field caveats

1. **Verify the copy actually flushed** — a first deploy silently booted the
   OLD initramfs because a hash-verified cache read is not a disk read.
   Recopy and re-verify on the destination media.
2. **Match partitions by fs UUID/label, never mmc names** — with no USB
   attached the eMMC can enumerate as mmcblk2 and a name-based wait burns its
   full timeout on every boot.

## REINJECT AFTER EVERY KERNEL UPDATE

`apk upgrade` regenerates the initramfs via mkinitfs and wipes BOTH the
hooks-extra dir and the init_functions.sh patch. Keep these sources; re-apply
them (or repack from the patched source) after any kernel update. Full
procedure: docs/04-first-boot-hardening.md.