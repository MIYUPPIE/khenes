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
