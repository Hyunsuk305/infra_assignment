FROM python:3.14-slim

WORKDIR /srv
COPY pyproject.toml ./
COPY hookbook ./hookbook
RUN pip install --no-cache-dir . && useradd --system --uid 10001 hookbook
COPY static ./static
ENV HB_STATIC_DIR=/srv/static

USER hookbook
EXPOSE 8000 8001
# api와 worker는 같은 이미지, command만 다름 (worker: python -m hookbook.worker)
CMD ["uvicorn", "--factory", "hookbook.main:create_app", "--host", "0.0.0.0", "--port", "8000"]
