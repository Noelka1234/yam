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
