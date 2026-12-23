# syntax=docker/dockerfile:1
FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

RUN pip install --no-cache-dir "fastapi==0.115.*" "uvicorn[standard]==0.32.*"

RUN useradd -m -u 10001 runner
WORKDIR /home/runner/app

RUN cat > main.py <<'EOF'
import os, resource, subprocess, sys, tempfile
from fastapi import FastAPI
from pydantic import BaseModel

app = FastAPI()

class Run(BaseModel):
    code: str
    timeout: int = 10

def limits():
    resource.setrlimit(resource.RLIMIT_CPU, (10, 10))
    resource.setrlimit(resource.RLIMIT_AS, (512 * 1024 * 1024, 512 * 1024 * 1024))
    resource.setrlimit(resource.RLIMIT_NPROC, (64, 64))
    resource.setrlimit(resource.RLIMIT_FSIZE, (10 * 1024 * 1024, 10 * 1024 * 1024))

@app.get("/health")
def health():
    return {"ok": True}

@app.post("/run")
def run(r: Run):
    with tempfile.NamedTemporaryFile("w", suffix=".py", dir="/tmp", delete=False) as f:
        f.write(r.code)
        path = f.name
    try:
        p = subprocess.run(
            [sys.executable, path], capture_output=True, text=True,
            timeout=r.timeout, preexec_fn=limits, cwd="/tmp",
        )
        return {"exit": p.returncode, "stdout": p.stdout[-8000:], "stderr": p.stderr[-8000:]}
    except subprocess.TimeoutExpired:
        return {"exit": 124, "stdout": "", "stderr": "timeout"}
    finally:
        os.unlink(path)
EOF

RUN chown -R runner:runner /home/runner/app
USER runner
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=15s \
    CMD curl -fsS http://127.0.0.1:8080/health || exit 1

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8080"]