"""Text cleaning, math/ML symbol verbalization, noise filtering, sentence splitting."""

from __future__ import annotations

import re

from backend.models import Rect

_CJK_RE = re.compile(r"[\u4e00-\u9fff]")
_ASCII_LETTER_RE = re.compile(r"[A-Za-z]")
_SUBSTANTIVE_WORD_RE = re.compile(
    r"[A-Za-z]{2,}|\d+\s*[A-Za-z\u4e00-\u9fff]|[A-Za-z\u4e00-\u9fff]\s*\d+|\d+\s*(?:除以|整除|乘以|加|减|取余|等于)"
)

# Bracket citations like [1], [12, 13-15], [1,2;5], ［12］
_BRACKET_CITATION_RE = re.compile(
    r"[\[\［]\s*\d+(?:\s*[-–—~～,，;；]\s*\d+)*\s*[\]\］]"
)

# Parenthetical academic citations like (Smith et al., 2024), (Wang & Li, 2023; Lee, 2021)
_PAREN_CITATION_RE = re.compile(
    r"[\(\（]\s*[A-Z][A-Za-z\-']*(?:\s+(?:et\s+al\.?|and|&)\s*[A-Za-z\-']*\.?)?"
    r"(?:\s*,?\s*(?:19|20)\d{2}[a-z]?)"
    r"(?:\s*[;；]\s*[A-Z][^()（）]{0,60}?(?:19|20)\d{2}[a-z]?)*\s*[\)\）]"
)

_URL_RE = re.compile(r"https?://\S+", re.IGNORECASE)
_DOI_RE = re.compile(r"\bdoi\s*:\s*10\.\S+", re.IGNORECASE)
_LEADING_BULLET_RE = re.compile(r"^[\s•▪◆◇●○■□▸▹►▻·\-–—\*]+(?=\S)")

# Math / ML formula detection
_MATH_UNICODE_RE = re.compile(r"[÷×=≠≈≤≥±∑∏∫√∂∇∈∉∞²³ᵀ⁻¹\u0391-\u03c9\u2080-\u2089\u208a-\u208e\u1d62\u2c7c\u2096\u2099\u2098ŷȳ]")
_BINARY_OP_RE = re.compile(
    r"(?:[0-9A-Za-z_)\]])\s*(?:==|!=|>=|<=|//|\*\*|[+\-*/=%^<>])\s*(?:[0-9A-Za-z_(])"
)
_HYPHEN_WORD_RE = re.compile(r"^[A-Za-z]{2,}-[A-Za-z]{2,}$")

# Ordered scientific unit replacements (must run BEFORE `/` division rule).
_UNIT_REPLACEMENTS: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"[μµu]g\s*/\s*m[lL]"), "微克每毫升"),
    (re.compile(r"mg\s*/\s*m[lL]"), "毫克每毫升"),
    (re.compile(r"ng\s*/\s*m[lL]"), "纳克每毫升"),
    (re.compile(r"km\s*/\s*h\b", re.IGNORECASE), "千米每小时"),
    (re.compile(r"\bm\s*/\s*s\b"), "米每秒"),
    (re.compile(r"mol\s*/\s*[lL]\b"), "摩尔每升"),
    (re.compile(r"[μµ]g\b"), "微克"),
    (re.compile(r"[μµ]M\b"), "微摩尔"),
    (re.compile(r"nM\b"), "纳摩尔"),
    (re.compile(r"mM\b"), "毫摩尔"),
    (re.compile(r"m[lL]\b"), "毫升"),
    (re.compile(r"[μµ][lL]\b"), "微升"),
    (re.compile(r"[μµ]m\b"), "微米"),
]

_SUBSCRIPT_MAP = str.maketrans({
    "₀": " 0",
    "₁": " 1",
    "₂": " 2",
    "₃": " 3",
    "₄": " 4",
    "₅": " 5",
    "₆": " 6",
    "₇": " 7",
    "₈": " 8",
    "₉": " 9",
    "₊": " 加 ",
    "₋": " 减 ",
    "₌": " 等于 ",
    "₍": "(",
    "₎": ")",
    "ᵢ": " i",
    "ⱼ": " j",
    "ₖ": " k",
    "ₙ": " n",
    "ₘ": " m",
})

_GREEK_MAP: list[tuple[str, str]] = [
    ("α", " 阿尔法 "),
    ("β", " 贝塔 "),
    ("γ", " 伽马 "),
    ("δ", " 德尔塔 "),
    ("Δ", " 德尔塔 "),
    ("ε", " 艾普西隆 "),
    ("η", " 伊塔 "),
    ("θ", " 西塔 "),
    ("λ", " 兰姆达 "),
    ("μ", " 缪 "),
    ("π", " 派 "),
    ("ρ", " 柔 "),
    ("σ", " 西格玛 "),
    ("τ", " 套 "),
    ("φ", " 斐 "),
    ("ω", " 欧米伽 "),
    ("Ω", " 欧米伽 "),
]

_PAGE_NUM_RE = re.compile(
    r"^\s*[-–—]?\s*(?:Page\s*)?\d{1,4}(?:\s*/\s*\d{1,4})?\s*[-–—]?\s*$",
    re.IGNORECASE,
)
_MARGIN_LINE_NUM_RE = re.compile(r"^\s*\d{1,3}\s*$")
_AXIS_TICK_RE = re.compile(r"^(?:\d+(?:\.\d+)?%?|\*{1,4}|ns|NS|n\.s\.)$")
_SINGLE_PANEL_LETTER_RE = re.compile(r"^[A-Ha-h]$")

_ABBREV_PREFIXES = (
    "fig.",
    "figs.",
    "eq.",
    "eqs.",
    "tab.",
    "et al.",
    "e.g.",
    "i.e.",
    "vs.",
    "cf.",
    "dr.",
    "mr.",
    "mrs.",
    "ms.",
    "prof.",
    "no.",
    "vol.",
    "pp.",
    "approx.",
    "inc.",
    "ltd.",
    "ref.",
    "refs.",
    "sec.",
)

_FINGERPRINT_KEEP_RE = re.compile(r"[\u4e00-\u9fffA-Za-z0-9]+")


def is_math_or_formula(text: str) -> bool:
    """Return True if text contains recognizable math, arithmetic, or ML formula syntax."""
    stripped = text.strip()
    if not stripped:
        return False
    if _MATH_UNICODE_RE.search(stripped):
        return True
    for m in _BINARY_OP_RE.finditer(stripped):
        token = m.group(0).strip()
        # Exclude plain hyphenated English words like "self-attention" or "edge-tts".
        if "-" in token and " - " not in token and _HYPHEN_WORD_RE.match(token):
            continue
        return True
    return False


def _verbalize_math_and_ml(text: str) -> str:
    """Convert math/ML/Python operators & Greek symbols into natural Chinese speech."""
    # Protect C++ before binary '+' rules.
    text = re.sub(r"\bC\+\+", "C加加", text)

    # Multi-character Python & comparison operators.
    text = re.sub(
        r"([0-9A-Za-z_\u4e00-\u9fff)\]])\s*//\s*([0-9A-Za-z_\u4e00-\u9fff(])",
        r"\1 整除 \2",
        text,
    )
    text = re.sub(r"([0-9A-Za-z_)\]])\s*\*\*\s*2(?![0-9])", r"\1 的平方", text)
    text = re.sub(r"([0-9A-Za-z_)\]])\s*\*\*\s*3(?![0-9])", r"\1 的立方", text)
    text = re.sub(r"([0-9A-Za-z_)\]])\s*\*\*\s*(-?[0-9A-Za-z_]+|\([^)]+\))", r"\1 的 \2 次方", text)
    text = re.sub(r"===|==", " 等于 ", text)
    text = re.sub(r"!=|≠", " 不等于 ", text)
    text = re.sub(r">=|≥", " 大于等于 ", text)
    text = re.sub(r"<=|≤", " 小于等于 ", text)
    text = text.replace("≈", " 约等于 ")
    text = text.replace("±", " 正负 ")
    text = re.sub(r"->|→", " 指向 ", text)

    # Exponents, matrix transpose, inverse & Unicode subscripts.
    text = re.sub(r"²|\^2(?![0-9])", " 的平方", text)
    text = re.sub(r"³|\^3(?![0-9])", " 的立方", text)
    text = re.sub(r"ᵀ|\^T(?![A-Za-z])", " 的转置", text)
    text = re.sub(r"⁻¹|\^-1(?![0-9])", " 的负一次方", text)
    text = re.sub(r"\^\s*\{?(-?[0-9A-Za-z_]+)\}?", r" 的 \1 次方", text)
    text = text.translate(_SUBSCRIPT_MAP)
    text = text.replace("ŷ", "y hat").replace("ȳ", "y bar")

    # Division (`÷`, numeric `/`, algebraic spaced `/`).
    text = text.replace("÷", " 除以 ")
    text = re.sub(
        r"(?<![/\d])(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)(?![/\d])",
        r"\1 除以 \2",
        text,
    )
    text = re.sub(r"([0-9A-Za-z_)\]])\s+/\s+([0-9A-Za-z_(])", r"\1 除以 \2", text)
    text = re.sub(r"\b1\s*/\s*([A-Za-z_(])", r"1 除以 \1", text)

    # Multiplication (`×`, `*` between operands).
    text = re.sub(
        r"([0-9A-Za-z_\u4e00-\u9fff)\]])\s*×\s*([0-9A-Za-z_\u4e00-\u9fff(])",
        r"\1 乘以 \2",
        text,
    )
    text = text.replace("×", " 乘以 ")
    text = re.sub(r"([0-9A-Za-z_)\]])\s*\*\s*([0-9A-Za-z_(])", r"\1 乘以 \2", text)

    # Modulo `%` between operands (keeps standalone percentages like 95% untouched!).
    text = re.sub(r"(\d+)\s*%\s*(\d+)", r"\1 取余 \2", text)
    text = re.sub(r"([0-9A-Za-z_)\]])\s+%\s+([0-9A-Za-z_(])", r"\1 取余 \2", text)

    # Addition `+` between operands.
    text = re.sub(
        r"([0-9A-Za-z_\u4e00-\u9fff)\]])\s*\+\s*([0-9A-Za-z_\u4e00-\u9fff(])",
        r"\1 加 \2",
        text,
    )

    # Unicode minus `−`.
    text = re.sub(
        r"([0-9A-Za-z_\u4e00-\u9fff)\]])\s*−\s*([0-9A-Za-z_\u4e00-\u9fff(])",
        r"\1 减 \2",
        text,
    )
    text = re.sub(r"−\s*([0-9A-Za-z_(])", r"负 \1", text)

    # ASCII hyphen/minus (protects compound English words like `k-means`, `self-attention`, `UTF-8`!).
    text = re.sub(
        r"([0-9A-Za-z_\u4e00-\u9fff)\]])\s+-\s+([0-9A-Za-z_\u4e00-\u9fff(])",
        r"\1 减 \2",
        text,
    )
    text = re.sub(
        r"(\d+(?:\.\d+)?)\s*-\s*(\d+(?:\.\d+)?|\b[A-Za-z]\b|\()",
        r"\1 减 \2",
        text,
    )
    text = re.sub(
        r"(\)|\b[A-Za-z])\s*-\s*(\d+(?:\.\d+)?|\b[A-Za-z]\b|\()",
        r"\1 减 \2",
        text,
    )
    text = re.sub(r"(^|[=(\[,，：:\s])-(\d+(?:\.\d+)?)", r"\1负 \2", text)

    # Equality and comparison operators.
    text = text.replace("=", " 等于 ")
    text = re.sub(
        r"([0-9A-Za-z_\u4e00-\u9fff)\]])\s*>\s*([0-9A-Za-z_\u4e00-\u9fff(])",
        r"\1 大于 \2",
        text,
    )
    text = re.sub(
        r"([0-9A-Za-z_\u4e00-\u9fff)\]])\s*<\s*([0-9A-Za-z_\u4e00-\u9fff(])",
        r"\1 小于 \2",
        text,
    )

    # Calculus, set & ML Greek symbols.
    text = text.replace("√", " 根号 ")
    text = text.replace("∑", " 求和 ").replace("Σ", " 求和 ")
    text = text.replace("∏", " 连乘 ")
    text = text.replace("∫", " 积分 ")
    text = text.replace("∂", " 偏导 ")
    text = text.replace("∇", " 梯度 ")
    text = text.replace("∞", " 无穷大 ")
    text = text.replace("∉", " 不属于 ").replace("∈", " 属于 ")

    for sym, reading in _GREEK_MAP:
        if sym in text:
            text = text.replace(sym, reading)

    return text


def clean_spoken_text(raw: str, clean_citations: bool = True) -> str:
    """Clean OCR text into natural spoken text without mutating visual text."""
    text = raw.replace("\r\n", "\n").replace("\r", "\n")
    text = re.sub(r"([A-Za-z])-\s*\n\s*([A-Za-z])", r"\1\2", text)
    text = text.replace("\n", " ")

    if clean_citations:
        text = _URL_RE.sub(" ", text)
        text = _DOI_RE.sub(" ", text)
        text = _BRACKET_CITATION_RE.sub("", text)
        text = _PAREN_CITATION_RE.sub("", text)

    text = _LEADING_BULLET_RE.sub("", text)

    # Replace compound scientific units first so "μg/mL" stays "微克每毫升", not "微克 除以 毫升".
    for pattern, repl in _UNIT_REPLACEMENTS:
        text = pattern.sub(repl, text)

    # Verbalize arithmetic, Python, ML & Greek symbols so TTS never swallows "5÷2" into "52".
    text = _verbalize_math_and_ml(text)

    # Clean spaces left before punctuation after replacements/citation removal.
    text = re.sub(r"\s+([,.;:!?，。；：！？])", r"\1", text)
    text = re.sub(r"[\(\（]\s*[\)\）]", "", text)
    text = re.sub(r"[\[\［]\s*[\]\］]", "", text)
    text = re.sub(r"\s+", " ", text).strip()
    return text


def make_fingerprint(text: str) -> str:
    """Normalize text into a CJK+alphanumeric lowercase fingerprint for dedup."""
    return "".join(_FINGERPRINT_KEEP_RE.findall(text)).lower()


def has_substantive_speech(spoken: str) -> bool:
    """Return True if spoken text has real readable content."""
    if not spoken:
        return False
    if _CJK_RE.search(spoken):
        return True
    if _SUBSTANTIVE_WORD_RE.search(spoken):
        return True
    return False


def is_pure_english_or_non_cjk(text: str) -> bool:
    """Return True when text contains zero CJK Unified Ideographs."""
    return _CJK_RE.search(text) is None


def count_cjk(text: str) -> int:
    return len(_CJK_RE.findall(text))


def count_ascii_letters(text: str) -> int:
    return len(_ASCII_LETTER_RE.findall(text))


def is_noise_line(
    text: str,
    bbox: Rect,
    median_h: float,
    total_lines: int,
) -> bool:
    """Filter page numbers, margin line numbers, and isolated chart axis ticks."""
    stripped = text.strip()
    if not stripped:
        return True

    nx0, ny0, nx1, ny1 = bbox
    h = max(0.0, ny1 - ny0)

    # Never drop Chinese text here (preserves short Chinese table cells).
    if _CJK_RE.search(stripped):
        return False

    # Preserve arithmetic / formula expressions (e.g. `5÷2`, `5/2`, `y = wx + b`, `p < 0.05`).
    if is_math_or_formula(stripped) and re.search(r"[÷×=+\-*/^<>≤≥≠≈]", stripped):
        return False

    # Pure page numbers near top or bottom 6%.
    if (ny0 < 0.06 or ny1 > 0.94) and _PAGE_NUM_RE.match(stripped):
        return True

    # Left/right margin line numbers (e.g., bioRxiv manuscript lines).
    if (nx1 < 0.065 or nx0 > 0.935) and _MARGIN_LINE_NUM_RE.match(stripped):
        return True

    # Isolated chart axis ticks / significance stars.
    if total_lines >= 4 and len(stripped) <= 10 and _AXIS_TICK_RE.match(stripped):
        if len(stripped) <= 5 or stripped.startswith("*") or stripped.lower() in {"ns", "n.s."}:
            return True

    # Standalone small panel label letters like "A", "b".
    if total_lines >= 4 and _SINGLE_PANEL_LETTER_RE.match(stripped):
        if median_h > 0 and h < 0.85 * median_h:
            return True

    # Pure punctuation/symbols.
    if not re.search(r"[\u4e00-\u9fffA-Za-z0-9]", stripped):
        return True

    return False


def _ends_with_abbreviation(text_before_period: str) -> bool:
    tail = text_before_period.lower().rstrip()
    for abbr in _ABBREV_PREFIXES:
        stem = abbr[:-1]
        if tail.endswith(stem):
            idx = len(tail) - len(stem)
            if idx == 0 or not tail[idx - 1].isalpha():
                return True
    if len(tail) >= 1 and tail[-1].isalpha():
        if len(tail) == 1 or not tail[-2].isalpha():
            return True
    return False


def ends_complete_sentence(text: str) -> bool:
    """Return True if text ends with a genuine sentence-terminating punctuation mark."""
    s = text.rstrip()
    while s and s[-1] in "”’\"'）)]】］":
        s = s[:-1].rstrip()
    if not s:
        return False
    last = s[-1]
    if last in "。！？；!?":
        return True
    if last == ".":
        prev = s[-2] if len(s) >= 2 else ""
        if prev.isdigit() or prev == ".":
            return False
        if _ends_with_abbreviation(s[:-1]):
            return False
        return True
    return False


def _trim_span(text: str, start: int, end: int) -> tuple[int, int] | None:
    while start < end and text[start].isspace():
        start += 1
    while end > start and text[end - 1].isspace():
        end -= 1
    if start >= end:
        return None
    return (start, end)


def _subsplit_clause(text: str, start: int, end: int) -> list[tuple[int, int]]:
    """Split a long sentence (>20 chars) on Chinese/ASCII commas, colons, semicolons."""
    trimmed = _trim_span(text, start, end)
    if trimmed is None:
        return []
    s0, e0 = trimmed
    if e0 - s0 <= 20:
        return [(s0, e0)]

    clauses: list[tuple[int, int]] = []
    cur = s0
    for i in range(s0, e0):
        ch = text[i]
        if ch in "，；：,;:":
            next_start = i + 1
            seg = _trim_span(text, cur, next_start)
            if seg is not None:
                seg_len = seg[1] - seg[0]
                if seg_len >= 6:
                    clauses.append(seg)
                    cur = next_start
                elif clauses:
                    prev_s, _ = clauses[-1]
                    clauses[-1] = (prev_s, seg[1])
                    cur = next_start
    rem = _trim_span(text, cur, e0)
    if rem is not None:
        if (rem[1] - rem[0]) < 6 and clauses:
            prev_s, _ = clauses[-1]
            clauses[-1] = (prev_s, rem[1])
        else:
            clauses.append(rem)
    return clauses or [(s0, e0)]


def split_with_spans(merged_text: str, granularity: str = "sentence") -> list[tuple[int, int]]:
    """Split text into sentence (or clause) character spans [start, end)."""
    n = len(merged_text)
    if n == 0:
        return []

    spans: list[tuple[int, int]] = []
    cur = 0
    i = 0
    while i < n:
        ch = merged_text[i]
        is_break = False

        if ch in "。！？；!?":
            end = i + 1
            while end < n and merged_text[end] in "。！？；!?”’\"'）)]】］":
                end += 1
            is_break = True
            i = end - 1
        elif ch == ".":
            prev_ch = merged_text[i - 1] if i > 0 else ""
            next_ch = merged_text[i + 1] if i + 1 < n else ""
            if prev_ch.isdigit() and next_ch.isdigit():
                i += 1
                continue
            if prev_ch == "." or next_ch == ".":
                i += 1
                continue
            if next_ch == "" or next_ch.isspace() or _CJK_RE.match(next_ch) or next_ch in "\"'”’）)]":
                if not _ends_with_abbreviation(merged_text[:i]):
                    end = i + 1
                    while end < n and merged_text[end] in "\"'”’）)]":
                        end += 1
                    is_break = True
                    i = end - 1

        if is_break:
            seg = _trim_span(merged_text, cur, i + 1)
            if seg is not None:
                spans.append(seg)
            cur = i + 1
        i += 1

    rem = _trim_span(merged_text, cur, n)
    if rem is not None:
        spans.append(rem)

    if granularity == "clause":
        refined: list[tuple[int, int]] = []
        for s0, e0 in spans:
            refined.extend(_subsplit_clause(merged_text, s0, e0))
        return refined

    return spans
