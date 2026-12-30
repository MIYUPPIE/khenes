# Upgrading an existing Agora install to Khenes

A fresh install needs none of this. For a server that already runs Agora:

1. **Keep your database.** The compose defaults changed (`agora` -> `khenes`),
   and Compose names volumes after the project directory. Before the first
   `up`, set these in `.env` so the new containers open the old data:

       COMPOSE_PROJECT_NAME=<your old project name, see `docker volume ls`>
       POSTGRES_USER=agora
       POSTGRES_PASSWORD=<your existing password>
       POSTGRES_DB=agora_prod

   Point `DATABASE_URL` at that same user and database.
2. Keep `PHX_HOST`, `MEDIA_ROOT` and bucket names as they are unless you
   actually rename those resources.
3. If `MEDIA_ROOT` was left at a default under `/srv/agora`, move the files or
   point nginx's `alias` at the old path.
4. Rebuild and run `/app/bin/migrate`. This re-points queued background jobs
   at the renamed modules.
5. Everyone is signed out once (the session and remember-me cookie names
   changed). Passwords and accounts are unaffected.
6. Home-screen installs keep the old icon until removed and added again.

Local development, to copy your dev data and keep the original:

    createdb -T agora_dev khenes_dev

# Upgrading Khenes itself

**Before you rebuild, if photos are not in a bucket** (`R2_UPLOADS_BUCKET` is
unset): versions up to 30 December 2026 kept them inside the container, and
replacing it deletes them. With the old version still running, copy them to the
volume, once:

    docker compose exec app sh -c 'mkdir -p /app/media_root/uploads && \
      cp -a /app/lib/*/priv/static/uploads/. /app/media_root/uploads/'

**Planned Gatherings and the installable app (30 December 2026)** need two things
besides the usual:

- **Take over the `/media/` block of `deploy/nginx.conf.example`, and the `map` above
  it.** The old one answered every live playlist and segment with a redirect, so
  live rooms could not be heard through nginx. Then `nginx -t` and reload it.
- Keep `SECRET_KEY_BASE`. Push messages are signed with a key made from it; with
  another one, everybody's browser has to visit once before it can be told
  anything again.

Restart when nobody is live, as always.

Each time: rebuild, run `/app/bin/migrate`, restart. Then, once, after the
version that brought the redesign (30 December 2026):

1. `/app/bin/khenes eval "Khenes.Release.draw_waveforms()"` draws the waveform of
   every recording published before there were any. It can be run again safely.
2. Restart when nobody is live. A restart ends the Gatherings that are on the air.
   What was heard until then is still published as a recording.

`/app/bin/khenes eval "Khenes.Release.engagement()"` prints how much people
listen, come back and answer each other over the last seven days.
