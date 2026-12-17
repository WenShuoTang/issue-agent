FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    ISSUE_AGENT_DATA_DIR=/app/data

WORKDIR /app
COPY requirements.txt ./
RUN pip install -r requirements.txt

COPY issue_agent ./issue_agent
COPY README.md ./

RUN mkdir -p /app/data
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --retries=3 \
  CMD python -c "import os, urllib.request; urllib.request.urlopen('http://127.0.0.1:' + (os.getenv('PORT') or '8000') + '/readyz', timeout=4)"

# 作业队列和 SSE 事件保存在进程内，所有请求需要路由到同一个进程。
CMD ["sh", "-c", "exec python -m uvicorn issue_agent.api.app:app --host 0.0.0.0 --port \"${PORT:-8000}\" --workers 1"]
