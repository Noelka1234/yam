# Interaction checklist

Run `python -m tests.browser` against the temporary test library. The test drives Chromium at desktop and mobile widths and checks animation names, transforms, transitions, playback, live rescans and reduced motion. For a visual review, follow these steps with motion enabled.

| # | Interaction | Where to see it |
| --- | --- | --- |
| 1 | 3D tilt | Move a mouse across an album cover |
| 2 | Number pop-in | Add a song to the queue and watch its counter |
| 3 | Text swap | Pause and resume on desktop to change the player label |
| 4 | Confetti | Create a playlist |
| 5 | Gooey plus | Expand the header plus to reveal playlist and scan or likes actions |
| 6 | Icon swap | Mute and unmute on desktop |
| 7 | Success check | Save a theme and watch the toast checkmark draw |
| 8 | Avatar group | Add a second profile and hover the initials |
| 9 | Card stack | Hover an album and watch the two sheets behind it fan out |
| 10 | Error shake | Try creating a duplicate profile |
| 11 | Dissolve | Enter a search and press its clear button |
| 12 | Skeleton and reveal | Throttle the catalogue request and reload while signed in |
| 13 | Text reveal | Advance the queue and watch the next title enter |
| 14 | Shimmer text | Play a track or start a scan |
| 15 | Organic shimmer | Watch the grooves on the first daily mix sleeve catch the light |
| 16 | Dropdown morph | Open the three-dot menu on a song |
| 17 | Toast | Add a song to the queue and wait for the notification to close |
| 18 | Like burst | Click an unfilled heart |
| 19 | Learn more hover | Hover All albums or View all |
| 20 | Checkbox stroke | Toggle Stream as MP3 in playback settings |

With reduced motion enabled, CSS disables animation and transitions. Pointer tilt, bursts and search dissolve also check the device preference in JavaScript.


## Playback transition and iPhone Home Screen checks

On browsers with Web Audio, select **Gapless** in Playback settings and
**Auto** for a playlist or queue's transitions to enable conservative silent
outro trimming. Yam verifies every decoded sample on both channels of a bounded
ending window, retains at least half a second after the last nonzero sample,
and shortens the boundary only when the successor is ready. Low but nonzero
music, unavailable audio data, and late preparation retain the original ending.
Explicit Fade and Custom keep their established overlap duration. The source
files are never modified. The synthetic timing and PCM regressions are
`node --test tests/quiet_outro_timeline.test.mjs tests/smart_transition.test.mjs`
and `python -m tests.quiet_outro_browser`.

For iPhone and iPad installed from Safari's **Add to Home Screen**, Yam uses the
native media element and requests the platform's playback audio session where
available. Web Audio can be suspended by WebKit in the background. This mode
uses system volume buttons, with the existing server EQ on Save if enabled;
there is no live EQ preview. Advanced fades and gapless processing are not
applied in that installed client; the saved transition choices are retained.
The ordinary browser and native mobile app paths are unchanged. See
[WebKit background AudioContext tracking](https://bugs.webkit.org/show_bug.cgi?id=237878).

Physical device verification is required; Chromium and mock tests cannot
establish iOS background behavior. On an authorized HTTPS test instance with a
small synthetic library, install or reopen Yam from the Home Screen, then:

1. With EQ off, start a track. Return to the ordinary iPhone Home Screen without
   force-quitting Yam. Listen for at least 20 seconds and lock the screen; the
   audio and playback position should keep advancing.
2. Use Control Center or lock-screen controls to pause, resume, seek if exposed,
   and skip. Verify that only intended actions change the track or its position.
3. Allow the track to finish while Yam remains backgrounded. Check that the next
   queued track plays and the displayed title changes correctly on return.
4. Repeat with server EQ enabled and verify seeking, audio, and hardware volume.
   Changing EQ on Save may reload the stream at the current position. Also test
   a temporary interruption (e.g. another audio app); do not force automatic
   resumption if the user paused or the OS interrupted the session.
5. On desktop, confirm Auto + Gapless trims a synthetic seven-second digital
   silent ending and Fade/Custom retain their configured overlap. Ordinary
   audible or faint nonzero endings must stay intact. The browser test verifies
   the PCM scheduling, not subjective smoothness on a physical audio device.

Force-quitting the installed web app can stop playback. Yam does not create
silent media loops or keepalive tricks to override OS lifecycle or user pause.
The native background path regression is
`node --test tests/native_background_player.test.mjs`.
