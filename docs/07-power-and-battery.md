# 07 — Power and battery: charging quirks + anti-swell profile

Two different PMIC/charger chips across the two tablets — the findings are
per-chip, so check which one your board has before applying anything.

| Chip | Used in | Doc section |
|---|---|---|
| **AXP288** PMIC + charger | TWG10 (Baytrail) | below |
| **SMB358** (SMB3xx family) charger | Yoga Tab 3 8 / yogatab (msm8909) | docs/08 |
| pm8916 BMS (vm-bms) | msm8916/8909 boards | docs/08 |

## TWG10 / AXP288: the DC barrel jack is dead hardware

Measured on this unit: plugging the DC barrel jack **hard-kills the board
instantly** — no LED, no PMIC input, journal dies mid-line. Never use it.
Charging = wall charger → **micro-USB DIRECT only**.

And the micro-USB port's OTG/host mode (any converter/keyboard in it) blocks
the charge path — PMIC reports `online=1` while the battery still drains.
Looks like a driver bug; it's just host mode. Charge with the port in device
mode.

## AXP288: the 500 mA trickle default

The AXP288 charger defaults to a 500 mA input limit. For an always-plugged
appliance, that's a slow drain risk. The chip-level settings are VOLATILE —
they must be re-applied at every boot and every plug event.

`tools/power-tune` (the verified script):

```sh
C=/sys/class/power_supply/axp288_charger
echo 2000000 > "$C/input_current_limit"          # input cap 2A (adapter-rated)
echo 1000000 > "$C/constant_charge_current"      # 1A ≈ 0.13C on the 7900mAh pack = cool charging
echo 4100000 > "$C/constant_charge_voltage"      # 4.10V float ≈ 85% ceiling
```

Persisted two ways (`configs/systemd/twg10-power.service` +
`configs/udev/99-twg10-power.rules`): a oneshot at boot and a udev rule on
`axp288_charger` change (i.e. plug events) — the chip settings are volatile,
so both are required.

## The anti-swell rule (any tablet that lives plugged in 24/7)

Float/charge voltage capped ~4.10 V (≈80–85 % ceiling), input current matched
to the wall adapter, gentle charge current — re-applied automatically at boot
AND on plug events. Same principle on both chips: AXP288 here, SMB358 4.10 V
float on yogatab. Swelling is the standing concern for always-on devices —
apply the profile proactively, not on request.

## Cross-chip sanity checks

- `/sys/class/power_supply/*/online=1` + voltage still falling = detected but
  not charging. On AXP288 check host-mode first; on SMB358 check CHG_EN
  (docs/08).
- "Available" RAM is what matters on these 2 GB boxes, not buff/cache — the
  power profile costs ~0 MB, the compositor stack ~250 MB, and the appliance
  still idles at ~1.4 GB free.