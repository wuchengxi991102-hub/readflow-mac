"""Unit and integration tests for ReadFlow-Mac layout engine and text cleaner."""

from __future__ import annotations

from backend.models import AnalyzeRequest, OCRLine
from backend.parsers.layout_engine import analyze_ocr_lines
from backend.parsers.text_cleaner import clean_spoken_text, split_with_spans


def _make_line(text: str, nx0: float, ny0: float, nx1: float, ny1: float) -> OCRLine:
    n = len(text)
    w = (nx1 - nx0) / max(n, 1)
    char_boxes = [
        (nx0 + i * w, ny0, nx0 + (i + 1) * w, ny1)
        for i in range(n)
    ]
    return OCRLine(text=text, bbox=(nx0, ny0, nx1, ny1), char_boxes=char_boxes)


def test_clean_citations_and_units() -> None:
    raw = "该抗菌肽对耐药菌 MRSA 的 MIC 低至 4 μg/mL [12, 13-15]，优于对照 (Smith et al., 2024)。"
    cleaned = clean_spoken_text(raw, clean_citations=True)
    assert "[12" not in cleaned
    assert "Smith et al." not in cleaned
    assert "MRSA" in cleaned
    assert "MIC" in cleaned
    assert "4 微克每毫升" in cleaned

    raw2 = "浓度 ≥ 10 μM 且抑制率变化 ± 2.5% https://example.com/paper"
    cleaned2 = clean_spoken_text(raw2, clean_citations=True)
    assert "大于等于" in cleaned2
    assert "微摩尔" in cleaned2
    assert "正负" in cleaned2
    assert "https://" not in cleaned2


def test_sentence_split_abbreviations_and_clauses() -> None:
    text = "如图所示 Fig. 1 表明 IC50 为 3.14 μM。随后我们评估了体内毒性，并观察到肺部感染负荷显著降低，安全性良好。"
    spans = split_with_spans(text, granularity="sentence")
    sentences = [text[a:b] for a, b in spans]
    assert len(sentences) == 2
    assert "Fig. 1" in sentences[0]
    assert "3.14" in sentences[0]

    clause_spans = split_with_spans(text, granularity="clause")
    clauses = [text[a:b] for a, b in clause_spans]
    assert len(clauses) >= 3


def test_two_column_academic_paper_order() -> None:
    lines = [
        # Top spanning title
        _make_line("新型吸入式抗菌肽肺部递送研究综述", 0.12, 0.08, 0.88, 0.12),
        # Left column paragraphs
        _make_line("左栏第一句描述了细菌性肺炎的临床挑战。", 0.08, 0.20, 0.45, 0.23),
        _make_line("左栏第二句说明传统静脉给药在肺区浓度不足。", 0.08, 0.24, 0.45, 0.27),
        _make_line("左栏第三句总结了雾化吸入的潜在优势。", 0.08, 0.30, 0.45, 0.33),
        # Right column paragraphs
        _make_line("右栏第一句讨论了黏液屏障对药物扩散的阻碍。", 0.54, 0.20, 0.91, 0.23),
        _make_line("右栏第二句展示了表面活性剂相容性实验结果。", 0.54, 0.24, 0.91, 0.27),
        _make_line("右栏第三句提出了下一步转化验证方案。", 0.54, 0.30, 0.91, 0.33),
        # Noise: page number at bottom
        _make_line("12", 0.48, 0.96, 0.52, 0.985),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    texts = [seg.spoken_text for seg in resp.segments]
    assert texts[0] == "新型吸入式抗菌肽肺部递送研究综述"
    assert "左栏第一句" in texts[1]
    assert "左栏第二句" in texts[2]
    assert "左栏第三句" in texts[3]
    assert "右栏第一句" in texts[4]
    assert "右栏第二句" in texts[5]
    assert "右栏第三句" in texts[6]
    assert not any(t.strip() == "12" for t in texts)


def test_chinese_table_row_by_row_matching_user_screenshot() -> None:
    lines = [
        _make_line("表2 面向不同论断的最低证据要求", 0.08, 0.10, 0.65, 0.16),
        # Header row
        _make_line("拟支持的论断", 0.10, 0.24, 0.29, 0.29),
        _make_line("所需核心证据", 0.60, 0.24, 0.78, 0.29),
        # Data row 1 (right column wraps to second line)
        _make_line("改善肺内递送", 0.10, 0.38, 0.29, 0.43),
        _make_line("感染肺区沉积、目标微区共定", 0.60, 0.38, 0.95, 0.43),
        _make_line("剂量对照", 0.60, 0.46, 0.73, 0.51),
        # Data row 2
        _make_line("增强杀菌效力", 0.10, 0.58, 0.29, 0.63),
        _make_line("生物膜清除与存活率改善", 0.60, 0.58, 0.90, 0.63),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    texts = [seg.spoken_text for seg in resp.segments]
    assert texts[0] == "表2 面向不同论断的最低证据要求"
    assert texts[1] == "拟支持的论断"
    assert texts[2] == "所需核心证据"
    assert texts[3] == "改善肺内递送"
    assert "感染肺区沉积" in texts[4] and "剂量对照" in texts[4]
    assert texts[5] == "增强杀菌效力"
    assert texts[6] == "生物膜清除与存活率改善"
    # Verify table rects never span across the empty middle gap between columns!
    for seg in resp.segments[1:]:
        for x0, _, x1, _ in seg.rects:
            assert not (x0 < 0.32 and x1 > 0.58), f"Rect spanned column gap: {seg}"


def test_bilingual_filtering_keeps_chinese_with_english_terms() -> None:
    lines = [
        _make_line("This is a full English paragraph describing antimicrobial peptide delivery.", 0.08, 0.12, 0.88, 0.16),
        _make_line("该抗菌肽对耐药菌 MRSA 的 MIC 低至 2 μg/mL [1,2]。", 0.08, 0.22, 0.88, 0.26),
        _make_line("Another English sentence with IC50 values.", 0.08, 0.32, 0.80, 0.36),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    assert len(resp.segments) == 3
    assert resp.segments[0].skip_auto is True
    assert resp.segments[1].skip_auto is False
    assert "MRSA" in resp.segments[1].spoken_text
    assert resp.segments[2].skip_auto is True

    resp_all = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=False))
    assert all(not seg.skip_auto for seg in resp_all.segments)


def test_scroll_overlap_deduplication() -> None:
    lines = [
        _make_line("这是上一屏已经读过的第一句内容。", 0.08, 0.12, 0.85, 0.16),
        _make_line("这是上一屏已经读过的第二句内容。", 0.08, 0.20, 0.85, 0.24),
        _make_line("这是新滚进屏幕需要继续朗读的第三句。", 0.08, 0.28, 0.85, 0.32),
        _make_line("这是新滚进屏幕的第四句总结内容。", 0.08, 0.36, 0.85, 0.40),
    ]
    first_pass = analyze_ocr_lines(AnalyzeRequest(lines=lines))
    seen_fps = [first_pass.segments[0].fingerprint, first_pass.segments[1].fingerprint]

    second_pass = analyze_ocr_lines(AnalyzeRequest(lines=lines, recent_fingerprints=seen_fps))
    assert second_pass.recommended_start_index == 2
    assert "第三句" in second_pass.segments[second_pass.recommended_start_index].spoken_text


def test_margin_and_chart_noise_filtered() -> None:
    lines = [
        _make_line("101", 0.02, 0.20, 0.05, 0.22),  # left margin line number
        _make_line("102", 0.02, 0.25, 0.05, 0.27),  # left margin line number
        _make_line("0.5", 0.40, 0.60, 0.44, 0.62),  # chart tick
        _make_line("***", 0.55, 0.60, 0.59, 0.62),  # significance stars
        _make_line("ns", 0.65, 0.60, 0.68, 0.62),   # non-significant marker
        _make_line("A", 0.10, 0.50, 0.12, 0.515),   # small panel letter
        _make_line("这是正文中的核心实验结论段落。", 0.10, 0.20, 0.85, 0.25),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    assert len(resp.segments) == 1
    assert "核心实验结论" in resp.segments[0].spoken_text


def test_single_column_multiline_sentence_merging() -> None:
    lines = [
        _make_line("为了验证新型吸入式抗菌肽在急性肺部细菌感染模型中的递送效率", 0.08, 0.20, 0.92, 0.23),
        _make_line("以及其对生物膜内部耐药菌群的深层穿透与杀灭效果我们开展了", 0.08, 0.24, 0.92, 0.27),
        _make_line("系统的多剂量雾化给药和组织共定位显微成像对照实验。", 0.08, 0.28, 0.92, 0.31),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    assert len(resp.segments) == 1
    seg = resp.segments[0]
    assert "为了验证" in seg.spoken_text
    assert "对照实验。" in seg.spoken_text
    assert len(seg.rects) == 3


def test_corrupted_char_boxes_and_wide_horizontal_gaps_never_make_giant_rect() -> None:
    # Line 1: whitespace has corrupted full-screen bbox (0, 0, 1, 1); should fall back cleanly.
    bad_text = "抗菌肽 效果很好"
    bad_boxes = [(0.10 + i * 0.03, 0.20, 0.13 + i * 0.03, 0.23) for i in range(len(bad_text))]
    bad_boxes[3] = (0.0, 0.0, 1.0, 1.0)
    # Line 2: normal height chars but huge horizontal blank gap between 0.25 and 0.62.
    gap_text = "左列词    右列词"
    gap_boxes = [
        (0.10, 0.30, 0.15, 0.33),
        (0.15, 0.30, 0.20, 0.33),
        (0.20, 0.30, 0.25, 0.33),
        (0.0, 0.0, 0.0, 0.0),
        (0.0, 0.0, 0.0, 0.0),
        (0.0, 0.0, 0.0, 0.0),
        (0.0, 0.0, 0.0, 0.0),
        (0.62, 0.30, 0.67, 0.33),
        (0.67, 0.30, 0.72, 0.33),
        (0.72, 0.30, 0.77, 0.33),
    ]
    # Line 3: abnormally tall box height = 0.35 -> must be capped.
    tall_text = "异常高度文本"
    tall_boxes = [(0.10 + i * 0.04, 0.45, 0.14 + i * 0.04, 0.80) for i in range(len(tall_text))]

    lines = [
        OCRLine(text="常规对照第一行文本高度参考。", bbox=(0.10, 0.08, 0.50, 0.11)),
        OCRLine(text="常规对照第二行文本高度参考。", bbox=(0.10, 0.12, 0.50, 0.15)),
        OCRLine(text=bad_text, bbox=(0.10, 0.20, 0.36, 0.23), char_boxes=bad_boxes),
        OCRLine(text=gap_text, bbox=(0.10, 0.30, 0.77, 0.33), char_boxes=gap_boxes),
        OCRLine(text=tall_text, bbox=(0.10, 0.45, 0.34, 0.80), char_boxes=tall_boxes),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    # Verify NO emitted rect ever has giant height > 0.075 or spans across 0.25..0.62 gap.
    for seg in resp.segments:
        for x0, y0, x1, y1 in seg.rects:
            assert (y1 - y0) <= 0.076, f"Rect height not capped: {seg}"
            if "左列词" in seg.raw_text:
                assert not (x0 < 0.27 and x1 > 0.60), f"Rect bridged wide horizontal gap: {seg}"
    gap_seg = next(s for s in resp.segments if "左列词" in s.raw_text)
    assert len(gap_seg.rects) == 2


def test_runoob_cross_line_wrapped_tail_merges_into_one_sentence() -> None:
    lines = [
        _make_line("线性回归通过最小化均方误差来拟合输入特征与目标值之间的", 0.08, 0.20, 0.96, 0.228),
        _make_line("线性关系，即 y = w*x + b。", 0.08, 0.260, 0.42, 0.288),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    assert len(resp.segments) == 1
    seg = resp.segments[0]
    assert "拟合输入特征与目标值之间的线性关系" in seg.spoken_text
    assert "等于" in seg.spoken_text and "乘以" in seg.spoken_text and "加" in seg.spoken_text
    assert len(seg.rects) == 2


def test_inline_code_fragments_on_same_line_stitch_cleanly() -> None:
    lines = [
        _make_line("在 Python 中计算", 0.08, 0.30, 0.28, 0.33),
        _make_line("5 ÷ 2", 0.295, 0.30, 0.37, 0.33),
        _make_line("会得到 2.5。", 0.385, 0.30, 0.54, 0.33),
    ]
    resp = analyze_ocr_lines(AnalyzeRequest(lines=lines, only_chinese=True))
    assert len(resp.segments) == 1
    assert "5 除以 2" in resp.segments[0].spoken_text
    assert "52" not in resp.segments[0].spoken_text


def test_ml_and_math_symbols_spoken_naturally() -> None:
    assert "5 除以 2" in clean_spoken_text("5÷2")
    assert "5 除以 2" in clean_spoken_text("5 / 2")
    assert "5 整除 2" in clean_spoken_text("5 // 2")
    assert "5 取余 2" in clean_spoken_text("5 % 2")
    assert "x 的平方" in clean_spoken_text("x ** 2")
    assert "R 的平方" in clean_spoken_text("R²")
    assert "w 的转置" in clean_spoken_text("w^T")

    # Hyphenated English ML terms must NOT be turned into subtraction.
    ml_terms = clean_spoken_text("k-means 与 self-attention 模型")
    assert "k-means" in ml_terms
    assert "self-attention" in ml_terms
    assert "减" not in ml_terms

    # Greek letters read aloud clearly.
    greek = clean_spoken_text("学习率 α 与正则项 λ、均值 μ、标准差 σ")
    assert all(w in greek for w in ("阿尔法", "兰姆达", "缪", "西格玛"))

    # Standalone math formula line must NOT be skipped when only_chinese=True!
    resp = analyze_ocr_lines(
        AnalyzeRequest(
            lines=[_make_line("y = w*x + b", 0.12, 0.40, 0.40, 0.43)],
            only_chinese=True,
        )
    )
    assert len(resp.segments) == 1
    assert resp.segments[0].skip_auto is False
    assert "y 等于 w 乘以 x 加 b" == resp.segments[0].spoken_text


