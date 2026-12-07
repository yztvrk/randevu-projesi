@echo off
rem Guzellik Salonu Randevu Sistemi - Windows baslatici (cift tiklayin)
chcp 65001 >nul
cd /d "%~dp0"
set PY=py
where py >nul 2>nul || set PY=python
echo [1/3] Python paketleri kuruluyor (flask, psycopg)...
%PY% -m pip install -q -r requirements.txt
if errorlevel 1 (
  echo Python bulunamadi ya da paketler kurulamadi. Python 3.11+ kurulu olmali.
  pause
  exit /b 1
)
if not exist ayar.json (
  echo [2/3] Veritabani kuruluyor...
  %PY% kur.py
  if errorlevel 1 (
    pause
    exit /b 1
  )
) else (
  echo [2/3] Veritabani zaten kurulu. Sifirdan kurmak icin: %PY% kur.py
)
echo [3/3] Sunucu baslatiliyor. Kapatmak icin bu pencerede Ctrl+C.
start "" cmd /c "timeout /t 3 >nul & start http://localhost:5050"
%PY% web\app.py
pause
