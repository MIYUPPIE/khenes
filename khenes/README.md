# Khenes

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

## Live transcription

Every Gathering gets live captions while it's broadcasting, and an
accurate final transcript (downloadable as `.srt`) once it ends — see
`Khenes.Media.Audio.WhisperServer`'s moduledoc for the full architecture.
Self-hosted [whisper.cpp](https://github.com/ggml-org/whisper.cpp), not
a hosted API: no external service, no per-minute cost, works offline,
and every broadcaster's connection method (browser mic, OBS/RTMP) gets
captioned the same way since it taps the audio already flowing through
`Khenes.Media.GatheringPipeline`, not the browser mic feed directly.

Local dev setup (one-time):

```
scripts/setup_whisper.sh
```

Builds `whisper-cli`/`whisper-server` and downloads the default models
into `priv/whisper/` (gitignored — compiled binaries and model weights,
not source). `config/dev.exs`/`config/test.exs` already point at that
exact location, so no environment variables are needed afterward.
Skipping this step doesn't break anything else — transcription just
stays off (see `Khenes.Media.Audio.WhisperServer`'s "self-disabling"
behavior).

The tests that round-trip through a real model (`mix test.whisper`) are
excluded from the default `mix test`/`mix precommit` run — several real
seconds each, and only meaningful once the setup script above has run —
same "periodic eval, not a commit gate" treatment as any other
LLM-quality-dependent test suite.

## How the pages work

- **The player is one per browser tab** (`assets/js/player/engine.mjs`) and lives
  outside the page, in `KhenesWeb.DockLive`. What someone is hearing carries on
  while they move around. Anything with a `data-track` can be played by it.
- **A room is a process** (`Khenes.Rooms`): who is here, the last messages,
  hearts and torches. Counts are of real people, one per person however many tabs
  they have. Only the totals are kept once it is over.
- **A Gathering can be planned** (`Khenes.Plans`). It is announced in the feed by a
  post that later says it is live, and later still where to hear it. People press
  "Remind me", also without an account. `Khenes.Workers.KeepPlans` runs every
  minute and does whatever is due: the reminder 15 minutes before, giving up on a
  host who is two hours late, and planning the next time of one that repeats. The
  time is kept as the host's own clock shows it, so it does not shift with summer
  time.
- **People are told with Khenes closed** (`Khenes.Push`, web push). There is nothing
  to configure: the keys come from `SECRET_KEY_BASE`. The clingers of a host hear
  that something was planned and that it is live; whoever asked to be reminded
  also hears that it is about to begin, was moved or is off. Each kind can be
  switched off under Notifications.
- **A room never goes silent while someone wants to hear it**
  (`assets/js/player/engine.mjs`). A phone puts a locked page to sleep once it is
  silent, and then nothing can wake it. So before a room begins, and when the
  connection is lost, the same player plays a quiet tone and keeps looking for the
  sound. iPhones play the stream with the system's own player, everything else
  with hls.js (`stream.mjs`).
- **Listeners load `live.m3u8`**, the last three minutes, and not the whole
  playlist, which after some hours is bigger than the sound
  (`Khenes.Media.LivePlaylist`).
- **Going live** is `KhenesWeb.GatheringLive.New`: set up, studio, summary. The
  microphone belongs to the tab (`assets/js/broadcast/session.js`), so the host
  can leave the studio page while on the air.
- **A dropped connection is not the end.** The browser keeps recording and sends
  what was missed when it is back; `Khenes.Media.BrowserBroadcastBridge` waits
  for a minute. An encoder such as OBS has no such memory: when it disconnects,
  the Gathering ends.
- **A restart ends the rooms that are on the air, and keeps what was heard.** They
  cannot be picked up again, so each is ended as soon as its host is back, or
  within two minutes by `Khenes.Workers.EndAbandonedRooms`, and gets its recording.
- **Lists of posts** (the feed, a profile) are `KhenesWeb.PostLive.List`. Someone
  else's new post waits behind a button, so nothing moves under a reader's thumb;
  one's own appears at once. Whoever comes back, by the Back button or after a
  lost connection, finds the list as long as it was and at the same place.
- **A heart shows before the server answers** (`assets/js/ui/press.js`), and what
  is written but not published is kept in the browser until it is.
- **Ending keeps the last words.** `Khenes.Media.GatheringPipeline.stop/1` closes
  the input and lets everything already inside be written down.
- **Is it working?** `mix khenes.engagement` prints how much people listen, come back
  and answer each other over the last week.

## Moving to another computer

Git has the code only. What people uploaded is in two folders that go with the
database; without them its posts point to files that are not there:

- `priv/static/uploads`: photos, profile pictures and covers
- `priv/media_root_dev`: recordings

In production both are in `MEDIA_ROOT`, unless they are in a bucket.

## Checks

```
mix precommit                         # compile, format, Elixir and JS tests
node scripts/browser/studio.mjs       # a whole broadcast in a real browser
node scripts/browser/interactions.mjs # writing, hearts, comments, listening, lost lines
node scripts/browser/listening.mjs    # a hidden page, a tunnel, the lock screen's buttons
node scripts/browser/pwa.mjs          # installing, push messages, reminders, no connection
node scripts/browser/push_for_real.mjs # a reminder through Google's push service; needs the internet
node scripts/browser/screenshots.mjs  # every page, phone and desktop, light and dark
scripts/release_smoke_test.sh         # the production build
```

The browser checks need Chrome, Node 22 or newer, ffmpeg, and a running
server with the content of `scripts/demo_seed.exs`. Use a database of its own for
that (`DEV_DB=khenes_design PORT=4321 RTMP_PORT=19351 mix phx.server`).

`listening.mjs` and `push_for_real.mjs` also need `DEV_DB` (and the first one
`RTMP_PORT`) as the server has them. They cannot replace a phone.

### On a real phone

What iOS and Android do with a locked screen can only be seen on one. It needs
HTTPS: a server that is deployed, or `config/dev.exs` with a local certificate.
Do it before a release that touches `assets/js/player` or `priv/static/sw.js`, on an
iPhone both in Safari and from the Home Screen, and on an Android phone:

1. Join a live room and lock the phone. After ten minutes it still plays, and the
   lock screen shows the title with a pause button that works.
2. Open a planned room in its last hour, press play, lock the phone. When the host
   goes live the tone gives way to their voice.
3. In a live room, locked: flight mode for a minute, then off. The tone comes in,
   and then the room again.
4. In a live room, let someone call. After hanging up the room goes on.
5. With Khenes closed and notifications on, let someone you cling to go live. The
   phone says so, and pressing it opens the room.

Known limits of iOS that no page can change: notifications only reach Khenes once
it is on the Home Screen (iOS 16.4 and later), and a room paused from the lock
screen for more than about half a minute has to be started again in the app.

## Brand

The logo is `assets/LOGO/Asset 1Khenes.png`. Two things are made from it:

- `priv/static/images/logo.svg`, a tracing that stays sharp at any size, which is
  what `KhenesWeb.CoreComponents.logo/1` draws
- the app icons and favicon, by `python3 scripts/build_brand.py` (needs Pillow)

Its red is `--brand` in `assets/css/app.css`. `--red`, for text and buttons, is
the same hue a little darker or lighter, so that it can be read on each theme;
`test/khenes_web/design_test.exs` measures that.

## Deployment

Moving a server that ran under the old name? Read
[deploy/UPGRADING.md](deploy/UPGRADING.md) first.

Single box to start (Hetzner / Fly.io / any VPS with Docker): Phoenix +
Membrane (RTMP ingest -> HLS) + Postgres on one node, nginx in front for
TLS and static media serving, R2 (or any S3-compatible bucket) + a CDN
once you outgrow local disk.

```
cp .env.example .env               # fill in SECRET_KEY_BASE, PHX_HOST, etc.
docker compose build
docker compose up -d db
docker compose run --rm app /app/bin/migrate
docker compose up -d
```

- **`Dockerfile`** — multi-stage release build (generated via
  `mix phx.gen.release --docker`, then customized: `ffmpeg` is installed
  in the runtime stage since `Khenes.Media.build_clip/4` shells out to it
  for every recording/replay download; a separate `whisper-builder` stage
  compiles whisper.cpp and downloads its models for live transcription
  (see above); ports `4000` (web) and `1935` (RTMP ingest) are exposed;
  `/app/media_root` is declared as a volume).
- **`docker-compose.yml`** — the three services above, wired together;
  see the file for the exact command sequence.
- **`deploy/nginx.conf.example`** — reverse-proxies everything to Phoenix
  (with the `Upgrade`/`Connection` headers LiveView's websocket needs),
  *except* `/media/`, which it serves directly off the same disk path
  the app writes to (`MEDIA_ROOT`) — that's the point of the shared
  volume: hot listener traffic for live segments and recordings never
  touches the BEAM or Postgres. `.m3u8` playlists are rewritten
  constantly (`no-cache`); `.m4s`/`.mp4`/`.m4a` segments are immutable
  once written (`max-age=31536000`). RTMP (1935) is raw TCP, not HTTP —
  it isn't proxied here; the app container's `1935` port is published
  straight to the host/firewall instead.
- **`.env.example`** — every environment variable the release reads at
  runtime, with what each one is for. Notable ones beyond the standard
  Phoenix set (`SECRET_KEY_BASE`, `DATABASE_URL`, `PHX_HOST`):
  - `MEDIA_ROOT` — disk path for live HLS segments and (R2-less)
    recordings; defaults to `/app/media_root`, matching the Docker
    volume. Must match nginx's `alias` in `nginx.conf.example`.
  - `RTMP_PORT` — defaults to `1935`.
  - `R2_UPLOADS_BUCKET` / `R2_RECORDINGS_BUCKET` / `R2_ACCESS_KEY_ID` /
    `R2_SECRET_ACCESS_KEY` / `R2_ACCOUNT_ID` / `CDN_BASE_URL` — leave
    unset to keep everything on local disk (fine for one box without a
    CDN yet); set them to move post-media uploads and recordings/replays
    to R2 behind a CDN. `R2_RECORDINGS_BUCKET` falls back to
    `R2_UPLOADS_BUCKET` if you only configure one bucket.
  - `WHISPER_CLI_PATH` / `WHISPER_SERVER_PATH` / `WHISPER_LIVE_MODEL_PATH`
    / `WHISPER_FINAL_MODEL_PATH` / `WHISPER_SERVER_PORT` /
    `TRANSCRIPTION_ENABLED` — the Docker image already bundles
    whisper.cpp + default models at the paths these default to (see
    "Live transcription" above and the `whisper-builder` Dockerfile
    stage), so none of these need setting for a stock deploy. Override
    the `_MODEL_PATH` ones to swap in a bigger/smaller model; set
    `TRANSCRIPTION_ENABLED=false` to turn the whole feature off.

**Bitrate.** Default guidance surfaced right on the "Start Gathering"
screen: 48–64 kbps AAC-HE for voice (this is what the broadcaster's own
encoder is configured to, not something Khenes transcodes — the pipeline
is a pure RTMP->HLS remux, no re-encode). This one setting affects
listener data cost and retention more than any feature.

**Scaling later.** `libcluster` + routing each Gathering's pipeline to a
node via Horde/`:global`; Postgres stays central. You will not need
Kubernetes for this.

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
