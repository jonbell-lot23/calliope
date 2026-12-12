#!/usr/bin/env bash
# Serve the reader locally (pdf.js needs http, not file://) and open it.
# serve.py instead of `python3 -m http.server`: it answers HTTP Range requests, which a
# browser needs to seek inside a long MP3 (resume at 6 h in, jump to a page).
cd "$(dirname "$0")"
PORT="${PORT:-8765}"
( sleep 0.8; open "http://localhost:$PORT/" ) &
python3 serve.py "$PORT" ${BIND:+--bind "$BIND"}
