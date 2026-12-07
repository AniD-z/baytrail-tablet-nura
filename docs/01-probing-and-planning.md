# 01 — Probing the device and planning the install

Never trust the spec sheet. A 30-second adb probe decides everything: the wifi
chip (the single biggest decision driver), the true eMMC size, the real RAM,
and the UEFI bitness.

## One probe call

```sh
adb shell 'cat /proc/meminfo | head -3; grep -E "model name" /proc/cpuinfo | sort -u; cat /proc/partitions; lsmod | head; df -h /data /system; getprop ro.product.model; getprop ro.product.device'
```

What each line tells you:

- `lsmod` — the wifi chip. **Out-of-tree Realtek (RTL8723BS/RTL8723BU) is the
  pain driver** on mainline Linux; on the Nura LTS kernel it is in-tree
  (`CONFIG_RTL8723BS=m` + firmware in `/lib/firmware/rtlwifi`) — verify per
  image instead of trusting folklore.
- `/proc/partitions` — the true eMMC size: `mmcblk0` blocks × 1024. Listings
  lie (this unit claims 32 GB, measures 15,155,200 KiB ≈ 14.5 GiB).
- `/proc/meminfo` — real usable RAM (2 GB stick ≈ 1.84 GiB).
- `ro.product.device` — the white-label board id (here `inet_alc5651`, sold as
  Datamini TWG10 and under many other brands). Search it + `ro.product.model`
  to find the same board under other names.

## Identify the board

- `ro.product.device` (e.g. `inet_alc5651`) is the fingerprint. These boards
  (inet, Datamini, ODYS, ITworks…) are resold under many brands with the same
  guts.
- Read the SoC from the dtb/kernel, not from `uname -m`: on ARM units check the
  dtb filenames in `/boot` (qcom-msm8909-* = Snapdragon 210, qcom-msm8916-* = 410).
- UEFI bitness: `fw_platform_size` from the UEFI shell, or `file bootx64.efi`
  on the stock ESP (PE32+ x86-64 = 64-bit UEFI). **Baytrail units ship both
  variants** — the generic x86_64 image boots 64-bit UEFI directly; 32-bit
  UEFI units need a bootia32.efi path (Arch/Fedora ship it, recent Debian
  handles it).

## pmOS/Nura status

- postmarketOS renamed to **Nura** (2026). Images:
  `images.nura.eco/bpo/v26.06/generic-x86_64/<ui>/`, wiki at `wiki.nura.eco`,
  download page `nura.eco/download`. Stable line: v26.06.
- **No device package exists** for these white-label Baytrail boards →
  `generic-x86_64` is the only route. That means: prebuilt images, no on-device
  installer (`pmbootstrap install --sdcard` or the adb/dd path in docs/03),
  and every board-specific item (wifi verify, audio UCM, boot entry) is manual
  work.
- Closest working same-SoC port to use as a playbook: **ODYS WinPad X9
  (odys-winpad-x9)** via generic-x86_64.
- Bay Trail chipset wiki page: mainline works for storage/USB/display/GPU/
  audio/video/suspend; camera broken.

## Image selection

- Console build (`*-console-generic-x86_64-lts.img.xz`) is the headless,
  lightest option — right call for a server/media box. ~1.2 GB xz, ~2.5 GB
  raw.
- Default creds on Nura images: `user` / `147147`. Root is locked; sshd is
  preset-disabled. Plan your access path before you flash (docs/02 injects
  both into the image).
- Eng Android builds (`ro.debuggable=1`) give **`adb root` = uid 0** — the
  whole button-free flash in docs/03 depends on it. Check yours before
  planning around volume-button dances.

## Component map for the TWG10 / inet_alc5651

| Component | Chip | Notes |
|---|---|---|
| WiFi | RTL8723BS (SDIO) | Nura LTS kernel has it; verify per image |
| Audio | Realtek ALC5651 | SOF bytcr-rt5651; needs pulse fixes (docs/05) |
| Touch | Atmel maXTouch | mainline OK; this unit's panel is dead → headless |
| BT | Broadcom (bcm_bt_lpm) | partial |
| Camera | atomisp | dead, no option |
| GPU | Intel Gen7 i915 | works incl. 3D accel |
| Charger | AXP288 | see docs/07 — the DC barrel jack is dead on this unit |

## Expected manual work (honest list)

- wifi driver verification or USB dongle fallback
- audio UCM / pulse tuning
- suspend C-state freeze (kernel bugzilla 109051; `intel_idle.max_cstate`)
- UEFI boot entry / startup.nsh chain (docs/03)
- Nura default-deny firewall (docs/04)