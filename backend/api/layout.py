"""Layout analysis endpoint."""

from fastapi import APIRouter

from backend.models import AnalyzeRequest, AnalyzeResponse
from backend.parsers.layout_engine import analyze_ocr_lines

router = APIRouter(prefix="/api/layout", tags=["layout"])


@router.post("/analyze", response_model=AnalyzeResponse)
async def analyze_layout(req: AnalyzeRequest) -> AnalyzeResponse:
    return analyze_ocr_lines(req)
