#!/usr/bin/env python3
# branding/generate.py — génère tous les visuels de la distro (reproductible).
#
# Entrées : ../distro.conf (nom, sous-titre…), colors.env (palette),
#           fonts/ (JetBrains Mono, licence OFL).
# Sorties : out/ (PNG commités dans le dépôt, copiés dans l'ISO par build.sh)
#   wallpaper-1920x1080.png, wallpaper-2560x1440.png  fonds d'écran
#   splash-syslinux.png                               menu de boot BIOS (640x480)
#   logo-{32..512}.png                                logo (menu, LightDM, README)
#   toolbox-{32..256}.png                             icône de la Toolbox
#   grub/                                             thème GRUB (fond, titre, sélection, polices)
#   ascii-logo.txt                                    logo ASCII pour fastfetch
#
# Usage : python3 branding/generate.py   (nécessite python-pillow ;
#         grub-mkfont pour les polices GRUB, sinon les .pf2 existants sont gardés)
import re
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
FONTS = HERE / "fonts"


def read_env(path):
    """Lit un fichier KEY="valeur" (syntaxe shell simple)."""
    values = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r'^([A-Z][A-Z0-9_]*)="([^"]*)"', line)
        if m:
            values[m.group(1)] = m.group(2)
    return values


CONF = read_env(HERE.parent / "distro.conf")
COL = read_env(HERE / "colors.env")


def rgb(name, alpha=255):
    h = COL[name].lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), alpha)


def font(weight, size):
    return ImageFont.truetype(str(FONTS / f"JetBrainsMono-{weight}.ttf"), size)


BG, SURFACE, SURFACE2 = rgb("COLOR_BG"), rgb("COLOR_SURFACE"), rgb("COLOR_SURFACE_2")
BORDER, FG, MUTED = rgb("COLOR_BORDER"), rgb("COLOR_FG"), rgb("COLOR_MUTED")
ACCENT, ACCENT_DIM = rgb("COLOR_ACCENT"), rgb("COLOR_ACCENT_DIM")
NAME = CONF["DISTRO_NAME"]
TAGLINE = CONF["DISTRO_TAGLINE"]
URL = re.sub(r"^https?://", "", CONF["DISTRO_URL"])
PROMPT = f'{CONF["LIVE_USER"]}@{CONF["LIVE_HOSTNAME"]}:~$'


# --- Briques de dessin ----------------------------------------------------------

def background(w, h, grid=None, glow=True):
    """Fond quasi noir, grille de points qui s'efface vers le centre, halo rouge à peine visible, vignette."""
    img = Image.new("RGBA", (w, h), BG)
    if glow:
        halo = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(halo)
        r = int(h * 0.42)
        cx, cy = int(w * 0.5), int(h * 0.42)
        d.ellipse((cx - r * 1.7, cy - r, cx + r * 1.7, cy + r), fill=ACCENT[:3] + (6,))
        img.alpha_composite(halo.filter(ImageFilter.GaussianBlur(h * 0.16)))
    grid = grid or max(24, round(h / 27))
    dots = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(dots)
    dot = max(1, round(h / 1080))
    for y in range(grid // 2, h, grid):
        for x in range(grid // 2, w, grid):
            # distance normalisée au centre (ellipse) : 0 au centre, 1 sur les bords
            dist = min(1.0, (((x - w / 2) / (w * 0.5)) ** 2 + ((y - h * 0.45) / (h * 0.55)) ** 2) ** 0.5)
            alpha = int(18 * max(0.0, (dist - 0.35) / 0.65))
            if alpha:
                d.rectangle((x, y, x + dot - 1, y + dot - 1), fill=(255, 255, 255, alpha))
    img.alpha_composite(dots)
    # Vignette : assombrit légèrement les bords
    vig = Image.new("L", (w, h), 0)
    ImageDraw.Draw(vig).ellipse((-w * 0.25, -h * 0.35, w * 1.25, h * 1.35), fill=255)
    vig = vig.filter(ImageFilter.GaussianBlur(h * 0.2))
    dark = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dark.putalpha(Image.eval(vig, lambda v: int((255 - v) * 0.5)))
    img.alpha_composite(dark)
    return grain(img)


def grain(img, seed=7):
    """Grain fin (±2 niveaux) pour casser le banding des dégradés sombres,
    comme la texture de bruit du site. Graine fixe : rendu reproductible."""
    import random
    random.seed(seed)
    w, h = img.size
    noise = Image.frombytes("L", (w, h), random.randbytes(w * h))
    pos = Image.eval(noise, lambda v: 3 if v > 230 else (1 if v > 170 else 0))
    neg = Image.eval(noise, lambda v: 3 if v < 25 else (1 if v < 85 else 0))
    rgb = img.convert("RGB")
    rgb = ImageChops.add(rgb, Image.merge("RGB", (pos, pos, pos)))
    rgb = ImageChops.subtract(rgb, Image.merge("RGB", (neg, neg, neg)))
    return rgb.convert("RGBA")


def text_size(draw, text, f):
    box = draw.textbbox((0, 0), text, font=f)
    return box[2] - box[0], box[3] - box[1], box


def wordmark(size, cursor=True, color=FG):
    """« YexoOS » + curseur « _ » rouge façon terminal, fond transparent, rogné au plus juste."""
    f = font("ExtraBold", size)
    tmp = ImageDraw.Draw(Image.new("RGBA", (1, 1)))
    tw, _, box = text_size(tmp, NAME, f)
    ascent, descent = f.getmetrics()
    cw = round(size * 0.50) if cursor else 0
    gap = round(size * 0.10) if cursor else 0
    w, h = tw + gap + cw + 2, ascent + descent
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.text((-box[0], 0), NAME, font=f, fill=color)
    if cursor:
        # Curseur posé sur la ligne de base
        base = d.textbbox((0, 0), "x", font=f)[3]
        th = max(2, round(size * 0.10))
        x0 = tw + gap
        d.rectangle((x0, base - th, x0 + cw, base), fill=ACCENT)
    return img.crop(img.getbbox())


def spaced(draw, xy, text, f, fill, spacing):
    """Texte avec espacement des lettres (pour les petites capitales)."""
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=f, fill=fill)
        x += draw.textlength(ch, font=f) + spacing
    return x


def spaced_width(draw, text, f, spacing):
    return sum(draw.textlength(ch, font=f) + spacing for ch in text) - spacing


# --- Visuels -------------------------------------------------------------------

def make_wallpaper(w, h):
    img = background(w, h)
    d = ImageDraw.Draw(img)
    s = h / 1080

    wm = wordmark(round(132 * s))
    x = (w - wm.width) // 2
    y = round(h * 0.40) - wm.height
    img.alpha_composite(wm, (x, y))

    # Sous-titre en petites capitales espacées
    f = font("Medium", round(20 * s))
    sub = TAGLINE.upper()
    sw = spaced_width(d, sub, f, round(6 * s))
    ty = y + wm.height + round(40 * s)
    spaced(d, ((w - sw) / 2, ty), sub, f, MUTED, round(6 * s))

    # Invite de commande discrète
    f2 = font("Regular", round(22 * s))
    line = f"{PROMPT} {CONF['TOOLBOX_CMD']}"
    lw = d.textlength(line, font=f2)
    py = ty + round(72 * s)
    px = (w - lw) / 2
    plen = d.textlength(PROMPT + " ", font=f2)
    d.text((px, py), PROMPT + " ", font=f2, fill=MUTED[:3] + (150,))
    d.text((px + plen, py), CONF["TOOLBOX_CMD"], font=f2, fill=FG[:3] + (200,))

    # Coin bas-droit : site
    f3 = font("Regular", round(16 * s))
    uw = d.textlength(URL, font=f3)
    d.text((w - uw - round(40 * s), h - round(84 * s)), URL, font=f3, fill=MUTED[:3] + (110,))
    return img.convert("RGB")


def make_splash():
    """Splash syslinux 640x480 : le menu (vesamenu) est dessiné par-dessus à partir de la ligne 9."""
    w, h = 640, 480
    img = background(w, h, grid=20, glow=False)
    d = ImageDraw.Draw(img)
    wm = wordmark(46)
    img.alpha_composite(wm, ((w - wm.width) // 2, 40))
    f = font("Medium", 11)
    sub = TAGLINE.upper()
    sw = spaced_width(d, sub, f, 3)
    spaced(d, ((w - sw) / 2, 40 + wm.height + 20), sub, f, MUTED, 3)
    # Cadre discret autour de la zone du menu (lignes 8 à 18 du texte 80x30)
    d.rounded_rectangle((36, 8 * 16 - 8, w - 37, 19 * 16 + 4), radius=6,
                        fill=SURFACE[:3] + (170,), outline=BORDER)
    f2 = font("Regular", 11)
    uw = d.textlength(URL, font=f2)
    d.text((w - uw - 16, h - 22), URL, font=f2, fill=MUTED[:3] + (120,))
    return img.convert("RGB")


def make_logo(size):
    """Logo : carré arrondi sombre, « Y » + curseur rouge."""
    ss = 4  # sur-échantillonnage pour des bords nets
    S = size * ss
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = round(S * 0.04)
    d.rounded_rectangle((pad, pad, S - pad - 1, S - pad - 1), radius=round(S * 0.22),
                        fill=SURFACE, outline=BORDER[:3] + (255,) if size < 64 else (255, 255, 255, 28),
                        width=max(ss, round(S * 0.012)))
    f = font("ExtraBold", round(S * 0.58))
    letter = NAME[0].upper()
    box = d.textbbox((0, 0), letter, font=f)
    lw, lh = box[2] - box[0], box[3] - box[1]
    cw, gap = round(S * 0.24), round(S * 0.035)
    total = lw + gap + cw
    x = (S - total) / 2 - box[0]
    y = (S - lh) / 2 - box[1]
    d.text((x, y), letter, font=f, fill=FG)
    cx = (S - total) / 2 + lw + gap
    d.rectangle((cx, y + box[3] - round(S * 0.065), cx + cw, y + box[3]), fill=ACCENT)
    return img.resize((size, size), Image.LANCZOS)


def make_toolbox_icon(size):
    """Icône de la Toolbox : le logo en négatif (tuile rouge, « Y » sombre, curseur clair),
    pour la distinguer du logo du menu."""
    ss = 4
    S = size * ss
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = round(S * 0.04)
    d.rounded_rectangle((pad, pad, S - pad - 1, S - pad - 1), radius=round(S * 0.22), fill=ACCENT)
    f = font("ExtraBold", round(S * 0.58))
    letter = NAME[0].upper()
    box = d.textbbox((0, 0), letter, font=f)
    lw, lh = box[2] - box[0], box[3] - box[1]
    cw, gap = round(S * 0.24), round(S * 0.035)
    total = lw + gap + cw
    x = (S - total) / 2 - box[0]
    y = (S - lh) / 2 - box[1]
    d.text((x, y), letter, font=f, fill=BG)
    cx = (S - total) / 2 + lw + gap
    d.rectangle((cx, y + box[3] - round(S * 0.065), cx + cw, y + box[3]), fill=FG)
    return img.resize((size, size), Image.LANCZOS)


def make_grub():
    out = OUT / "grub"
    out.mkdir(parents=True, exist_ok=True)
    # Fond sans texte (GRUB le recadre selon la résolution), titre en image séparée
    background(1920, 1080).convert("RGB").save(out / "background.png", optimize=True)
    wm = wordmark(72)
    wm.save(out / "wordmark.png", optimize=True)
    (out / "theme.txt").write_text(grub_theme(wm.size), encoding="utf-8")
    Image.new("RGBA", (4, 8), MUTED[:3] + (160,)).save(out / "scroll_thumb_c.png")
    # Sélection du menu (9-slice GRUB) : fond surface + barre rouge à gauche
    Image.new("RGBA", (8, 8), SURFACE2).save(out / "select_c.png")
    for part in ("n", "s", "e", "ne", "se"):
        Image.new("RGBA", (8, 8), SURFACE2).save(out / f"select_{part}.png")
    bar = Image.new("RGBA", (4, 8), ACCENT)
    for part in ("w", "nw", "sw"):
        bar.save(out / f"select_{part}.png")
    # Cadre du menu
    for part, col in (("c", SURFACE[:3] + (200,)),):
        Image.new("RGBA", (8, 8), col).save(out / f"menu_{part}.png")
    for part in ("n", "s", "e", "w", "ne", "nw", "se", "sw"):
        Image.new("RGBA", (1, 1), BORDER).save(out / f"menu_{part}.png")
    # Barre de progression du délai
    Image.new("RGBA", (8, 4), BORDER).save(out / "progress_bar_c.png")
    Image.new("RGBA", (8, 4), ACCENT).save(out / "progress_highlight_c.png")
    # Polices GRUB (.pf2)
    mkfont = shutil.which("grub-mkfont")
    if not mkfont:
        print("  grub-mkfont absent : polices GRUB existantes conservées", file=sys.stderr)
        return
    for weight, size in (("Regular", 16), ("Bold", 16), ("Regular", 14), ("Regular", 20), ("Bold", 20)):
        subprocess.run([mkfont, "-s", str(size), "-o", str(out / f"jbmono-{weight.lower()}-{size}.pf2"),
                        str(FONTS / f"JetBrainsMono-{weight}.ttf")], check=True)


def grub_theme(wordmark_size):
    """theme.txt de GRUB : positions en % pour s'adapter à la résolution (1024x768 à 4K)."""
    ww, wh = wordmark_size
    c = COL
    tag = "   ".join(" ".join(word) for word in TAGLINE.upper().split())
    return f"""# theme.txt — thème GRUB de {NAME}
# Généré par branding/generate.py (couleurs : branding/colors.env) — ne pas modifier à la main.
title-text: ""
desktop-image: "background.png"
desktop-image-scale-method: "crop"
desktop-color: "{c['COLOR_BG']}"
terminal-font: "JetBrains Mono Regular 16"
terminal-box: "menu_*.png"

+ image {{
    top = 11%
    left = 50%-{ww // 2}
    width = {ww}
    height = {wh}
    file = "wordmark.png"
}}

+ label {{
    top = 11%+{wh + 24}
    left = 0
    width = 100%
    height = 20
    align = "center"
    font = "JetBrains Mono Regular 14"
    color = "{c['COLOR_MUTED']}"
    text = "{tag}"
}}

+ boot_menu {{
    left = 50%-380
    width = 760
    top = 31%
    height = 51%
    menu_pixmap_style = "menu_*.png"
    item_font = "JetBrains Mono Regular 20"
    selected_item_font = "JetBrains Mono Bold 20"
    item_color = "#b4b4b8"
    selected_item_color = "{c['COLOR_FG']}"
    selected_item_pixmap_style = "select_*.png"
    item_height = 34
    item_padding = 18
    item_spacing = 4
    icon_width = 0
    icon_height = 0
    item_icon_space = 0
    scrollbar = true
    scrollbar_width = 4
    scrollbar_thumb = "scroll_thumb_*.png"
}}

+ progress_bar {{
    id = "__timeout__"
    left = 50%-380
    width = 760
    top = 85%
    height = 2
    show_text = false
    bar_style = "progress_bar_*.png"
    highlight_style = "progress_highlight_*.png"
}}

+ label {{
    id = "__timeout__"
    top = 85%+14
    left = 0
    width = 100%
    height = 20
    align = "center"
    font = "JetBrains Mono Regular 14"
    color = "{c['COLOR_MUTED']}"
    text = "Démarrage automatique dans %d s"
}}

+ label {{
    top = 100%-36
    left = 0
    width = 100%
    height = 20
    align = "center"
    font = "JetBrains Mono Regular 14"
    color = "#5c5c62"
    text = "↑ ↓  choisir      Entrée  démarrer      e  modifier      c  ligne de commande"
}}
"""


# Police « ANSI Shadow » pour le logo ASCII de fastfetch
ANSI_SHADOW = {
    "A": [" █████╗ ", "██╔══██╗", "███████║", "██╔══██║", "██║  ██║", "╚═╝  ╚═╝"],
    "B": ["██████╗ ", "██╔══██╗", "██████╔╝", "██╔══██╗", "██████╔╝", "╚═════╝ "],
    "C": [" ██████╗", "██╔════╝", "██║     ", "██║     ", "╚██████╗", " ╚═════╝"],
    "D": ["██████╗ ", "██╔══██╗", "██║  ██║", "██║  ██║", "██████╔╝", "╚═════╝ "],
    "E": ["███████╗", "██╔════╝", "█████╗  ", "██╔══╝  ", "███████╗", "╚══════╝"],
    "F": ["███████╗", "██╔════╝", "█████╗  ", "██╔══╝  ", "██║     ", "╚═╝     "],
    "G": [" ██████╗ ", "██╔════╝ ", "██║  ███╗", "██║   ██║", "╚██████╔╝", " ╚═════╝ "],
    "H": ["██╗  ██╗", "██║  ██║", "███████║", "██╔══██║", "██║  ██║", "╚═╝  ╚═╝"],
    "I": ["██╗", "██║", "██║", "██║", "██║", "╚═╝"],
    "J": ["     ██╗", "     ██║", "     ██║", "██   ██║", "╚█████╔╝", " ╚════╝ "],
    "K": ["██╗  ██╗", "██║ ██╔╝", "█████╔╝ ", "██╔═██╗ ", "██║  ██╗", "╚═╝  ╚═╝"],
    "L": ["██╗     ", "██║     ", "██║     ", "██║     ", "███████╗", "╚══════╝"],
    "M": ["███╗   ███╗", "████╗ ████║", "██╔████╔██║", "██║╚██╔╝██║", "██║ ╚═╝ ██║", "╚═╝     ╚═╝"],
    "N": ["███╗   ██╗", "████╗  ██║", "██╔██╗ ██║", "██║╚██╗██║", "██║ ╚████║", "╚═╝  ╚═══╝"],
    "O": [" ██████╗ ", "██╔═══██╗", "██║   ██║", "██║   ██║", "╚██████╔╝", " ╚═════╝ "],
    "P": ["██████╗ ", "██╔══██╗", "██████╔╝", "██╔═══╝ ", "██║     ", "╚═╝     "],
    "Q": [" ██████╗ ", "██╔═══██╗", "██║   ██║", "██║▄▄ ██║", "╚██████╔╝", " ╚══▀▀═╝ "],
    "R": ["██████╗ ", "██╔══██╗", "██████╔╝", "██╔══██╗", "██║  ██║", "╚═╝  ╚═╝"],
    "S": ["███████╗", "██╔════╝", "███████╗", "╚════██║", "███████║", "╚══════╝"],
    "T": ["████████╗", "╚══██╔══╝", "   ██║   ", "   ██║   ", "   ██║   ", "   ╚═╝   "],
    "U": ["██╗   ██╗", "██║   ██║", "██║   ██║", "██║   ██║", "╚██████╔╝", " ╚═════╝ "],
    "V": ["██╗   ██╗", "██║   ██║", "██║   ██║", "╚██╗ ██╔╝", " ╚████╔╝ ", "  ╚═══╝  "],
    "W": ["██╗    ██╗", "██║    ██║", "██║ █╗ ██║", "██║███╗██║", "╚███╔███╔╝", " ╚══╝╚══╝ "],
    "X": ["██╗  ██╗", "╚██╗██╔╝", " ╚███╔╝ ", " ██╔██╗ ", "██╔╝ ██╗", "╚═╝  ╚═╝"],
    "Y": ["██╗   ██╗", "╚██╗ ██╔╝", " ╚████╔╝ ", "  ╚██╔╝  ", "   ██║   ", "   ╚═╝   "],
    "Z": ["███████╗", "╚══███╔╝", "  ███╔╝ ", " ███╔╝  ", "███████╗", "╚══════╝"],
    " ": ["   "] * 6,
}


def make_ascii_logo():
    """Logo ASCII fastfetch : blocs « █ » en couleur $1 (rouge), ombres en $2 (gris)."""
    text = CONF.get("DISTRO_LOGO_TEXT", NAME).upper()
    missing = sorted({c for c in text if c not in ANSI_SHADOW})
    if missing:
        sys.exit(f"DISTRO_LOGO_TEXT : caractères non gérés {missing} (A-Z et espace uniquement)")
    lines = []
    for row in range(6):
        raw = "".join(ANSI_SHADOW[c][row] for c in text).rstrip()
        out, cur = [], None
        for ch in raw:
            kind = "1" if ch in "█▄▀" else ("2" if ch != " " else cur)
            if kind != cur and kind is not None:
                out.append(f"${kind}")
                cur = kind
            out.append(ch)
        lines.append("".join(out))
    return "\n".join(lines) + "\n"


def main():
    OUT.mkdir(exist_ok=True)
    for w, h in ((1920, 1080), (2560, 1440)):
        make_wallpaper(w, h).save(OUT / f"wallpaper-{w}x{h}.png", optimize=True)
    make_splash().save(OUT / "splash-syslinux.png", optimize=True)
    for s in (32, 48, 64, 128, 256, 512):
        make_logo(s).save(OUT / f"logo-{s}.png", optimize=True)
    for s in (32, 48, 64, 128, 256):
        make_toolbox_icon(s).save(OUT / f"toolbox-{s}.png", optimize=True)
    make_grub()
    (OUT / "ascii-logo.txt").write_text(make_ascii_logo(), encoding="utf-8")
    print(f"Visuels générés dans {OUT}")


if __name__ == "__main__":
    main()
