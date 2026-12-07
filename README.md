# Baytrail Tablet → Nura (postmarketOS)

End-to-end, field-tested revival of a 2014–15 Intel Baytrail Android tablet as a
**Nura (postmarketOS)** box: flashing the internal eMMC without fastboot,
making the boot chain survive anything, and turning it into a Kodi media player
+ Moonlight game-streaming appliance on a portrait-native panel.

Validated on a **Datamini TWG10** (board `inet_alc5651`, Atom Z3735F, 2 GB RAM,
dead touchscreen) — December 2026. Everything here is the working, verified
result of that build, not a theory.

Applies to the whole white-label Baytrail family: ODYS WinPad X9, ITworks
TW891, Acer S1002, Dell Venue 8 Pro, and every other "Intel inside" Android
tablet from that era. The ARM-tablet companion findings (Lenovo Yoga Tab 3 8,
msm8909) live in [docs/08-other-tablets-yogatab.md](docs/08-other-tablets-yogatab.md).

## Device class

| Component | Typical part | Linux status |
|---|---|---|
| CPU | Intel Atom Z3735F / Z3745 (Bay Trail), 64-bit | Works (SMP, freq, idle) |
| RAM | 2 GB DDR3L (~1.84 GiB usable) | — |
| eMMC | 16–32 GB (verify real size — listings lie) | Works |
| GPU | Intel Gen 7.5 (i915 / ValleyView) | Works incl. 3D + VAAPI hw decode |
| Display | 10.1" IPS, often **portrait-native** (800×1280) | Works (see rotation notes) |
| WiFi | RTL8723BS (SDIO) | Works on Nura LTS kernel (in-tree) |
| Audio | Realtek ALC5651 | Works after pulse fixes (see docs/05) |
| Touch | Atmel maXTouch | Works on most units; **this unit's is dead** |
| Camera | atomisp | Broken on every Linux option |
| Bluetooth | Broadcom | Partial at best |
| Charging | micro-USB / DC barrel | **Barrel jack can be dead hardware** (docs/07) |

UEFI bitness varies per unit — this one is **64-bit Insyde UEFI**, so the stock
`generic-x86_64` Nura image boots it directly. Check your unit before choosing
an image (`fw_platform_size` from the UEFI shell, or file the stock
`bootx64.efi`).

## Find your device by chip

Everything here is written against the chips, not the brand stickers. If your
device has any of these, the finding transfers:

| Chip | Devices that use it | Where it's covered |
|---|---|---|
| Intel Atom Z3735F/Z3745 (Bay Trail) | TWG10, ODYS WinPad X9, ITworks TW891, Acer S1002, Dell Venue 8 Pro, most 2014–15 white-label "Intel inside" tablets | whole repo |
| Intel i915 / ValleyView GPU | any Baytrail box with a compositor | docs/05, docs/06 |
| RTL8723BS (SDIO wifi) | TWG10, Intel Compute Stick, CHIP, many Atom tablets | docs/01, docs/04 |
| Realtek ALC5651 (bytcr-rt5651) | TWG10 + ALC5651 boards | docs/05 |
| Atmel maXTouch | TWG10, many Baytrail/ARM tablets | docs/01 |
| AXP288 PMIC/charger | TWG10, many Cherry Trail/Bay Trail boards | docs/07 |
| Qualcomm msm8909 (Snapdragon 210) | Lenovo Yoga Tab 3 8 (YT3-850M bamboolte) | docs/08 |
| SMB358/SMB3xx charger + pm8916 BMS | yogatab, msm8916/8909 boards | docs/08 |
| Insyde UEFI | TWG10 + a huge share of 2014–16 tablets | docs/03 |

## What this repo contains

```
docs/            step-by-step guides (probe → flash → harden → media box)
scripts/         the flash pipeline: prep_image.sh, build_artifacts.sh, flash.sh
initramfs/       initramfs self-heal hooks + patched initramfs source
configs/         verified systemd units, weston profiles, nftables, fstab, kernel cmdline
kodi-addons/     Kodi ↔ Moonlight switcher addons
tools/           device-side scripts (display profile switcher, stream switcher, power tuning, vt-keeper)
probe/           raw hardware probe data from the device
```

## Read the war stories first

The docs are organized as a path, but the value is in the traps. The ones that
cost real time:

1. **9p silently corrupts big files** — every byte that crosses `/mnt/c`
   (WSL ↔ Windows) needs structural verification, not just hashes of your own
   copy. One 2.5 GB image arrived with a 487 MB ESP of zeros. [docs/02](docs/02-image-prep-and-verification.md)
2. **The flash kills the device binaries mid-write** — after `dd` overwrites
   `/system`, every adb shell returns empty. The whole flash must happen in ONE
   shell invocation, staged first. [docs/03](docs/03-flashing-and-recovery.md)
3. **"I have to press random keys to boot"** — the classic `e2fsck -p` +
   `needs_full_check` loop. Fixed with a forced pre-check in the initramfs and
   a bounded wait. [docs/04](docs/04-first-boot-hardening.md)
4. **Nura ships a default-DENY firewall** — every new service looks dead from
   the LAN until you add an nftables drop-in. [docs/04](docs/04-first-boot-hardening.md)
5. **Plymouth vs fbcon vs weston DRM-master fight** — blank screen with
   `atomic: couldn't commit new state: Permission denied`; fixed at the kernel
   cmdline layer. [docs/05](docs/05-kodi-media-box.md)
6. **kiosk-shell gives keyboard focus to the last-mapped surface** — a whole
   service-ordering discipline follows from one weston fact.
   [docs/06](docs/06-dual-display-streaming.md)
7. **Two wayland connections number outputs differently** — Moonlight lands on
   the wrong screen no matter what you pin. Fix by connector *name*, not index.
   [docs/06](docs/06-dual-display-streaming.md)
8. **A process that stops its parent service's cgroup commits suicide** —
   switcher logic must live in its own systemd unit. [docs/06](docs/06-dual-display-streaming.md)

## Quick start

```sh
# 0. Prereqs: adb (Windows platform-tools), the device booted in Android with
#    adb root working (eng builds only), ~10 GB free on /mnt/c

# 1. Probe the device, pick the image (docs/01)
adb shell 'cat /proc/partitions; grep "model name" /proc/cpuinfo | sort -u; lsmod'

# 2. Download the Nura generic-x86_64 console image + .sha256, verify BOTH
#    (docs/02) — never trust a copy of a copy.

# 3. Prepare: inject sshd symlink + authorized_keys + wifi keyfile into the
#    rootfs with debugfs (no sudo), expand the GPT to the real eMMC size
scripts/prep_image.sh     # your paths/keys in here
scripts/build_artifacts.sh

# 4. Flash: stage region1.bin on /data, then one shell invocation does
#    dd + sync + verify (scripts/flash.sh)

# 5. Boot. Internal Shell → startup.nsh on the eMMC ESP is the whole boot
#    chain — no NVRAM edits, no brick risk (docs/03)

# 6. Harden: sshd, firewall drop-ins, wifi DNS, fsck self-heal hooks (docs/04)
```

## Final appliance state (the "what was it all for")

- Nura v26.06 console, kernel 6.18.65-lts, headless — boots standalone,
  self-heals fsck + fstab on every boot, never blocks on input
- **Kodi media box** on the rotated portrait panel (weston + kodi-wayland,
  VAAPI hw decode, remote control via Kore/JSON-RPC, LAN-only firewall rules)
- **HDMI hotplug**: monitor gets Kodi or Moonlight, panel becomes an ambient
  photo slideshow; unplug → everything back on the panel
- **Moonlight game streaming** from a Sunshine host, switched from inside Kodi
  via script addons; screen can never be left dead
- **Battery**: gentle charge profile for an always-plugged appliance (4.10 V
  float ≈ 85 % ceiling, anti-swell), re-applied on every plug event

RAM budget at idle: ~1.4 GB free of 1.84 GB.

## License

MIT — the scripts are your starting point, the docs are your map. Device
UUIDs, wifi PSKs and subnets in the configs are examples from the build —
change them for yours.