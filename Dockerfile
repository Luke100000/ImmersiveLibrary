# Build stage
FROM ghcr.io/astral-sh/uv:bookworm-slim AS builder

# Install git and g++
RUN apt-get update && apt-get install -y git g++

ENV UV_COMPILE_BYTECODE=1
ENV UV_LINK_MODE=copy
ENV UV_PYTHON_INSTALL_DIR=/python
ENV UV_PYTHON_PREFERENCE=only-managed
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright

RUN uv python install 3.13

WORKDIR /app

RUN --mount=type=cache,target=/root/.cache/uv \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    uv sync --locked --no-install-project --no-dev

COPY pyproject.toml uv.lock /app/
COPY immersive_library/ /app/immersive_library/
COPY static/ /app/static/
COPY templates/ /app/templates/

# Fetch furniture assets
COPY scripts/fetch_textures.sh /app/scripts/
RUN /app/scripts/fetch_textures.sh && rm -rf /app/.cache

RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --locked --all-groups --no-group dev

# Install Playwright Chromium for headless rendering
RUN /app/.venv/bin/playwright install chromium

# Final stage
FROM debian:bookworm-slim

# Create a non-root user
RUN apt-get update && apt-get install -y \
    libatomic1 \
    libglib2.0-0 \
    libnss3 \
    libatk-bridge2.0-0 \
    libatk1.0-0 \
    libx11-6 \
    libxcomposite1 \
    libxdamage1 \
    libxext6 \
    libxfixes3 \
    libxrandr2 \
    libgbm1 \
    libxcb1 \
    libxkbcommon0 \
    libcups2 \
    libdrm2 \
    libasound2 \
    libcairo2 \
    libpango-1.0-0 \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -r app && useradd -r -g app app

# Copy Python runtime and app
COPY --from=builder --chown=app:app /python /python
COPY --from=builder --chown=app:app /app /app
COPY --from=builder --chown=app:app /ms-playwright /ms-playwright

# Environment
ENV PATH="/app/.venv/bin:$PATH"
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright
ENV FASTAPI_WORKERS=2
ENV REDIS_HOST="redis"
ENV DATABASE_URL="sqlite:////data/database.db"
WORKDIR /app

# Switch to non-root user
USER app

# Verify Playwright driver and Chromium shared libraries are present
RUN playwright --version \
    && python -c 'from pathlib import Path; import subprocess; bins = [p for p in Path("/ms-playwright").rglob("*") if p.is_file() and p.name in {"chrome", "chrome-headless-shell"}]; assert bins, "No Chromium binaries found"; missing = [f"{b}: {line.strip()}" for b in bins for line in subprocess.check_output(["ldd", str(b)], text=True).splitlines() if "not found" in line]; assert not missing, "\n".join(missing)'

# Prepare the database and run FastAPI with configurable workers
CMD python -m immersive_library.database.prepare && exec fastapi run --host 0.0.0.0 --workers $FASTAPI_WORKERS /app/immersive_library/main.py
