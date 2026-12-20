# AI Radio media worker image. The default runtime is CDN-only: no MOSS,
# private rooms, mixer, ACE backend, or text-model process is started.
# Build context: products/ai-radio (see compose file).
FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    ENVIRONMENT=production \
    LEGACY_RUNTIME_ENABLED=false \
    MEDIA_PORT=3310 \
    MEDIA_CDN_DIR=/data/cdn \
    AUDIO_STORAGE_DIR=/tmp/ai-radio-audio

WORKDIR /app

RUN useradd --create-home --uid 10001 radio \
  && chown radio:radio /app

COPY --chown=radio:radio media-worker/requirements.txt ./requirements.txt
RUN pip install --no-cache-dir --requirement requirements.txt

COPY --chown=radio:radio media-worker/app ./app

USER radio

EXPOSE 3310
HEALTHCHECK --interval=5s --timeout=3s --start-period=10s --retries=12 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:3310/media/v1/health', timeout=2).read()"

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "3310", "--no-proxy-headers"]
