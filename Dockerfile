FROM python:3.13-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 TZ=Europe/Istanbul
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY web/ web/
COPY db/08_yonetici.sql db/
RUN useradd -r salon && chown -R salon /app
USER salon
EXPOSE 8000
CMD ["gunicorn", "-w", "3", "--threads", "4", "-b", "0.0.0.0:8000", "--chdir", "web", "app:app"]
