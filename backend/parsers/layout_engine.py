"""Smart academic layout analyzer: two-column prose, Chinese tables, tight rects, dedup."""

from __future__ import annotations

from dataclasses import dataclass
import difflib
import re
import statistics

from backend.models import AnalyzeRequest, AnalyzeResponse, OCRLine, Rect, Segment
from backend.parsers.text_cleaner import (
    clean_spoken_text,
    ends_complete_sentence,
    has_substantive_speech,
    is_math_or_formula,
    is_noise_line,
    is_pure_english_or_non_cjk,
    make_fingerprint,
    split_with_spans,
)

_TABLE_HEADER_RE = re.compile(r"^\s*(?:表\s*\d+|Table\s*\d+)\b", re.IGNORECASE)
_BULLET_START_RE = re.compile(r"^\s*(?:[•▪◆●○■▸►·]|\d+[\.、\)）]|\(\d+\)|[一二三四五六七八九十]+[、\.])")
_CJK_CHAR_RE = re.compile(r"[\u4e00-\u9fff]")


@dataclass
class _IndexedLine:
    uid: int
    text: str
    bbox: Rect
    char_boxes: list[Rect]

    @property
    def nx0(self) -> float:
        return self.bbox[0]

    @property
    def ny0(self) -> float:
        return self.bbox[1]

    @property
    def nx1(self) -> float:
        return self.bbox[2]

    @property
    def ny1(self) -> float:
        return self.bbox[3]

    @property
    def width(self) -> float:
        return max(0.0, self.nx1 - self.nx0)

    @property
    def height(self) -> float:
        return max(0.0, self.ny1 - self.ny0)

    @property
    def cx(self) -> float:
        return (self.nx0 + self.nx1) * 0.5

    @property
    def cy(self) -> float:
        return (self.ny0 + self.ny1) * 0.5


def _clamp_rect(r: Rect) -> Rect:
    x0, y0, x1, y1 = r
    nx0 = max(0.0, min(1.0, x0))
    ny0 = max(0.0, min(1.0, y0))
    nx1 = max(nx0, min(1.0, x1))
    ny1 = max(ny0, min(1.0, y1))
    return (round(nx0, 5), round(ny0, 5), round(nx1, 5), round(ny1, 5))


def _char_weight(ch: str) -> float:
    if _CJK_CHAR_RE.match(ch):
        return 2.0
    if ch.isspace():
        return 0.6
    return 1.0


def _ensure_char_boxes(line: _IndexedLine) -> list[Rect]:
    """Return 1-to-1 char_boxes for line.text, sanitizing whitespace & oversized boxes."""
    n = len(line.text)
    if n == 0:
        return []

    non_space_len = len(line.text.strip())
    zero_rect: Rect = (0.0, 0.0, 0.0, 0.0)

    if len(line.char_boxes) == n:
        valid = True
        sanitized: list[Rect] = []
        for ch, b in zip(line.text, line.char_boxes):
            if ch.isspace():
                sanitized.append(zero_rect)
                continue
            cx0, cy0, cx1, cy1 = _clamp_rect(b)
            cw = cx1 - cx0
            ch_h = cy1 - cy0
            if cw <= 0.0:
                valid = False
                break
            if non_space_len >= 4 and cw > max(0.22, line.width * 0.72):
                valid = False
                break
            if ch_h > max(0.09, line.height * 1.9):
                valid = False
                break
            vy0 = max(line.ny0, cy0)
            vy1 = min(line.ny1, cy1)
            if vy1 <= vy0:
                vy0, vy1 = line.ny0, line.ny1
            sanitized.append(_clamp_rect((cx0, vy0, cx1, vy1)))
        if valid:
            return sanitized

    # Visual width weighted interpolation fallback (whitespace stays zero-area sentinel).
    weights = [_char_weight(c) for c in line.text]
    total = sum(weights) or float(n)
    boxes: list[Rect] = []
    acc = 0.0
    for ch, w in zip(line.text, weights):
        x0 = line.nx0 + (acc / total) * line.width
        acc += w
        x1 = line.nx0 + (acc / total) * line.width
        if ch.isspace():
            boxes.append(zero_rect)
        else:
            boxes.append(_clamp_rect((x0, line.ny0, x1, line.ny1)))
    return boxes


def _needs_join_space(prev_text: str, next_text: str) -> bool:
    if not prev_text or not next_text:
        return False
    p = prev_text[-1]
    n = next_text[0]
    if p.isspace() or n.isspace():
        return False
    # No space between adjacent CJK characters or after CJK punctuation.
    if _CJK_CHAR_RE.match(p) or _CJK_CHAR_RE.match(n):
        return False
    if p in "，。；：！？、“”‘’（）【】《》—" or n in "，。；：！？、）】，。":
        return False
    if p == "-":
        return False
    return True


def _merge_lines_with_map(lines: list[_IndexedLine]) -> tuple[str, list[tuple[int, Rect] | None]]:
    """Join lines into one string while keeping a parallel char -> (line_uid, rect) map."""
    parts: list[str] = []
    char_map: list[tuple[int, Rect] | None] = []
    for idx, line in enumerate(lines):
        text = line.text.strip()
        if not text:
            continue
        # Align char_boxes to stripped text slice.
        full_boxes = _ensure_char_boxes(line)
        l_strip = len(line.text) - len(line.text.lstrip())
        r_strip = l_strip + len(text)
        boxes = full_boxes[l_strip:r_strip]

        if parts:
            prev_raw = parts[-1]
            # Handle English hyphenated word break at end of line.
            if (
                prev_raw.endswith("-")
                and len(prev_raw) >= 2
                and prev_raw[-2].isascii()
                and prev_raw[-2].isalpha()
                and text[0].isascii()
                and text[0].isalpha()
            ):
                parts[-1] = prev_raw[:-1]
                char_map.pop()
            elif _needs_join_space(prev_raw, text):
                parts.append(" ")
                char_map.append(None)

        parts.append(text)
        for box in boxes:
            char_map.append((line.uid, box))

    return "".join(parts), char_map


def _rects_for_span(
    char_map: list[tuple[int, Rect] | None],
    start: int,
    end: int,
    median_h: float = 0.03,
) -> list[Rect]:
    """Compute tight per-line rects, splitting wide horizontal gaps and capping height."""
    by_line_order: list[int] = []
    line_boxes: dict[int, list[Rect]] = {}
    for i in range(max(0, start), min(len(char_map), end)):
        entry = char_map[i]
        if entry is None:
            continue
        uid, box = entry
        x0, y0, x1, y1 = box
        # Skip whitespace / zero-area sentinel boxes.
        if (x1 - x0) <= 1e-5 or (y1 - y0) <= 1e-5:
            continue
        if uid not in line_boxes:
            by_line_order.append(uid)
            line_boxes[uid] = [(x0, y0, x1, y1)]
        else:
            line_boxes[uid].append((x0, y0, x1, y1))

    gap_limit = max(median_h * 1.8, 0.038)
    max_allowed_h = max(0.015, min(0.075, median_h * 1.75))
    rects: list[Rect] = []

    for uid in by_line_order:
        boxes = sorted(line_boxes[uid], key=lambda b: b[0])
        if not boxes:
            continue
        runs: list[list[float]] = [list(boxes[0])]
        for x0, y0, x1, y1 in boxes[1:]:
            cur = runs[-1]
            if x0 - cur[2] > gap_limit:
                runs.append([x0, y0, x1, y1])
            else:
                if x0 < cur[0]:
                    cur[0] = x0
                if y0 < cur[1]:
                    cur[1] = y0
                if x1 > cur[2]:
                    cur[2] = x1
                if y1 > cur[3]:
                    cur[3] = y1

        for rx0, ry0, rx1, ry1 in runs:
            rh = ry1 - ry0
            if rh > max_allowed_h:
                rcy = (ry0 + ry1) * 0.5
                ry0 = rcy - max_allowed_h * 0.5
                ry1 = rcy + max_allowed_h * 0.5
            rects.append(_clamp_rect((rx0, ry0, rx1, ry1)))

    return rects


_CONTINUATION_TAIL_CHARS = (
    "，", "、", ",", "：", ":", "的", "了", "在", "与", "和", "或", "及",
    "是", "为", "对", "将", "把", "从", "到", "=", "+", "-", "−", "×", "÷", "/", "(", "（",
)


def _stitch_inline_fragments(lines: list[_IndexedLine], median_h: float) -> list[_IndexedLine]:
    """Stitch same-row OCR fragments split by inline <code>, formulas, or font switches."""
    if len(lines) <= 1:
        return lines

    ordered = sorted(lines, key=lambda ln: (ln.ny0, ln.nx0))
    # Group observations into visual horizontal rows.
    rows: list[list[_IndexedLine]] = []
    for ln in ordered:
        placed = False
        for row in rows:
            ref = row[0]
            v_overlap = min(ln.ny1, ref.ny1) - max(ln.ny0, ref.ny0)
            min_h = max(1e-4, min(ln.height, ref.height))
            if (
                v_overlap >= 0.50 * min_h
                and abs(ln.cy - ref.cy) <= 0.50 * median_h
                and abs(ln.height - ref.height) <= 0.55 * median_h
            ):
                row.append(ln)
                placed = True
                break
        if not placed:
            rows.append([ln])

    def _is_multirow_gutter(x_left: float, x_right: float) -> bool:
        if x_right - x_left <= 0.018 or len(rows) < 3:
            return False
        clear_rows = 0
        for r in rows:
            if not any(b.nx0 < x_right - 0.004 and b.nx1 > x_left + 0.004 for b in r):
                clear_rows += 1
        return clear_rows >= 3

    gap_limit = max(median_h * 1.5, 0.030)
    stitched: list[_IndexedLine] = []
    for row in rows:
        row.sort(key=lambda ln: (ln.nx0, ln.ny0))
        cur = row[0]
        cur_boxes = _ensure_char_boxes(cur)
        for nxt in row[1:]:
            h_gap = nxt.nx0 - cur.nx1
            if h_gap <= gap_limit and not _is_multirow_gutter(cur.nx1, nxt.nx0):
                nxt_boxes = _ensure_char_boxes(nxt)
                need_space = _needs_join_space(cur.text.rstrip(), nxt.text.lstrip()) or h_gap > 0.006
                if need_space and not cur.text.endswith(" ") and not nxt.text.startswith(" "):
                    merged_text = cur.text + " " + nxt.text
                    merged_boxes = cur_boxes + [(0.0, 0.0, 0.0, 0.0)] + nxt_boxes
                else:
                    merged_text = cur.text + nxt.text
                    merged_boxes = cur_boxes + nxt_boxes
                merged_bbox = _clamp_rect((
                    min(cur.nx0, nxt.nx0),
                    min(cur.ny0, nxt.ny0),
                    max(cur.nx1, nxt.nx1),
                    max(cur.ny1, nxt.ny1),
                ))
                cur = _IndexedLine(uid=cur.uid, text=merged_text, bbox=merged_bbox, char_boxes=merged_boxes)
                cur_boxes = merged_boxes
            else:
                stitched.append(cur)
                cur = nxt
                cur_boxes = _ensure_char_boxes(cur)
        stitched.append(cur)

    stitched.sort(key=lambda ln: (ln.ny0, ln.nx0))
    return stitched


def _group_into_paragraphs(lines: list[_IndexedLine], median_h: float) -> list[list[_IndexedLine]]:
    if not lines:
        return []
    ordered = sorted(lines, key=lambda ln: (ln.ny0, ln.nx0))
    right_edge = max(ln.nx1 for ln in ordered)
    paragraphs: list[list[_IndexedLine]] = [[ordered[0]]]
    for ln in ordered[1:]:
        prev = paragraphs[-1][-1]
        v_gap = ln.ny0 - prev.ny1
        prev_stripped = prev.text.rstrip()
        prev_complete = ends_complete_sentence(prev_stripped)

        # Hard paragraph breaks (always split).
        split = False
        if v_gap > max(median_h * 2.6, 0.068):
            split = True
        elif _BULLET_START_RE.match(ln.text):
            split = True
        elif (
            abs(ln.height - prev.height) > max(median_h * 0.48, 0.010)
            and (prev.height > ln.height * 1.22 or ln.height > prev.height * 1.22)
        ):
            split = True
        elif not prev_complete:
            # Unfinished sentence continuation lock: friendly to airy webpage line-height!
            continues = (
                prev.nx1 >= right_edge - 0.16
                or prev_stripped.endswith(_CONTINUATION_TAIL_CHARS)
            )
            if not continues and v_gap > max(median_h * 1.65, 0.036):
                split = True
        else:
            # Previous line ended a complete sentence.
            if v_gap > max(median_h * 1.65, 0.036):
                split = True
            elif ln.nx0 - prev.nx0 > 0.03:
                split = True
            elif prev.nx1 < right_edge - 0.18:
                split = True

        if split:
            paragraphs.append([ln])
        else:
            paragraphs[-1].append(ln)
    return paragraphs


def _emit_segments_from_group(
    group: list[_IndexedLine],
    kind: str,
    req: AnalyzeRequest,
    out_segments: list[Segment],
    median_h: float = 0.03,
) -> None:
    if not group:
        return
    merged_text, char_map = _merge_lines_with_map(group)
    if not merged_text:
        return
    spans = split_with_spans(merged_text, req.granularity)
    for s0, e0 in spans:
        raw_text = merged_text[s0:e0].strip()
        if not raw_text:
            continue
        spoken = clean_spoken_text(raw_text, clean_citations=req.clean_citations)
        if not has_substantive_speech(spoken):
            continue
        rects = _rects_for_span(char_map, s0, e0, median_h=median_h)
        if not rects:
            # Fallback to union of group lines if somehow empty
            x0 = min(ln.nx0 for ln in group)
            y0 = min(ln.ny0 for ln in group)
            x1 = max(ln.nx1 for ln in group)
            y1 = max(ln.ny1 for ln in group)
            max_h = max(0.015, min(0.075, median_h * 1.75))
            if (y1 - y0) > max_h:
                cy = (y0 + y1) * 0.5
                y0, y1 = cy - max_h * 0.5, cy + max_h * 0.5
            rects = [_clamp_rect((x0, y0, x1, y1))]
        skip_auto = (
            req.only_chinese
            and is_pure_english_or_non_cjk(spoken)
            and not is_math_or_formula(raw_text)
        )
        fp = make_fingerprint(spoken)
        out_segments.append(
            Segment(
                id=f"s{len(out_segments)}",
                raw_text=raw_text,
                spoken_text=spoken,
                rects=rects,
                skip_auto=skip_auto,
                fingerprint=fp,
                kind=kind,  # type: ignore[arg-type]
            )
        )


def _find_best_gutter(lines: list[_IndexedLine]) -> float | None:
    """Find a vertical whitespace gutter splitting two columns in [0.30, 0.68]."""
    if len(lines) < 2:
        return None
    best_x: float | None = None
    best_score = -1.0
    # Scan candidate split positions every 0.01
    for step in range(30, 69):
        x = step * 0.01
        crossers = sum(1 for ln in lines if ln.nx0 + 0.008 < x < ln.nx1 - 0.008)
        if crossers > 0:
            continue
        left_count = sum(1 for ln in lines if ln.nx1 <= x + 0.008)
        right_count = sum(1 for ln in lines if ln.nx0 >= x - 0.008)
        if left_count == 0 or right_count == 0:
            continue
        # Score by balance and closeness to center
        left_gap = min(x - ln.nx1 for ln in lines if ln.nx1 <= x + 0.008)
        right_gap = min(ln.nx0 - x for ln in lines if ln.nx0 >= x - 0.008)
        gutter_w = left_gap + right_gap
        if gutter_w < 0.02:
            continue
        score = gutter_w * 4.0 + min(left_count, right_count) * 0.05 - abs(x - 0.5) * 0.25
        if score > best_score:
            best_score = score
            best_x = x
    return best_x


def _cluster_columns(lines: list[_IndexedLine], gap_threshold: float = 0.035) -> list[list[_IndexedLine]]:
    """Cluster lines into horizontal columns by x-interval overlap or small gap."""
    if not lines:
        return []
    # Build merged x-intervals of lines
    intervals = sorted(((ln.nx0, ln.nx1, ln) for ln in lines), key=lambda t: (t[0], t[1]))
    clusters: list[tuple[float, float, list[_IndexedLine]]] = []
    for x0, x1, ln in intervals:
        if not clusters:
            clusters.append((x0, x1, [ln]))
            continue
        c_x0, c_x1, c_lines = clusters[-1]
        if x0 <= c_x1 + gap_threshold:
            clusters[-1] = (min(c_x0, x0), max(c_x1, x1), c_lines + [ln])
        else:
            clusters.append((x0, x1, [ln]))
    return [c[2] for c in clusters]


def _classify_table_vs_columns(
    band: list[_IndexedLine],
    prev_full_line: _IndexedLine | None,
    median_h: float,
) -> tuple[str, list[list[_IndexedLine]] | float | None]:
    """Return ('table', col_clusters), ('two_col', x_split), or ('single', None)."""
    col_clusters = _cluster_columns(band, gap_threshold=0.035)
    if len(col_clusters) >= 3:
        return ("table", col_clusters)

    x_split = _find_best_gutter(band)
    if x_split is None and len(col_clusters) < 2:
        return ("single", None)

    # Check preceding table title header (e.g., "表2 面向不同论断的最低证据要求" or "Table 2 ...")
    if prev_full_line is not None:
        band_top = min(ln.ny0 for ln in band)
        if _TABLE_HEADER_RE.match(prev_full_line.text) and (band_top - prev_full_line.ny1) < 0.14:
            if len(col_clusters) >= 2:
                return ("table", col_clusters)
            assert x_split is not None
            left = [ln for ln in band if ln.cx < x_split]
            right = [ln for ln in band if ln.cx >= x_split]
            return ("table", [left, right])

    if len(col_clusters) == 2:
        left_col, right_col = col_clusters[0], col_clusters[1]
    else:
        assert x_split is not None
        left_col = [ln for ln in band if ln.cx < x_split]
        right_col = [ln for ln in band if ln.cx >= x_split]

    # Heuristic 3: short left-column row labels horizontally aligned with right-side cells
    left_widths = [ln.width for ln in left_col]
    left_lens = [len(ln.text.strip()) for ln in left_col]
    median_left_w = statistics.median(left_widths) if left_widths else 1.0
    median_left_len = statistics.median(left_lens) if left_lens else 999.0

    aligned_count = 0
    for l_ln in left_col:
        if any(abs(l_ln.ny0 - r_ln.ny0) < max(0.7 * median_h, 0.012) for r_ln in right_col):
            aligned_count += 1
    align_ratio = (aligned_count / len(left_col)) if left_col else 0.0

    if (median_left_w < 0.30 or median_left_len <= 10) and align_ratio >= 0.50:
        return ("table", [left_col, right_col])

    # Default to two-column prose if there is a clear gutter and multiple lines
    if x_split is not None and (len(left_col) >= 2 or len(right_col) >= 2):
        return ("two_col", x_split)

    # Single lines side-by-side at same height (like a 2-cell header row) read left-to-right
    if len(left_col) == 1 and len(right_col) == 1 and align_ratio >= 1.0:
        return ("table", [left_col, right_col])

    return ("single", None)


def _process_table_band(
    col_clusters: list[list[_IndexedLine]],
    median_h: float,
    req: AnalyzeRequest,
    out_segments: list[Segment],
) -> None:
    """Merge wrapped lines inside each cell and emit cells row-by-row left-to-right."""
    # Collect row anchor y-positions across all columns (lines that start rows).
    all_lines = [ln for col in col_clusters for ln in col]
    y_tol = max(0.70 * median_h, 0.014)

    cells: list[tuple[float, float, list[_IndexedLine]]] = []
    for col_idx, col_lines in enumerate(col_clusters):
        ordered = sorted(col_lines, key=lambda ln: (ln.ny0, ln.nx0))
        if not ordered:
            continue
        cur_cell = [ordered[0]]
        for ln in ordered[1:]:
            prev = cur_cell[-1]
            v_gap = ln.ny0 - prev.ny1
            # Check if another column starts a new aligned cell near ln.ny0
            other_col_aligned = any(
                abs(other.ny0 - ln.ny0) < y_tol
                for o_idx, o_col in enumerate(col_clusters)
                if o_idx != col_idx
                for other in o_col
            )
            # Check if this column is wrapped text inside an existing row
            if v_gap < max(0.85 * median_h, 0.020) and not other_col_aligned:
                cur_cell.append(ln)
            else:
                cell_y = cur_cell[0].ny0
                cell_x = min(x.nx0 for x in cur_cell)
                cells.append((cell_y, cell_x, cur_cell))
                cur_cell = [ln]
        cell_y = cur_cell[0].ny0
        cell_x = min(x.nx0 for x in cur_cell)
        cells.append((cell_y, cell_x, cur_cell))

    # Bucket cells into horizontal rows using y_tol, then sort each row left-to-right.
    cells.sort(key=lambda c: (c[0], c[1]))
    rows: list[list[tuple[float, float, list[_IndexedLine]]]] = []
    for cell in cells:
        if not rows:
            rows.append([cell])
            continue
        row_anchor_y = rows[-1][0][0]
        if abs(cell[0] - row_anchor_y) <= y_tol:
            rows[-1].append(cell)
        else:
            rows.append([cell])

    # Safety fallback in case empty
    if not rows and all_lines:
        _emit_segments_from_group(all_lines, "table", req, out_segments, median_h=median_h)
        return

    for row in rows:
        row.sort(key=lambda c: c[1])
        for _, _, cell_lines in row:
            _emit_segments_from_group(cell_lines, "table", req, out_segments, median_h=median_h)


def _is_full_width_line(ln: _IndexedLine) -> bool:
    if ln.width > 0.65:
        return True
    if ln.width > 0.42 and ln.nx0 < 0.38 and ln.nx1 > 0.62:
        return True
    return False


def _fuzzy_match_fingerprint(fp: str, recent_fps: list[str]) -> bool:
    if len(fp) < 4:
        return False
    for rfp in recent_fps:
        if len(rfp) < 4:
            continue
        if fp == rfp:
            return True
        if len(fp) >= 6 and len(rfp) >= 6:
            if fp in rfp or rfp in fp:
                shorter = min(len(fp), len(rfp))
                longer = max(len(fp), len(rfp))
                if shorter / longer >= 0.80:
                    return True
            ratio = difflib.SequenceMatcher(None, fp, rfp).ratio()
            if ratio >= 0.85:
                return True
    return False


def _compute_recommended_start_index(
    segments: list[Segment],
    recent_fingerprints: list[str],
) -> int:
    if not segments or not recent_fingerprints:
        return 0
    recent = [make_fingerprint(x) for x in recent_fingerprints if x]
    recent = [x for x in recent if len(x) >= 4]
    if not recent:
        return 0

    limit = max(1, int(len(segments) * 0.75) + 1)
    highest_matched = -1
    for idx in range(min(limit, len(segments))):
        if _fuzzy_match_fingerprint(segments[idx].fingerprint, recent):
            highest_matched = idx

    if highest_matched == -1:
        return 0

    next_idx = highest_matched + 1
    while next_idx < len(segments) and segments[next_idx].skip_auto:
        next_idx += 1
    return next_idx if next_idx < len(segments) else len(segments)


def analyze_ocr_lines(req: AnalyzeRequest) -> AnalyzeResponse:
    """Analyze OCR lines into ordered reading segments with tight character rects."""
    if not req.lines:
        return AnalyzeResponse(segments=[], recommended_start_index=0)

    heights = [max(0.0, ln.bbox[3] - ln.bbox[1]) for ln in req.lines if ln.text.strip()]
    median_h = statistics.median(heights) if heights else 0.025

    filtered: list[_IndexedLine] = []
    total_raw = len(req.lines)
    for uid, raw_ln in enumerate(req.lines):
        if is_noise_line(raw_ln.text, raw_ln.bbox, median_h, total_raw):
            continue
        filtered.append(
            _IndexedLine(
                uid=uid,
                text=raw_ln.text,
                bbox=_clamp_rect(raw_ln.bbox),
                char_boxes=raw_ln.char_boxes,
            )
        )

    if not filtered:
        return AnalyzeResponse(segments=[], recommended_start_index=0)

    filtered.sort(key=lambda ln: (ln.ny0, ln.nx0))

    filtered = _stitch_inline_fragments(filtered, median_h)

    # Detect which lines share their vertical row with a horizontally separated neighbor
    # (two-column prose or table cell). Standalone lines on single-column webpages have False.
    n_filt = len(filtered)
    has_side_neighbor = [False] * n_filt
    for i in range(n_filt):
        a = filtered[i]
        for j in range(i + 1, n_filt):
            b = filtered[j]
            v_overlap = min(a.ny1, b.ny1) - max(a.ny0, b.ny0)
            if v_overlap > -0.25 * median_h:
                if b.nx0 > a.nx1 + 0.02 or a.nx0 > b.nx1 + 0.02:
                    has_side_neighbor[i] = True
                    has_side_neighbor[j] = True

    # Partition into vertical bands: "table_title", "single_col", and "multi_candidate".
    # Crucially, a wrapped narrow tail line with NO side neighbor attaches to the preceding
    # "single_col" band instead of breaking the sentence at the end of line 1!
    bands: list[tuple[str, list[_IndexedLine]]] = []
    for i, ln in enumerate(filtered):
        if _TABLE_HEADER_RE.match(ln.text):
            bands.append(("table_title", [ln]))
        elif _is_full_width_line(ln):
            if bands and bands[-1][0] == "single_col":
                bands[-1][1].append(ln)
            else:
                bands.append(("single_col", [ln]))
        elif (
            not has_side_neighbor[i]
            and bands
            and bands[-1][0] == "single_col"
            and abs(ln.nx0 - bands[-1][1][-1].nx0) <= 0.08
            and (ln.ny0 - bands[-1][1][-1].ny1) <= max(median_h * 2.4, 0.058)
        ):
            bands[-1][1].append(ln)
        else:
            if bands and bands[-1][0] == "multi_candidate":
                bands[-1][1].append(ln)
            else:
                bands.append(("multi_candidate", [ln]))

    out_segments: list[Segment] = []
    prev_full_line: _IndexedLine | None = None

    for band_type, band_lines in bands:
        if band_type == "table_title":
            ln = band_lines[0]
            _emit_segments_from_group([ln], "heading", req, out_segments, median_h=median_h)
            prev_full_line = ln
            continue

        if band_type == "single_col":
            for para in _group_into_paragraphs(band_lines, median_h):
                kind = "heading" if (len(para) == 1 and para[0].height > median_h * 1.28) else "prose"
                _emit_segments_from_group(para, kind, req, out_segments, median_h=median_h)
            prev_full_line = band_lines[-1]
            continue

        # "multi_candidate" band: classify as table, two-column prose, or single-column prose.
        # Group consecutive lines separated by huge vertical gaps into sub-bands first so a
        # table and a following prose section without a full-width header don't conflate.
        sub_bands: list[list[_IndexedLine]] = [[band_lines[0]]]
        for ln in band_lines[1:]:
            max_y = max(x.ny1 for x in sub_bands[-1])
            if ln.ny0 - max_y > max(median_h * 2.2, 0.055):
                sub_bands.append([ln])
            else:
                sub_bands[-1].append(ln)

        for sb_idx, sb in enumerate(sub_bands):
            ref_prev = prev_full_line if sb_idx == 0 else None
            mode, payload = _classify_table_vs_columns(sb, ref_prev, median_h)
            if mode == "table":
                assert isinstance(payload, list)
                _process_table_band(payload, median_h, req, out_segments)
            elif mode == "two_col":
                assert isinstance(payload, float)
                left = [ln for ln in sb if ln.cx < payload]
                right = [ln for ln in sb if ln.cx >= payload]
                for para in _group_into_paragraphs(left, median_h):
                    _emit_segments_from_group(para, "prose", req, out_segments, median_h=median_h)
                for para in _group_into_paragraphs(right, median_h):
                    _emit_segments_from_group(para, "prose", req, out_segments, median_h=median_h)
            else:
                for para in _group_into_paragraphs(sb, median_h):
                    _emit_segments_from_group(para, "prose", req, out_segments, median_h=median_h)

        prev_full_line = None

    rec_start = _compute_recommended_start_index(out_segments, req.recent_fingerprints)
    return AnalyzeResponse(segments=out_segments, recommended_start_index=rec_start)
