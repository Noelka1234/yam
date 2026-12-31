ARG BASE_IMAGE=python:3.12-slim-bookworm
FROM ${BASE_IMAGE}
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 DATA_DIR=/data MUSIC_DIRS=/music PORT=8080
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -g 10001 listener && useradd --no-create-home --uid 10001 --gid listener listener \
    && mkdir /data /music && chown listener:listener /data
COPY requirements.txt ./
RUN pip install --no-cache-dir --report /app/pip-install-report.json -r requirements.txt
# Source and notice updates do not invalidate the expensive dependency layer.
COPY LICENSE THIRD_PARTY_NOTICES.md ./
COPY docs/container-distribution.md ./docs/
COPY packages/library_scanner/ packages/library_scanner/
COPY apps/server/ apps/server/
COPY apps/web/ apps/web/
COPY portrait-packs/bundled/ portrait-packs/bundled/
USER listener
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD python -c "import os, urllib.request; urllib.request.urlopen('http://127.0.0.1:'+os.environ['PORT']+'/api/status',timeout=3)"
CMD ["python", "-m", "apps.server.main"]
