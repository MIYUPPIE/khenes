#!/usr/bin/env bash
# Puts a real room on air for the demo database: creates a Gathering for one
# demo person and streams a drum pattern into it over RTMP, as OBS would.
# Stops the room when interrupted. Needs the server from scripts/demo_seed.exs.
#
#   scripts/demo_live.sh [email] [title]
set -euo pipefail
email="${1:-tunde@example.com}"
title="${2:-Evening drum and verse}"
db="${DEV_DB:?set DEV_DB to the demo database}"
key="demo$(date +%s)"

export PGPASSWORD="${PGPASSWORD:-postgres}"
psql -h localhost -U postgres -d "$db" -Atq -v ON_ERROR_STOP=1 -v email="$email" -v title="$title" -v key="$key" <<'SQL'
insert into gatherings (id, user_id, title, status, stream_key, inserted_at, updated_at)
select gen_random_uuid(), id, :'title', 'scheduled', :'key', now(), now()
from users where email = :'email' returning id;
SQL

beat='0.8*sin(2*PI*(70+60*exp(-18*mod(t\,0.5)))*t)*exp(-9*mod(t\,0.5)) + 0.35*sin(2*PI*220*t)*exp(-25*mod(t+0.25\,0.75))'
exec ffmpeg -hide_banner -loglevel error -re -f lavfi -i "aevalsrc=${beat}:s=48000" \
  -c:a aac -b:a 64k -f flv "rtmp://127.0.0.1:${RTMP_PORT:-1935}/live/$key"
