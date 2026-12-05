# Official lightweight Python Alpine image
FROM python:3.12-alpine

# Environment variables:
# - PYTHONDONTWRITEBYTECODE: Prevents Python from writing .pyc files
# - PYTHONUNBUFFERED: Ensures output is flushed directly to console
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Create and use a non-root user for security
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

# Upgrade pip to latest version
RUN pip install --no-cache-dir --upgrade pip

# Install Python dependencies
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy the poker_game package
COPY poker_game/ ./poker_game/

# Switch to non-root user
USER appuser

# Default command to run the poker game
CMD ["python", "-m", "poker_game"]
