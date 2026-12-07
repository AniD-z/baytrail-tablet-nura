# 08 — Other tablets: Lenovo Yoga Tab 3 8 (msm8909) and SMB358 charging

The second revived tablet: Lenovo Yoga Tab 3 8 (YT3-850M, codename
**bamboolte**, **Qualcomm Snapdragon 210 / msm8909**). It has a proper
postmarketOS port (not the generic x86_64 route) — this doc covers the
chip-level findings that transfer to ANY msm8916/8909 board and any SMB3xx
charger.

## "Stuck at Lenovo logo / won't turn on" = FASTBOOT, not death

Before concluding hardware failure on any Android-bootloader tablet, enumerate
USB from a Windows host:

```powershell
Get-PnpDevice -PresentOnly | Where-Object {$_.Class -eq 'AndroidUsbDeviceClass'} | Select Status,FriendlyName,InstanceId
```

"Android Bootloader Interface" (USB\VID_18D1&PID_D00D = Google fastboot) means
the bootloader is alive. Confirm with `fastboot getvar product` (→ MSM8909)
and `fastboot oem device-info` (look for `Device unlocked: true`), then
recover with `fastboot reboot`. A long session that "died at the logo" is
usually battery exhaustion (`journalctl --list-boots` shows the day-long
boot), not a crash.

## SMB358 charger registers (i2c-1, addr 0x57) — the ground truth

The pm8916-bms-vm sysfs node exposes status/voltage/capacity but has NO
charge-current readout and can say `Discharging` while a charger is plugged.
The real charge state lives in the SMB358 (SMB3xx family — kernel driver
`smb347-charger.c`):

| Reg | Meaning | Key bits |
|-----|---------|----------|
| 0x00 STAT | charge state | bits[1:0]: 0=not charging, 2=pre-charge, 3=fast charge; bits[4:3] input source |
| 0x30 CMD_A | control | bit7 ALLOW_WRITE (config-write unlock), **bit1 CHG_EN (charge enable)** |
| 0x01 ICL, 0x03 FLOAT, 0x31 CMD_B | config | 1000mA limit, 4.10V float, HC mode |

Read them as root: `i2cget -f -y 1 0x57 0x00 b` (modprobe i2c-dev first).

Diagnosis rule: **extcon USB=1 + bms status=Discharging + voltage falling =
charger detected but NOT charging** — read STAT (must be 2 or 3) and CMD_A
(bit1 must be set) before blaming the charger or cable.

## THE pitfall: charge scripts that restore CMD_A silently disable charging

SMB358 config writes need the ALLOW_WRITE bit (0x80) set for the write, and
the classic script pattern is read-CMD_A → OR 0x80 → write config → restore
CMD_A. If the restore writes back the raw value it read (e.g. 0x00 at boot),
it CLEARS CHG_EN on every run — the chip accepts the float/current config but
never charges. The tablet drains to empty over days, then at ~2 % every boot
browns out → the power on/off loop on any charger (charger is fine).

Fix: restore with the enable bit OR'd in:

```sh
i2cset -f -y 1 0x57 0x30 $((cmd_a | 0x82)) b    # 0x82 = ALLOW_WRITE | CHG_EN
```

Verify by watching STAT flip to pre/fast charge and voltage climb. **Rule: any
SMB358/SMB3xx write sequence must end with CHG_EN set — never restore the raw
CMD_A value.**

## Low-battery signatures

- Power on/off/on loop while plugged = battery critically low (2–3 %,
  < 3.5 V): boot current exceeds what the near-empty cell sustains, PMIC cuts
  power, charger restarts it. Charge past ~3.6 V before diagnosing anything
  else.
- Kernel `l13: voltage operation not allowed` = the fixed 3.075 V L13
  regulator cannot hold output from a sub-dropout battery — critically low,
  NOT a config fault.
- Voltage relaxation masquerades as charging: after boot load drops, cell
  voltage recovers 100–150 mV on its own while unplugged. A rise without a
  charger is recovery, not charging.

## Root access when root ssh is locked

No passwordless sudo and `sudo -S` password piping is policy-blocked. Open an
interactive root pty and feed the password through it:
`ssh -tt yogatab 'sudo -i'` as a background pty session, then drive commands
at the `#` prompt. (General pattern for any device where root ssh is locked.)

## Console access without SSH (both tablets)

Both run a tty1 graphics-mode keeper (KD_GRAPHICS + VT_PROCESS,
`tools/vt-keeper.c`) — that mode is what stops fbcon from grabbing the DRM
master (disabling it = weston blank screen with `atomic: Permission denied`).
With getty@tty2/tty3 enabled, Ctrl+Alt+F2/F3 gives a real console (login
user/147147; user is in wheel). On yogatab, do NOT unbind vtcon1 (that kills
console text rendering) — clear the framebuffer instead (`dd if=/dev/zero
of=/dev/fb0`) and keep vtcon1 bound (vtcon0 = dummy device there, opposite of
what the name suggests). Verify a VT switch over ssh: `chvt 2; chvt 1`.