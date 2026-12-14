"""FastDecrypt-style sharp JPEG cards for Telegram photo replies."""

from __future__ import annotations

from pathlib import Path

# Card canvas — same 2:1 ratio as the old iOS TelegramSharpCard.
CARD_W = 1024
CARD_H = 512

SUPPORT_FLAGS = "🇬🇧🇦🇺🇨🇳🇹🇼🇺🇸🇳🇬🇹🇷🇯🇵🇨🇦🇮🇳🇫🇷🇰🇼"
# Noto Color Emoji only accepts this CBDT pixel size on current FreeType.
_EMOJI_PX = 109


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


def _emoji_font():
    from PIL import ImageFont

    for path in (
        Path("/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf"),
        Path("/usr/share/fonts/noto/NotoColorEmoji.ttf"),
        _assets_dir() / "fonts" / "NotoColorEmoji.ttf",
    ):
        if path.is_file():
            try:
                return ImageFont.truetype(str(path), size=_EMOJI_PX)
            except OSError:
                continue
    return None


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


def _render_flag_strip(target_h: int = 28):
    """Paint support flags with Noto Color Emoji, then scale to ``target_h``."""
    from PIL import Image, ImageDraw

    font = _emoji_font()
    if font is None:
        return None
    # Wide strip so all flags fit at native emoji size.
    strip = Image.new("RGBA", (1400, _EMOJI_PX + 16), (0, 0, 0, 0))
    draw = ImageDraw.Draw(strip)
    draw.text((0, 4), SUPPORT_FLAGS, font=font, embedded_color=True)
    # Crop to content.
    bbox = strip.getbbox()
    if not bbox:
        return None
    strip = strip.crop(bbox)
    if strip.height <= 0:
        return None
    scale = target_h / float(strip.height)
    new_w = max(1, int(round(strip.width * scale)))
    return strip.resize((new_w, target_h), Image.Resampling.LANCZOS)


def _draw_code_pills(draw, *, center_x: int, top: int, font) -> None:
    """Fallback when color emoji fonts are unavailable."""
    codes = ("UK", "AU", "CN", "TW", "US", "NG", "TR", "JP", "CA", "IN", "FR", "KW")
    gap = 8
    pad_x = 10
    pad_y = 4
    sizes = []
    for code in codes:
        tw = draw.textlength(code, font=font)
        sizes.append((code, tw))
    total = sum(tw + pad_x * 2 for _, tw in sizes) + gap * (len(sizes) - 1)
    x = center_x - total / 2
    for code, tw in sizes:
        w = tw + pad_x * 2
        h = 22
        draw.rounded_rectangle((x, top, x + w, top + h), radius=6, fill=(40, 44, 52))
        draw.text((x + pad_x, top + pad_y - 1), code, font=font, fill=(220, 220, 220))
        x += w + gap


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

    title_font = _font(72, bold=True)
    step_font = _font(24, bold=True)
    body_font = _font(20, bold=False)
    small_font = _font(15, bold=False)
    accent = (0xF9, 0x6B, 0x7A)
    mint = (0x2E, 0xEB, 0x8C)

    title = "XIP"
    tw = draw.textlength(title, font=title_font)
    draw.text(((mid - tw) / 2, 36), title, font=title_font, fill=(255, 255, 255))

    tag = "Free decrypts · No VIP"
    tag_w = draw.textlength(tag, font=body_font)
    draw.text(((mid - tag_w) / 2, 118), tag, font=body_font, fill=accent)

    steps = (
        "Paste an apps.apple.com URL",
        "→ pick a version",
        "→ decrypt",
        "→ get your IPA",
    )
    y = 168
    for line in steps:
        lw = draw.textlength(line, font=step_font)
        draw.text(((mid - lw) / 2, y), line, font=step_font, fill=(230, 230, 230))
        y += 34

    limits = "Up to 4GB  ·  rate 5 decrypts"
    lim_w = draw.textlength(limits, font=small_font)
    draw.text(((mid - lim_w) / 2, 320), limits, font=small_font, fill=mint)

    support = "We support"
    sw = draw.textlength(support, font=small_font)
    # Full-width footer so every flag fits.
    draw.text(((CARD_W - sw) / 2, 430), support, font=small_font, fill=(180, 180, 180))

    flags = _render_flag_strip(target_h=28)
    if flags is not None:
        max_w = CARD_W - 48
        if flags.width > max_w:
            scale = max_w / float(flags.width)
            flags = flags.resize(
                (max_w, max(1, int(round(flags.height * scale)))),
                Image.Resampling.LANCZOS,
            )
        fx = int((CARD_W - flags.width) / 2)
        layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
        layer.paste(flags, (fx, 458), flags)
        img = Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")
        draw = ImageDraw.Draw(img)
    else:
        _draw_code_pills(draw, center_x=CARD_W // 2, top=456, font=small_font)

    # Right — rounded badge + mark.
    badge = 200
    bx = mid + (mid - badge) // 2
    by = (CARD_H - badge) // 2 - 24
    draw.rounded_rectangle(
        (bx, by, bx + badge, by + badge),
        radius=44,
        fill=(235, 242, 248),
    )
    mark = _load_mark(128)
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


_WELCOME_VER = "3"


def welcome_card_path(root: Path) -> Path:
    """Cached welcome JPEG under the bot data root."""
    cache = Path(root) / "xip" / f"welcome-sharp-v{_WELCOME_VER}.jpg"
    try:
        if cache.is_file() and cache.stat().st_size > 1024:
            return cache
    except OSError:
        pass
    return render_welcome(cache)
