"""ReadFlow-Mac FastAPI backend entry point."""

from __future__ import annotations

from contextlib import asynccontextmanager
import time

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from backend.api.layout import router as layout_router
from backend.api.settings_page import router as settings_router
from backend.api.tts import router as tts_router
from backend.config import AUDIO_CACHE_DIR


def prune_audio_cache(max_age_hours: float = 24.0, max_total_mb: float = 30.0) -> int:
    """Silently prune stale or oversized audio cache files on startup (zero background timers)."""
    if not AUDIO_CACHE_DIR.is_dir():
        return 0
    now = time.time()
    cutoff = now - max_age_hours * 3600.0
    max_bytes = int(max_total_mb * 1024 * 1024)
    removed = 0
    kept: list[tuple[float, int, object]] = []

    for p in AUDIO_CACHE_DIR.iterdir():
        if not p.is_file():
            continue
        try:
            st = p.stat()
        except OSError:
            continue
        if st.st_mtime < cutoff:
            try:
                p.unlink()
                removed += 1
            except OSError:
                pass
        else:
            kept.append((st.st_mtime, st.st_size, p))

    # Enforce total size cap (evict oldest first).
    total = sum(size for _, size, _ in kept)
    if total > max_bytes:
        kept.sort(key=lambda item: item[0])  # oldest first
        for _, size, p in kept:
            if total <= max_bytes:
                break
            try:
                p.unlink()
                total -= size
                removed += 1
            except OSError:
                pass

    return removed


@asynccontextmanager
async def lifespan(_app: FastAPI):
    prune_audio_cache(max_age_hours=24.0, max_total_mb=30.0)
    yield


app = FastAPI(title="ReadFlow-Mac Backend", version="0.1.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(layout_router)
app.include_router(tts_router)
app.include_router(settings_router)


@app.get("/api/health")
async def health() -> dict[str, str]:
    return {"status": "ok"}
