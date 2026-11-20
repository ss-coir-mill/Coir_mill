FROM python:3.12-slim

WORKDIR /app

# Install system dependencies required for cryptography, PyMySQL, etc.
RUN apt-get update && apt-get install -y \
    gcc \
    libffi-dev \
    libssl-dev \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .

RUN pip install --no-cache-dir -r requirements.txt

COPY . .

# Expose the default port (Render overrides via $PORT)
EXPOSE 8000 10000

# Start Uvicorn bound to Render dynamic PORT or default 8000
CMD ["sh", "-c", "uvicorn main:app --host 0.0.0.0 --port ${PORT:-8000}"]

