FROM python:3.14-slim

WORKDIR /srv
COPY pyproject.toml ./
COPY mockpg ./mockpg
RUN pip install --no-cache-dir . && useradd --system --uid 10001 mockpg \
    && mkdir /data && chown mockpg /data
COPY static ./static
ENV MOCKPG_STATIC_DIR=/srv/static

USER mockpg
ENV MOCKPG_DB_PATH=/data/mockpg.sqlite3
EXPOSE 8443
CMD ["uvicorn", "--factory", "mockpg.main:create_app", "--host", "0.0.0.0", "--port", "8443"]
