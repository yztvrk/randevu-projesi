#!/bin/sh
# Güzellik Salonu Randevu Sistemi — macOS / Linux başlatıcı:  sh baslat.sh
set -e
cd "$(dirname "$0")"
[ -d .venv ] || python3 -m venv .venv
.venv/bin/python -m pip install -q -r requirements.txt
[ -f ayar.json ] || .venv/bin/python kur.py
exec .venv/bin/python web/app.py
