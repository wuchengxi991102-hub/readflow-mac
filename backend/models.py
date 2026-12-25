"""Shared Pydantic models for layout analysis and TTS synthesis."""

from typing import Literal
from pydantic import BaseModel, Field

from backend.config import DEFAULT_VOICE

Rect = tuple[float, float, float, float]


class OCRLine(BaseModel):
    text: str
    bbox: Rect = Field(..., description="[nx0, ny0, nx1, ny1], top-left origin in 0..1")
    char_boxes: list[Rect] = Field(default_factory=list)


class Segment(BaseModel):
    id: str
    raw_text: str
    spoken_text: str
    rects: list[Rect]
    skip_auto: bool = False
    fingerprint: str
    kind: Literal["prose", "table", "heading"] = "prose"


class AnalyzeRequest(BaseModel):
    lines: list[OCRLine]
    only_chinese: bool = True
    clean_citations: bool = True
    granularity: Literal["sentence", "clause"] = "sentence"
    recent_fingerprints: list[str] = Field(default_factory=list)


class AnalyzeResponse(BaseModel):
    segments: list[Segment]
    recommended_start_index: int = 0


class TTSRequest(BaseModel):
    text: str
    voice: str = DEFAULT_VOICE


class TTSResponse(BaseModel):
    audio_path: str
    cached: bool
    engine_used: str
