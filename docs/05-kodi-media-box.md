# 05 — Kodi media box on a portrait panel

Turning the tablet into a Kodi player. This is where the chip-level quirks of
Baytrail (i915 ValleyView) and the ALC5651 codec decide the architecture.

## The one decision: GBM vs Wayland

**Kodi on a PORTRAIT-NATIVE panel (800×1280, like the TWG10) needs
weston + kodi-wayland, NOT kodi-gbm.**

- kodi-gbm renders straight to the DRM plane — fine on landscape panels, but
  it renders the UI sideways on a portrait panel, and **Bay Trail (VLV) i915
  cannot plane-rotate 90/270** (Cherry Trail added it). Rotation must happen
  in a compositor.
- Only a landscape-native screen or HDMI gets the simpler kodi-gbm path
  (install `apk add kodi-gbm`, run it as the kodi user with
  `SupplementaryGroups=video input render audio` + `XDG_RUNTIME_DIR`, verify
  `using connector: DSI-1` + `using the gbm windowing system` in kodi.log).
  kodi-gbm idle ≈ 125–200 MB on this class.

## Install (weston + kodi-wayland route)

```sh
apk add weston weston-shell-fullscreen weston-backend-drm kodi-wayland seatd
```

- `weston-backend-drm` is a SEPARATE package — without it weston dies
  "drm-backend.so: No such file or directory".
- seatd ships no systemd unit on Alpine — write one
  (`ExecStart=/usr/bin/seatd -g video`, `configs/systemd/seatd.service`) and
  make weston Require it. Weston under a plain service user fails the logind
  seat check without it.
- Run weston + kodi as the `kodi` user with
  `SupplementaryGroups=video input render audio` and
  `XDG_RUNTIME_DIR=/var/lib/kodi/runtime` (+ ExecStartPre mkdir).
- Do NOT pass `--xwayland=0` — this weston build treats it as fatal AFTER
  bringing the output up.

### weston.ini

`configs/weston/weston-panel.ini` (single panel) and
`configs/weston/weston-hdmi.ini` (HDMI + panel, docs/06). Key points:

```ini
[core]
shell=kiosk-shell.so

[output]
name=DSI-1
transform=rotate-270
```

- The transform value is `rotate-270` (or `rotate-90`), NOT `90` — weston 14
  logs "Invalid transform" and ignores a bare number. Physical direction
  decides 90 vs 270.
- kiosk-shell assigns apps per output via `app-ids=` (comma-separated in
  weston 14) — the panel client here is `twg10panel` (swayimg with
  `--class=twg10panel`). Get app-ids from the wire, not from strings: add
  `Environment=WAYLAND_DEBUG=1` to a client unit, restart, grep the journal
  for `set_app_id` — kodi advertises `Kodi` (capital K), moonlight-qt is
  `com.moonlight_stream.Moonlight`. A lowercase/mismatched pin silently never
  matches.
- The socket can come up as `wayland-1` instead of `wayland-0` — every client
  unit polls for either before exec (`configs/systemd/kodi-wayland.service`
  shows the pattern).

## Audio (Realtek ALC5651 — applies to any bytcr-rt5651 board)

The SOF `bytcr-rt5651` machine driver attaches and works, but the panel
speaker path needs BOTH fixes (the older `snd-soc-sst-bytcr-rt5651` CANNOT
bind on inet boards — ACPI lacks the codec node; don't blacklist SOF trying):

1. `/etc/pulse/default.pa`: `load-module module-udev-detect tsched=0`
   (timer-scheduling stalls the sink — paplay hangs). See
   `configs/pulse/default.pa`.
2. Force 44.1 kHz in the kodi user's `~/.config/pulse/daemon.conf`
   (`default-sample-rate` + `alternate-sample-rate` = 44100) — **the speaker
   path emits a loud buzz at 48 kHz** (games/streams send 48k; 44.1k is proven
   clean, pulse resamples everything).

Test with a tone: 44.1k clean, 48k buzzing = apply fix 2. HDMI LPE is a
separate card; pulse auto-switches its default sink to HDMI when a monitor
attaches (usually what you want).

## VAAPI hardware decode

The iHD driver fails to init first (cosmetic error line), then i965 loads and
`va_openDriver` returns 0 — H.264 hw decode WORKS. Do not chase the iHD error.

## Control paths (in order of reliability)

1. USB keyboard in the full-size port (xhci works under Linux even where
   micro-USB OTG is dead).
2. JSON-RPC TCP 9090 + event server UDP 9777
   (`services.esallinterfaces` to enable all-interfaces remote control).
3. HTTP webserver 8080 (needed by phone remotes like Kore). **File patches and
   JSON-RPC `Settings.SetSettingValue` set the value but do NOT start the
   listener — only the GUI toggle (Settings → Services → Control) fires the
   start callback.** Diagnose "remote can't connect" in order: (a) netstat
   shows no listener = the toggle never ran; (b) listener + localhost 200 but
   LAN timeout = the image FIREWALL (docs/04), not Kodi.

## Config editing rules (Kodi 21 guisettings.xml)

- Format is `<setting id="services.webserver" default="true">false</setting>`
  — NOT `<webserver>true</webserver>`. A generic tag-regex patch matches zero
  lines and still prints success. Always grep for the NEW value after any
  patch.
- Patch while the service is STOPPED — Kodi rewrites guisettings.xml on exit
  and will otherwise overwrite your edit. When flipping a value away from
  default, set `default="false"`.
- Uninstalling an addon: stop Kodi, remove the addon dir AND the packages dir,
  then DELETE the rows from Addons*.db — otherwise a ghost entry remains.

## The blank-screen DRM-master fight (plymouth / fbcon / seatd)

Symptom: boot → black screen, journal full of
`atomic: couldn't commit new state: Permission denied`, seatd
`Could not make device fd drm master: Resource busy` — but a manual weston
restart works fine.

Root cause (found by backtracing our own diffs, not upstream theory):
`plymouth.prefer-fbcon` in the cmdline made plymouthd write to /dev/fb0 at
boot → fbcon's deferred take-over bound and took DRM master → seatd lost the
race at weston's first client-open. Manual restarts worked because plymouth
had already quit.

Fix at the right layer (kernel cmdline, docs/04):

- `plymouth.enable=0` — plymouth-start.service skips cleanly.
- `fbcon=nodefer` — binds fbcon immediately at boot, before weston. Without
  it, enabling gettys for console access triggers the deferred take-over LATE
  (49 s after weston is master) and the panel renders VERTICALLY WRAPPED.

Console access (both tablets, chip-agnostic pattern): keep tty1 held in
KD_GRAPHICS + VT_PROCESS (`tools/vt-keeper.c`, unit `twg10-vt-gfx.service`) so
fbcon never grabs master, then enable `getty@tty2/tty3` for real consoles
(Ctrl+Alt+F2/F3, login user/147147). fbclock is LOAD-BEARING in this role —
never disable it (disabling = blank screen again). Verify a VT switch over
ssh: `chvt 2; chvt 1` — getty survives, keeper stays active.