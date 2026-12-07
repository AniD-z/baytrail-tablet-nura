# 06 — Dual display: HDMI hotplug, panel slideshow, Moonlight streaming

The appliance pattern: HDMI attached → Kodi/Moonlight on the monitor, panel =
ambient photo slideshow; HDMI absent → everything back on the panel. The
screen must never be left dead, and the switch must survive udev storms, game
streams and crashes.

The moving parts (all validated on TWG10; the architectural rules are
weston-version-specific, not device-specific):

- `tools/display-profile` — the profile switcher (boot + hotplug, all
  scenarios), wired to a udev rule
  (`configs/udev/99-twg10-display.rules`) via `systemd-run --on-active=3`
  debounce.
- `configs/weston/weston-hdmi.ini` / `weston-panel.ini` — the two profiles.
  Weston reads the COPY at `/var/lib/kodi/.config/weston.ini`, so editing a
  template does NOT take effect on `systemctl restart weston` — re-run
  display-profile (or cp manually) after any template edit.
- `configs/systemd/` — weston.service (the ONLY boot anchor),
  kodi-wayland.service + twg10-photos.service (static, no [Install]),
  moonlight@.service (template), twg10-stream@.service (switcher).

## The boot graph must be a DAG (the 10-minute boot hang)

The original graph had weston, kodi AND the slideshow all
`WantedBy=multi-user.target` with cross `After=` edges → systemd detected an
ordering cycle and DELETED weston's start job → no compositor → client flap
loops → the profile switcher's queued weston restart sat ~10 min → failed.

Fix: **weston.service is the only boot anchor.** kodi-wayland and
twg10-photos are static units (no [Install]); display-profile.service
(`Before=weston.service`) runs first at boot, copies the correct profile, then
queues clients with `systemctl start --no-block` — slideshow first (only if
HDMI), then kodi. NO `PartOf=weston` on kodi (weston restart would restart
kodi in the wrong order). Kodi self-heals on weston crash via
`Restart=on-failure` (socket loss → non-zero exit → restart → polls socket →
reconnects).

## Keyboard focus follows the last-mapped surface (kiosk-shell)

Weston's kiosk-shell gives keyboard focus to the LAST-mapped surface root —
there is no config opt-out (checked kiosk-shell.c). The deterministic rule
that holds for every path: **kodi-wayland.service has `After=weston.service
twg10-photos.service`**, so kodi always maps after the slideshow and owns the
keyboard. When display-profile restarts weston it restarts the slideshow FIRST
then kodi — order guaranteed by the After=.

Wire-verify with WAYLAND_DEBUG: `wl_keyboard#N.enter` must target kodi's
surface. Same rule applies to any future input-driven client.

## Stop that hangs forever: KillMode=mixed + TimeoutStopSec

Kodi hung forever on `systemctl stop` (deactivating state) → the addon blocked
→ moonlight never started → dead box. Fix: `TimeoutStopSec=10` +
`KillMode=mixed` on kodi-wayland.service AND moonlight@.service — stop always
completes.

## The switcher must not live inside the thing it stops (cgroup suicide)

The kodi addon originally did `subprocess.call(["systemctl","stop","kodi-wayland"])`
from inside kodi's process. With `KillMode=mixed`, stopping kodi SIGKILLs the
WHOLE cgroup — including the switcher process itself — so it died before it
could start moonlight. Symptom: kodi dead, moonlight never starts, slideshow
fine.

Rule: **a process that stops its parent service's cgroup commits suicide —
trigger the stop from a separate unit.** Addons now just
`systemctl start twg10-stream@<App>.service` (the root switcher unit, `tools/
twg10-stream`); its own cgroup survives kodi's death. `twg10-stream` also
restores kodi if moonlight fails to start or exits immediately — the box can
never be left with a dead screen.

Polkit: the rule must match the TEMPLATE unit (`moonlight@*`, `twg10-stream@*`)
— allowing `moonlight.service` alone yields "Access denied" for the
instances.

## Moonlight lands on the wrong output: two wayland connections, two numberings

Qt's connection and SDL's connection each get their own `wl_output` global
IDs — on TWG10, `wl_output#14` can mean HDMI to Qt and DSI to SDL in the same
PID. moonlight-qt's SDL video window calls
`xdg_toplevel.set_fullscreen(wl_output#X)` with SDL's index-0 display (= the
panel), and kiosk-shell honors a client-supplied output — app-ids pin never
consulted. `SDL_VIDEO_FULLSCREEN_DISPLAY=<index>` does NOT fix it.

Fix (by connector NAME, not index):

```ini
# /etc/systemd/system/moonlight@.service.d/20-display.conf
[Service]
Environment=SDL_VIDEO_DISPLAY_PRIORITY=HDMI-A-1
UnsetEnvironment=SDL_VIDEO_FULLSCREEN_DISPLAY
```

Verify: WAYLAND_DEBUG trace must show `wl_surface#N.enter(wl_output#<HDMI id>)`
on the SDL/video surface (the Qt UI window enters HDMI fine even when the
video window goes to the panel — check the video surface, not the Qt one).
Keep the two connections' output namespaces separate when correlating.

## Kodi overrides app-ids: it passes an explicit output

kodi-wayland (WinSystemWayland.cpp) reads its own `videoscreen.monitor`
setting and passes an EXPLICIT output to `set_fullscreen` — kiosk-shell
honors it and never consults `app-ids=` (that path only runs when the client
passes nil). Wire trace: `-> xdg_toplevel#N.set_fullscreen(wl_output#7)`
(panel) no matter what app-ids says.

Fix via JSON-RPC:
`Settings.SetSettingValue setting=videoscreen.monitor value="<friendly name>"`
(webserver 127.0.0.1:8080, login kodi/<your password>). Friendly name =
make+model+position when kodi binds wl_output v3, e.g. HDMI =
`Lenovo Group Limited R25f-30 @1280x0`. `SetSettingValue` validates against
kodi's runtime list and returns false on a wrong string — self-checking.
"Default" = FIRST output = panel, which is why it broke. The value with a
position suffix stays valid across profile switches (output missing → kodi
falls back to the first output automatically).

## NEVER restart weston while a game is streaming

A weston restart severs every client's wayland socket; the stream dies with
mid-teardown garbage. And moonlight/SDL does NOT self-migrate on HDMI unplug
(SDL skips repositioning a fullscreen window that lost ALL outputs;
kiosk-shell never re-places a surface whose output was destroyed). Symptom:
game still streaming (process alive, decoding) but invisible on a dead output.

Fix: display-profile, when `moonlight@*` is active on hotplug, restarts ONLY
the moonlight unit — the fresh window is re-placed by app-id /
SDL_VIDEO_DISPLAY_PRIORITY and moonlight reconnects to the STILL-RUNNING host
game (no `--quit-after`; verified reconnect + decode within ~10 s). Never
restart weston itself for this. Kodi also doesn't self-migrate — with no game
active, display-profile stops kodi → restarts weston once → starts kodi.

## After any weston restart, verify the panel client actually renders

A swayimg that survived a weston restart can sit alive with
`Restart=on-failure` never triggering while attaching ZERO buffers (blank
panel). Check `journalctl -u twg10-photos | grep -c 'wl_surface.*commit'`
under WAYLAND_DEBUG, or just restart the unit when the panel is blank despite
the service showing active. Also: a tiny PNG at full resolution reads as
"nothing on screen" — drop in real photos (picsum.photos/1280/800 works).

## Verify enablement, not just starts

After creating appliance units, check `systemctl is-enabled <unit>` and the
multi-user.target.wants symlink — a unit you only ever `systemctl start`ed
runs on session inertia and the first reboot leaves the appliance dead while
everything else boots fine (kodi + slideshow both died this way after hours of
working). Same check after any `sed` on a unit file: a mangled [Install]
section makes `systemctl enable` fail with odd errors.

## Moonlight + Sunshine host (the seamless recipe)

- moonlight-qt CLI run-once mode: `moonlight stream <host> "<app>"` connects
  straight into the app and EXITS when the stream ends. GUI mode is wrong for
  kiosks (disconnect drops back to the menu, process stays alive, Kodi's
  auto-return never fires).
- Run it via the TEMPLATE unit moonlight@.service (`%i` = Sunshine app name);
  `ExecStopPost` starts kodi-wayland back.
- New streamable game = ONE entry in Sunshine's apps.json on the host (name
  WITHOUT spaces, cmd launches fullscreen, detached=false) + one 3-file Kodi
  addon (`kodi-addons/script.moonlight.switch/` is the template).