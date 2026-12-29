# Yam interactive product demo

This deliberately standalone, silent website demo can help a first-time visitor
explore Yam without credentials, a server, or real music files. It is not a
deployment of the Yam app or the user's beta. It has not been published.

Open [`index.html`](index.html) directly in a modern browser, or preview from
this directory:

```sh
python3 -m http.server 8088 --bind 127.0.0.1
```

Open `http://127.0.0.1:8088`. No dependencies, build step, or internet
connection are needed. All sample metadata, statistics, and procedural cover
art live inside the HTML. The bundled visual timer simulates play, pause,
seek, next/previous, and queue continuation; it never creates or plays audio.
The sample DJ is intentionally an illustrative deterministic scoring function,
not Yam's production recommendation engine. Replay is illustrative sample
data, not generated from the visitor's listening habits.

Try these paths:

- **Home** opens with a private DJ, a daily mix and the difference between
  native downloads and web streaming. Select **Try Yam DJ** to start a
  silent queue. Select **Smart transitions** to compare Off, Auto and
  a four-second Fade across the first two joins in Daily mix 01. The
  diagrams use example timings and leave the player unchanged. These
  controls illustrate the per-list editor included in beta 2.
- **Library:** search across songs, artists, albums and genres, filter liked
  songs, toggle likes, shuffle, and add tracks to the simulated queue.
- **Yam DJ:** choose a mood and a discovery preset (More familiar, Balanced, Discover more); see example
  explanation text and start a sample queue that appends fresh tracks as
  it advances, until the fictional library is exhausted.
- **Replay:** switch weekly/monthly sample play counts, unique tracks, credited artists and active days, and see the illustrative
  most-played tracks/artists, genre proportions, and rediscovery picks.
- **Queue:** inspect what's next, jump to a track, remove upcoming entries, and
  close the queue with its button or Escape. Reset returns everything to the
  initial sample state.

No browser storage, media, tracking, cookies, external artwork, user input
collection, or remote API calls are used. The page carries a restrictive CSP
including `connect-src 'none'` and `media-src 'none'`.

## Tests

`node --test demo.test.cjs` exercises the embedded application's actual
model plus its DOM event handlers using a lightweight in-memory DOM fixture.
The optional `node demo-browser.cjs` smoke test uses Playwright and a locally
available Chromium. It opens the actual self-contained file; no local web
server or internet is necessary. It checks desktop/mobile navigation,
controls, selection, queue, DJ, Replay, and that no HTTP/media requests occur.

A future, separately approved public website could serve this directory as
a static output folder or copy the single HTML file to its `/demo/` route.
For Cloudflare Pages, no build command is needed; use `website/demo` as the
output directory if deploying this demo as its own static project. Keep the
product-preview and silent/sample disclosures, use HTTPS and do not link a
private Yam server or expose anyone's media. Do not deploy or publish it until
the owner approves the public website.
