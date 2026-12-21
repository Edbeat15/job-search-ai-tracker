FROM python:3.12-slim
 ENV PYTHONDONTWRITEBYTECODE=1 \
PYTHONUNBUFFERED=1 \
BASE_DIR=/workspace \
OLLAMA_MODEL=granite-job
 WORKDIR /app
 COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir --upgrade pip \
&& pip install --no-cache-dir -r /app/requirements.txt
 COPY script/procesar_job_emails.py /app/script/procesar_job_emails.py
 RUN mkdir -p /workspace/data /workspace/reportes
 ENTRYPOINT ["python", "/app/script/procesar_job_emails.py", "--no-open"]
