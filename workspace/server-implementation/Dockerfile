FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY requirements.txt .
ARG PIP_INDEX_URL=https://pypi.org/simple
RUN pip install --no-cache-dir --timeout 60 --index-url "$PIP_INDEX_URL" -r requirements.txt 'gunicorn==23.0.0' \
    && useradd --system --no-create-home smartnote
COPY manage.py .
COPY accounts/ accounts/
COPY config/ config/
COPY syncing/ syncing/

USER smartnote
EXPOSE 8000
CMD ["gunicorn", "--bind", "0.0.0.0:8000", "config.wsgi:application"]
