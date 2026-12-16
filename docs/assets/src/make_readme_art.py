#!/usr/bin/env python3
"""Draws the README's hero banner and "how it works" diagram, light and dark.

Needs: pip install cairocffi cairosvg pillow, and the Inter / Inter Display
fonts. Run from the repository root:  python3 docs/assets/src/make_readme_art.py
Writes docs/assets/readme-hero-{dark,light}.png and readme-flow-{dark,light}.png.
"""
import io, math, os
import cairocffi as cairo
import cairosvg
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
ASSETS = os.path.join(ROOT, "docs", "assets")
SHOTS = os.path.join(ROOT, "docs", "screenshots")
FONT_DIR = "/usr/share/fonts/opentype/inter"
MONO = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"

def font(name, size):
    return ImageFont.truetype(os.path.join(FONT_DIR, name), size)

THEMES = {
    "dark": dict(bg=(0, 0, 0), ink=(245, 245, 247), muted=(245, 245, 247, 158), line=(1, 1, 1, .13),
                 card=(1, 1, 1, .045), glow=(1, 1, 1, .11), green=(48, 209, 88), shadow=.0,
                 shot="chat-dark.png", paper=(0, 0, 0)),
    "light": dict(bg=(255, 255, 255), ink=(29, 29, 31), muted=(29, 29, 31, 160), line=(0, 0, 0, .11),
                  card=(0, 0, 0, .03), glow=(0, 0, 0, .05), green=(40, 167, 69), shadow=.20,
                  shot="chat-light.png", paper=(255, 255, 255)),
}

# ---------------------------------------------------------------- helpers

def rrect(ctx, x, y, w, h, r):
    ctx.new_sub_path()
    ctx.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    ctx.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    ctx.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    ctx.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    ctx.close_path()

def rgba(ctx, c):
    if len(c) == 3:
        ctx.set_source_rgb(*(v / 255 for v in c))
    else:
        ctx.set_source_rgba(*c)

def paint_pil(ctx, im, x, y):
    buf = io.BytesIO(); im.save(buf, "PNG"); buf.seek(0)
    surf = cairo.ImageSurface.create_from_png(buf)
    ctx.set_source_surface(surf, x, y); ctx.paint()

def to_pil(surface):
    w, h = surface.get_width(), surface.get_height()
    im = Image.frombuffer("RGBA", (w, h), bytes(surface.get_data()), "raw", "BGRA", 0, 1)
    return im.copy()

def wrap(draw, text, fnt, width):
    words, lines, cur = text.split(), [], ""
    for w in words:
        trial = (cur + " " + w).strip()
        if draw.textlength(trial, font=fnt) <= width or not cur:
            cur = trial
        else:
            lines.append(cur); cur = w
    if cur: lines.append(cur)
    return lines

def text(draw, xy, s, fnt, fill, tracking=0.0, anchor="ls"):
    if not tracking:
        draw.text(xy, s, font=fnt, fill=fill, anchor=anchor); return
    x, y = xy
    total = sum(draw.textlength(ch, font=fnt) for ch in s) + tracking * (len(s) - 1)
    if anchor[0] == "m": x -= total / 2
    for ch in s:
        draw.text((x, y), ch, font=fnt, fill=fill, anchor="l" + anchor[1])
        x += draw.textlength(ch, font=fnt) + tracking

def logo(size):
    png = cairosvg.svg2png(url=os.path.join(ASSETS, "logo.svg"), output_width=size, output_height=size)
    return Image.open(io.BytesIO(png)).convert("RGBA")

def glow(ctx, cx, cy, r, color):
    g = cairo.RadialGradient(cx, cy, 0, cx, cy, r)
    g.add_color_stop_rgba(0, *color)
    g.add_color_stop_rgba(1, color[0], color[1], color[2], 0)
    ctx.set_source(g); ctx.paint()

# ---------------------------------------------------------------- hero

def hero(theme):
    t = THEMES[theme]
    W, H = 1760, 880
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, W, H)
    ctx = cairo.Context(surf)
    rgba(ctx, t["bg"]); ctx.paint()
    glow(ctx, 1240, 470, 760, t["glow"])
    glow(ctx, 260, 120, 520, tuple(list(t["glow"][:3]) + [t["glow"][3] * .6]))

    # The app window, bleeding off the right edge.
    shot = Image.open(os.path.join(SHOTS, t["shot"])).convert("RGBA")
    sw = 1120
    sh = round(shot.height * sw / shot.width)
    shot = shot.resize((sw, sh), Image.LANCZOS)
    sx, sy = 760, 150
    if t["shadow"]:
        mask = Image.new("RGBA", (sw + 240, sh + 240), (0, 0, 0, 0))
        alpha = shot.split()[3].point(lambda a: int(a * t["shadow"]))
        mask.paste((0, 0, 0, 255), (120, 150), alpha)
        mask = mask.filter(ImageFilter.GaussianBlur(46))
        paint_pil(ctx, mask, sx - 120, sy - 120)
    paint_pil(ctx, shot, sx, sy)

    # Logo with a hairline ring, so the black disc reads on black.
    lg = logo(148)
    paint_pil(ctx, lg, 104, 128)
    rgba(ctx, t["line"]); ctx.set_line_width(2)
    ctx.arc(104 + 74, 128 + 74, 58.5, 0, 2 * math.pi); ctx.stroke()

    # Chips
    chips = ["Runs on your Mac", "Sandboxed actions", "Open source"]
    im = to_pil(surf); d = ImageDraw.Draw(im)
    chip_font = font("Inter-Medium.otf", 22)
    x, y = 112, 668
    boxes = []
    for c in chips:
        w = d.textlength(c, font=chip_font) + 40
        boxes.append((x, y, w, c)); x += w + 12
    for (x, y, w, c) in boxes:
        rgba(ctx, t["card"]); rrect(ctx, x, y, w, 46, 23); ctx.fill_preserve()
        rgba(ctx, t["line"]); ctx.set_line_width(2); ctx.stroke()

    im = to_pil(surf); d = ImageDraw.Draw(im)
    ink, muted = t["ink"], t["muted"]
    text(d, (108, 400), "CLU", font("InterDisplay-Bold.otf", 136), ink, tracking=-3)
    text(d, (113, 446), "CODIFIED LIKENESS UTILITY", font("Inter-SemiBold.otf", 19), muted, tracking=3.6)
    tag = font("InterDisplay-SemiBold.otf", 48)
    text(d, (110, 530), "A private AI assistant", tag, ink, tracking=-.6)
    text(d, (110, 588), "for the Mac.", tag, ink, tracking=-.6)
    text(d, (112, 634), "Local models. Your memory. Your machine.", font("Inter-Regular.otf", 24), muted)
    for (x, y, w, c) in boxes:
        d.text((x + w / 2, y + 23), c, font=chip_font, fill=ink, anchor="mm")
    return im.convert("RGB")

# ---------------------------------------------------------------- flow

def flow(theme):
    t = THEMES[theme]
    W, H = 1760, 664
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, W, H)
    ctx = cairo.Context(surf)
    rgba(ctx, t["bg"]); ctx.paint()
    glow(ctx, W / 2, 230, 900, tuple(list(t["glow"][:3]) + [t["glow"][3] * .7]))

    ink = t["ink"]; inkf = tuple(v / 255 for v in ink)
    cw, ch, gap, top = 300, 380, 50, 30
    left = (W - (5 * cw + 4 * gap)) / 2
    cards = [left + i * (cw + gap) for i in range(5)]

    for x in cards:
        rgba(ctx, t["card"]); rrect(ctx, x, top, cw, ch, 22); ctx.fill_preserve()
        rgba(ctx, t["line"]); ctx.set_line_width(2); ctx.stroke()
    # Arrows between cards
    for i in range(4):
        x0 = cards[i] + cw + 10; x1 = cards[i + 1] - 10; y = top + 128
        ctx.set_source_rgba(*inkf, .55); ctx.set_line_width(3)
        ctx.move_to(x0, y); ctx.line_to(x1 - 4, y); ctx.stroke()
        ctx.move_to(x1, y); ctx.line_to(x1 - 11, y - 8); ctx.line_to(x1 - 11, y + 8); ctx.close_path(); ctx.fill()

    icon_y = top + 128   # icon centre line
    # 1. Code window
    x = cards[0] + cw / 2
    rgba(ctx, t["paper"]); rrect(ctx, x - 92, icon_y - 62, 184, 124, 14); ctx.fill_preserve()
    rgba(ctx, t["line"]); ctx.set_line_width(2); ctx.stroke()
    for k, cx in enumerate((x - 72, x - 56, x - 40)):
        ctx.set_source_rgba(*inkf, .35); ctx.arc(cx, icon_y - 44, 5, 0, 2 * math.pi); ctx.fill()
    ctx.set_source_rgba(*inkf, .14); ctx.rectangle(x - 92, icon_y - 28, 184, 1.5); ctx.fill()
    for k, (wl, off) in enumerate(((110, 0), (78, 18), (124, 18), (64, 0))):
        ctx.set_source_rgba(*inkf, .55 if k == 0 else .3)
        rrect(ctx, x - 70 + off, icon_y - 12 + k * 18, wl, 8, 4); ctx.fill()

    # 2. Scope pills
    x = cards[1] + cw / 2
    pill_rows = [icon_y - 50, icon_y, icon_y + 50]
    for py in pill_rows:
        rgba(ctx, t["paper"]); rrect(ctx, x - 112, py - 19, 224, 38, 19); ctx.fill_preserve()
        rgba(ctx, t["line"]); ctx.set_line_width(2); ctx.stroke()

    # 3. Approval sheet
    x = cards[2] + cw / 2
    rgba(ctx, t["paper"]); rrect(ctx, x - 104, icon_y - 74, 208, 148, 16); ctx.fill_preserve()
    rgba(ctx, t["line"]); ctx.set_line_width(2); ctx.stroke()
    ctx.set_source_rgba(*inkf, .28); rrect(ctx, x - 84, icon_y - 10, 150, 8, 4); ctx.fill()
    ctx.set_source_rgba(*inkf, .18); rrect(ctx, x - 84, icon_y + 6, 110, 8, 4); ctx.fill()
    ctx.set_source_rgba(*inkf, .9); rrect(ctx, x + 10, icon_y + 30, 74, 30, 15); ctx.fill()
    rgba(ctx, t["line"]); ctx.set_line_width(2); rrect(ctx, x - 70, icon_y + 30, 72, 30, 15); ctx.stroke()

    # 4. Shield
    x = cards[3] + cw / 2
    ctx.save(); ctx.translate(x, icon_y)
    ctx.move_to(0, -66); ctx.curve_to(26, -50, 46, -46, 58, -46); ctx.line_to(58, 2)
    ctx.curve_to(58, 34, 32, 54, 0, 68); ctx.curve_to(-32, 54, -58, 34, -58, 2)
    ctx.line_to(-58, -46); ctx.curve_to(-46, -46, -26, -50, 0, -66); ctx.close_path()
    rgba(ctx, t["paper"]); ctx.fill_preserve()
    ctx.set_source_rgba(*inkf, .85); ctx.set_line_width(4); ctx.stroke()
    ctx.set_source_rgba(*inkf, .9); ctx.set_line_width(7); ctx.set_line_cap(cairo.LINE_CAP_ROUND)
    ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    ctx.move_to(-22, 2); ctx.line_to(-6, 18); ctx.line_to(24, -14); ctx.stroke()
    ctx.restore()

    # 5. Result card
    x = cards[4] + cw / 2
    rgba(ctx, t["paper"]); rrect(ctx, x - 104, icon_y - 62, 208, 124, 14); ctx.fill_preserve()
    rgba(ctx, t["line"]); ctx.set_line_width(2); ctx.stroke()
    g = tuple(v / 255 for v in t["green"])
    ctx.set_source_rgb(*g); ctx.arc(x - 78, icon_y - 36, 11, 0, 2 * math.pi); ctx.fill()
    ctx.set_source_rgb(1, 1, 1); ctx.set_line_width(3); ctx.set_line_cap(cairo.LINE_CAP_ROUND)
    ctx.move_to(x - 83, icon_y - 36); ctx.line_to(x - 79, icon_y - 32); ctx.line_to(x - 72, icon_y - 40); ctx.stroke()
    ctx.set_source_rgba(*inkf, .14); ctx.rectangle(x - 104, icon_y - 16, 208, 1.5); ctx.fill()
    for k, wl in enumerate((150, 120, 136)):
        ctx.set_source_rgba(*inkf, .3); rrect(ctx, x - 84, icon_y + 2 + k * 18, wl, 8, 4); ctx.fill()

    # Connectors down to the log bar, and the bar itself
    bar_y, bar_h = top + ch + 70, 150
    for cx in cards:
        ctx.set_source_rgba(*inkf, .25); ctx.set_line_width(2); ctx.set_dash([6, 7])
        ctx.move_to(cx + cw / 2, top + ch + 4); ctx.line_to(cx + cw / 2, bar_y - 4); ctx.stroke()
    ctx.set_dash([])
    bx, bw = cards[0], cards[4] + cw - cards[0]
    rgba(ctx, t["card"]); rrect(ctx, bx, bar_y, bw, bar_h, 22); ctx.fill_preserve()
    rgba(ctx, t["line"]); ctx.set_line_width(2); ctx.stroke()
    # Chain of entries
    chain_x = bx + 40
    for k in range(3):
        ex = chain_x + k * 150
        rgba(ctx, t["paper"]); rrect(ctx, ex, bar_y + 37, 118, 76, 12); ctx.fill_preserve()
        ctx.set_source_rgba(*inkf, .5 if k == 2 else .28); ctx.set_line_width(2); ctx.stroke()
        if k < 2:
            ctx.set_source_rgba(*inkf, .5); ctx.set_line_width(3)
            ctx.move_to(ex + 120, bar_y + 75); ctx.line_to(ex + 146, bar_y + 75); ctx.stroke()

    im = to_pil(surf); d = ImageDraw.Draw(im)
    muted = t["muted"]
    mono = ImageFont.truetype(MONO, 19)
    # Pill labels
    labels = ["~/Projects/site", "api.github.com", "Finder"]
    x = cards[1] + cw / 2
    for py, lab in zip(pill_rows, labels):
        d.text((x, py + 1), lab, font=mono, fill=ink, anchor="mm")
    # Sheet text
    x = cards[2] + cw / 2
    d.text((x - 84, icon_y - 40), "Permission needed", font=font("Inter-SemiBold.otf", 19), fill=ink, anchor="lm")
    d.text((x - 34, icon_y + 45), "Deny", font=font("Inter-Medium.otf", 16), fill=ink, anchor="mm")
    d.text((x + 47, icon_y + 45), "Allow", font=font("Inter-SemiBold.otf", 16), fill=t["paper"], anchor="mm")
    # Result card heading
    x = cards[4] + cw / 2
    d.text((x - 58, icon_y - 36), "bash output", font=font("Inter-SemiBold.otf", 18), fill=ink, anchor="lm")
    d.text((x + 90, icon_y - 36), "0.4 s", font=font("Inter-Regular.otf", 16), fill=muted, anchor="rm")
    # Chain labels
    for k in range(3):
        ex = chain_x + k * 150
        d.text((ex + 59, bar_y + 64), f"#{41 + k}", font=font("Inter-SemiBold.otf", 19), fill=ink, anchor="mm")
        d.text((ex + 59, bar_y + 90), ("a3f9", "7c1e", "e05b")[k] + "…", font=ImageFont.truetype(MONO, 16), fill=muted, anchor="mm")

    steps = [
        ("Model writes code", "A shell, Python or AppleScript block."),
        ("CLU finds the scope", "The folders, websites and apps it can touch."),
        ("You approve it", "In plain language, with the command underneath."),
        ("macOS enforces it", "A kernel sandbox for it and anything it starts."),
        ("You see what ran", "Output, exit status and run time, as a card."),
    ]
    title_f = font("InterDisplay-SemiBold.otf", 27)
    desc_f = font("Inter-Regular.otf", 20)
    num_f = font("Inter-SemiBold.otf", 16)
    for i, (cx, (ttl, desc)) in enumerate(zip(cards, steps)):
        d.text((cx + 26, top + 34), f"0{i + 1}", font=num_f, fill=muted, anchor="ls")
        y = top + 276
        for line in wrap(d, ttl, title_f, cw - 48):
            d.text((cx + 24, y), line, font=title_f, fill=ink, anchor="ls"); y += 34
        y += 4
        for line in wrap(d, desc, desc_f, cw - 48):
            d.text((cx + 24, y), line, font=desc_f, fill=muted, anchor="ls"); y += 27

    tx = chain_x + 3 * 150 + 20
    d.text((tx, bar_y + 64), "Every step goes into a hash-chained action log", font=font("InterDisplay-SemiBold.otf", 28), fill=ink, anchor="ls")
    d.text((tx, bar_y + 100), "Each entry carries the hash of the one before it, so an edit, a removal", font=desc_f, fill=muted, anchor="ls")
    d.text((tx, bar_y + 126), "or a reordering shows up when you verify the log in Settings.", font=desc_f, fill=muted, anchor="ls")
    return im.convert("RGB")

if __name__ == "__main__":
    for theme in ("dark", "light"):
        hero(theme).save(os.path.join(ASSETS, f"readme-hero-{theme}.png"), optimize=False)
        flow(theme).save(os.path.join(ASSETS, f"readme-flow-{theme}.png"), optimize=False)
    print("done")
