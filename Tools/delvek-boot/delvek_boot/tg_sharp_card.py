"""FastDecrypt-style sharp JPEG cards for Telegram photo replies."""

from __future__ import annotations

from pathlib import Path

# Card canvas — same 2:1 ratio as the old iOS TelegramSharpCard.
CARD_W = 1024
CARD_H = 512


def _assets_dir() -> Path:
    return Path(__file__).resolve().parent.parent / "assets"


def _font(size: int, *, bold: bool = False):
    from PIL import ImageFont

    names = (
        ("DejaVuSans-Bold.ttf", "DejaVuSans.ttf")
        if bold
        else ("DejaVuSans.ttf", "DejaVuSans-Bold.ttf")
    )
    roots = (
        Path("/usr/share/fonts/truetype/dejavu"),
        Path("/usr/share/fonts/truetype/liberation"),
        Path("/usr/local/share/fonts"),
        _assets_dir() / "fonts",
    )
    for root in roots:
        for name in names:
            path = root / name
            if path.is_file():
                try:
                    return ImageFont.truetype(str(path), size=size)
                except OSError:
                    continue
    return ImageFont.load_default()


def _load_mark(side: int = 160):
    from PIL import Image

    for candidate in (
        _assets_dir() / "xip-mark.png",
        Path(__file__).resolve().parents[2] / "xip-media" / "site" / "assets" / "mark.png",
    ):
        if candidate.is_file():
            img = Image.open(candidate).convert("RGBA")
            img.thumbnail((side, side), Image.Resampling.LANCZOS)
            return img
    return None


def render_welcome(dest: Path) -> Path:
    """Render the XIP onboarding sharp card to ``dest`` (JPEG)."""
    from PIL import Image, ImageDraw

    dest = Path(dest)
    dest.parent.mkdir(parents=True, exist_ok=True)

    img = Image.new("RGB", (CARD_W, CARD_H), (0, 0, 0))
    draw = ImageDraw.Draw(img)
    mid = CARD_W // 2

    # Right panel — soft blue-gray wash (ready-card style).
    for x in range(mid, CARD_W):
        t = (x - mid) / max(1, CARD_W - mid)
        r = int(0.55 * 255 + t * (0.45 * 255 - 0.55 * 255))
        g = int(0.72 * 255 + t * (0.55 * 255 - 0.72 * 255))
        b = int(0.82 * 255 + t * (0.62 * 255 - 0.82 * 255))
        draw.line([(x, 0), (x, CARD_H)], fill=(r, g, b))

    # Left brand / copy panel stays black (already filled).
    title_font = _font(72, bold=True)
    step_font = _font(26, bold=True)
    body_font = _font(22, bold=False)
    small_font = _font(16, bold=False)
    accent = (0xF9, 0x6B, 0x7A)  # coral tagline from old ready card
    mint = (0x2E, 0xEB, 0x8C)

    # Centered XIP on the left half.
    title = "XIP"
    tw = draw.textlength(title, font=title_font)
    draw.text(((mid - tw) / 2, 56), title, font=title_font, fill=(255, 255, 255))

    tag = "Free decrypts · No VIP"
    tag_w = draw.textlength(tag, font=body_font)
    draw.text(((mid - tag_w) / 2, 140), tag, font=body_font, fill=accent)

    steps = (
        "Paste an apps.apple.com URL",
        "→ pick a version",
        "→ decrypt",
        "→ get your IPA",
    )
    y = 200
    for line in steps:
        lw = draw.textlength(line, font=step_font)
        draw.text(((mid - lw) / 2, y), line, font=step_font, fill=(230, 230, 230))
        y += 40

    limits = "Up to 4GB  ·  rate 5 decrypts"
    lim_w = draw.textlength(limits, font=small_font)
    draw.text(((mid - lim_w) / 2, CARD_H - 56), limits, font=small_font, fill=mint)

    # Right — rounded badge + mark.
    badge = 220
    bx = mid + (mid - badge) // 2
    by = (CARD_H - badge) // 2 - 8
    draw.rounded_rectangle(
        (bx, by, bx + badge, by + badge),
        radius=48,
        fill=(235, 242, 248),
    )
    mark = _load_mark(140)
    if mark is not None:
        mx = bx + (badge - mark.width) // 2
        my = by + (badge - mark.height) // 2
        img.paste(mark, (mx, my), mark)
    else:
        mono = _font(64, bold=True)
        mw = draw.textlength("XIP", font=mono)
        draw.text(
            (bx + (badge - mw) / 2, by + badge / 2 - 36),
            "XIP",
            font=mono,
            fill=(30, 40, 50),
        )

    handle = "@XIPAgent"
    hw = draw.textlength(handle, font=small_font)
    draw.text(
        (CARD_W - hw - 24, CARD_H - 36),
        handle,
        font=small_font,
        fill=(70, 80, 90),
    )

    img.save(dest, format="JPEG", quality=90, optimize=True)
    return dest


_WELCOME_VER = "1"


def welcome_card_path(root: Path) -> Path:
    """Cached welcome JPEG under the bot data root."""
    cache = Path(root) / "xip" / f"welcome-sharp-v{_WELCOME_VER}.jpg"
    try:
        if cache.is_file() and cache.stat().st_size > 1024:
            return cache
    except OSError:
        pass
    return render_welcome(cache)
