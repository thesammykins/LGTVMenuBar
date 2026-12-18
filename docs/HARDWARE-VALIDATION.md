# Hardware validation

Things that were written without a TV to try them on. Check each on real hardware, then delete
the row or record what differed. Turn on "Record a diagnostic log" with "Include routine events"
first, and export the log if anything misbehaves.

## Mac keyboard and login items

- With volume keys enabled, hold Volume Up, switch speakers and release. Check that only new presses reach the new speaker. Try Mute and Volume Down too. Play should still reach the music app.
- Keep General open and revoke Accessibility access. Allow ten seconds for the pane to refresh. Check that macOS handles volume keys, then restore access and check the selected speaker responds once per press.
- If the system log shows “Restored volume keys after event tap timeout”, check that the next press works without restarting the app.
- From an installed copy, enable and disable launch at login. Check Login Items in System Settings after each change and confirm the app stays closed on the next login.

## Confirmed on an LG C2 (webOS 7, kernel 5.4.268, firmware as of 2026-11-10)

- Pairing connection over `wss://…:3001`, reconnect after a drop, foreground reporting.
- `ssap://tv/getInputList` does not exist (404). `ssap://com.webos.service.eim/setDeviceInfo`
  and `ssap://com.webos.service.update/getCurrentSWInformation` answer 401 on the pairing
  connection. Releases up to 1.6.2 called all three and ignored the failures.
- Telnet root shell from Homebrew Channel: no login, `uid=0`, `luna-send` present. The probe,
  the picture-mode read (`hdrGame`, with the input reported as `hdmi1_pc`), the power state and
  the panel-care query all return what the parsers expect.
- `luna://com.webos.service.eim/getAllInputStatus` returns the input list with icons and labels.
- `com.webos.service.oledepl` exists and reports panel hours, refresh history and
  `isPixelRefresherCondition`.
- `ssap://tv/getExternalInputList` works on the pairing connection and returns each input's
  label and icon; the icon is a full URL ending in the file name (`…/pc.png`).
- In the app: the root probe's software line (`webOSTV 7.0`, `HE_DTV_W22O_AFABATPU`, firmware
  `33.31.68`), the panel-care query, reconnect after a manual disconnect, and a clean session
  with no rejected requests.
- Pixel refresh: with a refresh due, the Mac slept, the app switched the TV off, and by morning
  the TV's refresh counter had gone from 424 to 425 and `isPixelRefresherCondition` was false.
  The TV's `offrsLastTime` read 6037 while panel hours read 6140, so the two are not on the same
  clock; nothing is derived from the former.
- The TV's Telnet shell refuses connections for a short while after it powers on.
- Lock-triggered refresh (2026-11-11): locked with a refresh due, the app switched the TV off a
  minute later. The shell kept answering for about six minutes with the count unchanged, then
  stopped; on the next connect the count had gone from 425 to 426 and nothing was due.
- Display-sleep lock detection: "Mac downtime began" with reason `displaySlept` and
  `isMacLocked` true was logged with no lock notification.
- Standby with the session held: after the Mac's display slept the TV went into standby by
  itself, the WebSocket session stayed connected for half an hour, and the TV reported
  `Active Standby`. That is ordinary standby on this TV, not a refresh.
- Refresh clocks: two refreshes 10 panel hours apart (6136, 6146) were reported by
  `offrsLastTime` as 8 apart (6037, 6045). `offrsInterval` is 4 and `jbInterval` is 500.
- macOS posts `com.apple.screenIsLocked` for a manual lock but not when the lock comes from the
  display going to sleep.
- The TV occasionally leaves one `getVolume` unanswered on a healthy connection.
- Standby power state (2026-11-23): the power subscription reports `Active Standby` when the TV turns itself off, and the app releases the connection ("TV went into standby - releasing the connection"). With Quick Start+ on, the TV can stay in that state for 40 minutes and more with ports 3000 and 3001 accepting TCP but dropping the WebSocket ("Socket is not connected" on 3001, "The network connection was lost" on 3000).
- The three SkyLight HDR symbols exist on macOS 27.2, and the two read-only ones report the TV
  correctly.
- Screen off and on (2026-11-25): `ssap://com.webos.service.tvpower/power/turnOffScreen` and
  `turnOnScreen` answer 401 on the pairing connection. The same `luna://` calls with
  `{standbyMode: active}` work through the root shell. The power state then reads `Screen Off`
  with the session still connected, and on display wake the app turns the screen on with no
  reconnect. No DCPEXT1, IRQ_HPD or link messages appeared in the kernel log around that wake.
- Display sleep with the Mac held awake (2026-11-30): "Display asleep - turning TV screen off"
  through the root shell, and the screen back on at display wake, several times a day.
- Standby pace (2026-11-30): after three refused connects the log showed "TV answers but
  refuses the session - checking at the standby pace", then one attempt every five minutes.
- Pixel refresh after a display-sleep screen-off (2026-12-01): screen off at 23:14 while
  locked, "Waiting for the set hours", power-off at 01:01 when the hours began, quiet period
  ended when the TV stopped answering, and the refresh count went from 449 to 450.
- Waking into a TV that was fully off for a refresh (2026-12-01 07:17): the TV dropped out of
  the display list once (out at 07:17:42, back at 07:17:49), the app saw five
  reconfiguration notifications over 20 s with display counts 2, 1, 1, 2, 2, and macOS turned
  HDR off. Display Lock turned it back on once, after the hold, and it stayed.
- Display sleep right after a cold wake (2026-12-07 07:27): the display woke at 07:27:25, the
  display slept again at 07:27:56 while the TV was still finishing its connection. The root shell refused
  (connection refused) until about 07:28:35, the notification-service route answered
  "500 Application error", and the app powered the TV off. Hence the 45 s retry.
- A day on the 2026-12-01 build (2026-12-07): no Display Lock holds or corrections were
  needed, no dropout storm, pixel refresh ran (454 to 455), and screen on after display sleep
  went through the root shell with no reconfiguration notices.
- `NSApplication.didChangeScreenParametersNotification` was not posted for a display sleep and
  wake with the TV's screen off (macOS 27.3), so only the wake notification started Display
  Lock's hold.

## Written from documentation, not yet tried

- Arylic: confirm the checksum and immediate volume/mute readback on the amplifier. Hold a
  volume key, switch to the TV, then disconnect the TV with Arylic selected. Confirm only the
  selected device changes, and keys return to macOS if the speaker stops answering.
- Settings › Sound: add two named speakers, relaunch, then switch between them with the TV on
  optical. Check the TV stays on optical. Unplug the selected speaker and confirm Retry restores
  that same speaker after it reconnects. A failed edit must leave the saved address intact.
- Sonos and MusicCast: compare individual room volume and mute against the Sonos
  app, and Yamaha main-zone steps and configured maximum against the receiver. Loopback only
  so far. No group, secondary-zone or power commands.
- Settings › Picture: on an owned rooted C2, check the reported input, mode and available controls
  under SDR and HDR. Change one by one step, verify the readback and restore it. A missing input
  must leave the controls read-only. Switch inputs between reading and editing to check refusal.
- Display Lock: after a storm, a fourth loss less than a minute after the third should delay
  writes for another full minute even when the first losses have left the counting window.

| Area | Assumption | How to check |
| --- | --- | --- |
| PC label write | `luna://com.webos.service.eim/setDeviceInfo` with `{id, icon, label}` succeeds from the root shell, and through the notification service without root | Rename HDMI 1 on the TV, turn on "Keep the input labelled as a PC" in Display Lock, and watch it change back. Repeat with root access off. |
| Lock from display sleep | `CGSessionCopyCurrentDictionary` reports `CGSSessionScreenIsLocked` once the display has slept and the password delay has passed | Let the display sleep with a refresh due and the option on. The log shows "Mac downtime began" (displaySlept) and a "Downtime decision" with `isMacLocked` true. |
| Shell during standby | The Telnet shell keeps answering while the TV refreshes | Same test: if the log shows "TV stopped answering" straight away, the quiet period is ending early. |
| Unattended wake | Keyboard and mouse idle time is long on a wake with nobody there | Hard to stage; check the `userIdleSeconds` value in any "Wake held" log line. |
| Mute | `ssap://audio/setMute` works; otherwise the app falls back to `audio/mute` / `audio/unmute` | Mute and unmute from the menu. "Endpoint rejected; retrying its older name" means the fallback ran. |
| Pairing refusal | The TV answers a refused prompt with an `error` frame containing 403 or "rejected" | Forget the pairing on the TV, connect, press Decline. The menu should say "Pairing needed" within a second or two. |
| Pairing prompt | The TV sends a `response` with `pairingType: PROMPT` before `registered` | Same flow; status should read "Accept the prompt on your TV". |
| System surfaces | The screensaver is `com.webos.app.screensaver` and Home is `com.webos.app.home` | Let the Mac's display sleep until the TV shows its screensaver, then sleep the Mac: the TV should turn off. "TV foreground changed" log lines show the real ids. |
| Screen off without root | The notification-service route makes `luna://com.webos.service.tvpower/power/turnOffScreen` and `turnOnScreen` work | Turn root access off, let the display sleep and wake. The log shows "Screen command not allowed over the pairing connection; using a privileged call" and no "Screen off refused - powering the TV off instead". |
| Screen off retry after boot | The root shell answers within 45 s of a TV that has just woken | Wake the Mac from a night with the TV off, leave it at the lock screen until the display sleeps. The log shows "Screen off refused - trying again shortly", then "TV screen off on retry". |
| Display dropout storm | A failing HDMI link makes the TV leave the display list at least three times within a minute | Hard to stage; after a wake where the display keeps dropping out, the log shows "Display keeps dropping out; Display Lock holding" and Settings › Display says the display keeps reconnecting. |
| PC label hold after wake | The post-wake label write waits for `DisplayStability` | Turn off "Keep the input labelled as a PC" in Display Lock (it owns the label otherwise), rename HDMI 1 on the TV, sleep the Mac until the TV is off, wake it. The log shows "PC label held - display not settled", then "Setting PC label after wake" once the display has settled. |
| Picture mode read without root | `ssap://settings/getSystemSettings` works on the pairing connection | Display › "Use the TV's Current Mode" with root access off. |
| Picture mode write | Root: `setSystemSettings`. Without root: the notification-service route | Set a picture mode in Display Lock, change it on the TV, watch it return. |
| SSH to the TV | Homebrew Channel's SSH server accepts an Ed25519 user key and an algorithm Citadel offers | Advanced › "Create Key and Install on TV", then Test Connection. |
| HDR switching | `SLSDisplaySetHDRModeEnabled(display, enabled, 0, 0)` changes HDR (the state is read back, the return value ignored) | Lock HDR on, turn HDR off in System Settings. It should return within about ten seconds, or the lock pauses after two tries. |
| Display mode | `CGConfigureDisplayWithDisplayMode` with a 120 Hz mode holds on this TV | Lock the mode, change refresh rate in System Settings, watch it return. |

## Scenarios to run before a release

1. Pair from scratch, and again after declining once.
2. Pull the TV's network cable while connected; plug it back in. The app reconnects by itself.
3. Sleep and wake the Mac with the TV on the Mac's input.
4. Sleep and wake the Mac with the TV on another input, and on a streaming app. The TV is left
   alone both times, and the input is not switched on wake.
5. Turn the TV off with its remote, then wake the Mac.
6. With a second display attached and the TV off, open the menu with "Also when opening the
   menu" on and off.
7. Lock the display mode and HDR; change each in System Settings; switch the TV to another
   input and change them again (nothing should be put back).
8. With a pixel refresh due and the option on, lock the Mac and leave it for ten minutes; the
   refresh should complete. Repeat, but unlock after two minutes: the TV comes straight back.
9. Let the Mac's display sleep until the TV turns itself off, then wake and unlock the Mac: the
   TV should be sent a wake ("Wake-on-LAN attempt"), not left in standby.
10. While connected, turn the TV off with its remote. Within a few seconds the log should show
   "TV went into standby - releasing the connection" and the menu should offer Turn On. This
   depends on the TV pushing power-state changes over `ssap://com.webos.service.tvpower/power/getPowerState`,
   which has not been seen on hardware yet.
11. Set Panel Care to "Only during set hours" with hours that exclude now, and lock the Mac with
   a refresh due: "Downtime decision" should say `outside the set hours` and the TV stays on.
