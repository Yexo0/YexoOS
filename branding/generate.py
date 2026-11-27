#!/usr/bin/env python3
# branding/generate.py — génère tous les visuels de la distro (reproductible).
#
# Entrées : ../distro.conf (nom, texte du logo ASCII), colors.env (palette),
#           fonts/ (JetBrains Mono, licence OFL).
# Sorties : out/ (PNG commités dans le dépôt, copiés dans l'ISO par build.sh)
#   wallpaper-1920x1080.png, wallpaper-2560x1440.png  fonds d'écran
#   splash-syslinux.png                               menu de boot BIOS (640x480)
#   logo-{32..512}.png                                logo en tuile (menu, LightDM)
#   logo.svg, mark-512.png                            emblème seul (README, vectoriel)
#   toolbox-{32..256}.png                             icône de la Toolbox
#   grub/                                             thème GRUB (fond, titre, sélection, polices)
#   ascii-logo.txt, ascii-logo-tty.txt                logo ASCII pour fastfetch (terminal / console)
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


# --- Emblème « Y » (vectoriel) -----------------------------------------------------
# « Y » au pochoir dans un carré 100x100 : trois traits d'épaisseur constante
# séparés par une coupe nette ; branche droite en rouge.
_GAP = 4.0           # largeur des coupes
_CUT_Y = 49.0        # hauteur de la coupe entre les branches et le fût
_SLOPE = 0.75        # pente des branches (dx/dy)


def _mark_shapes():
    xin = 50 - _GAP / 2
    yin = 8 + (xin - 30) / _SLOPE
    left = [(8, 8), (30, 8), (xin, yin), (xin, _CUT_Y), (8 + _SLOPE * (_CUT_Y - 8), _CUT_Y)]
    right = [(100 - x, y) for x, y in left]
    stem = [(41, _CUT_Y + _GAP), (59, _CUT_Y + _GAP), (59, 92), (41, 92)]
    return [(left, "main"), (right, "arm"), (stem, "main")]


def _mark_bbox():
    pts = [pt for poly, _ in _mark_shapes() for pt in poly]
    return (min(p[0] for p in pts), min(p[1] for p in pts),
            max(p[0] for p in pts), max(p[1] for p in pts))


def mark(size, main=FG, arm=ACCENT):
    """Emblème rogné à sa boîte englobante ; size = hauteur en pixels."""
    x0, y0, x1, y1 = _mark_bbox()
    ss = 4
    k = size * ss / (y1 - y0)
    W, H = round((x1 - x0) * k), round((y1 - y0) * k)
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for poly, role in _mark_shapes():
        d.polygon([((x - x0) * k, (y - y0) * k) for x, y in poly], fill=main if role == "main" else arm)
    return img.resize((round(W / ss), round(H / ss)), Image.LANCZOS)


def mark_svg():
    """Emblème en SVG (README, icône vectorielle)."""
    x0, y0, x1, y1 = _mark_bbox()
    colors = {"main": COL["COLOR_FG"], "arm": COL["COLOR_ACCENT"]}
    shapes = "".join(
        f'<polygon points="{" ".join(f"{x - x0:.2f},{y - y0:.2f}" for x, y in poly)}" fill="{colors[role]}"/>'
        for poly, role in _mark_shapes())
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {x1 - x0:.2f} {y1 - y0:.2f}">{shapes}</svg>\n'


def lockup(height, gap_ratio=0.32):
    """Emblème + « YexoOS_ » côte à côte (menus de démarrage)."""
    m = mark(height)
    wm = wordmark(round(height * 0.86))
    gap = round(height * gap_ratio)
    img = Image.new("RGBA", (m.width + gap + wm.width, max(m.height, wm.height)), (0, 0, 0, 0))
    img.alpha_composite(m, (0, (img.height - m.height) // 2))
    img.alpha_composite(wm, (m.width + gap, (img.height - wm.height) // 2))
    return img


# --- Visuels -------------------------------------------------------------------

def make_wallpaper(w, h):
    """Fond d'écran : l'emblème et « YexoOS_ », rien d'autre."""
    img = background(w, h)
    sc = h / 1080
    m = mark(round(250 * sc))
    wm = wordmark(round(118 * sc))
    gap = round(64 * sc)
    total = m.height + gap + wm.height
    top = round(h * 0.47) - total // 2
    img.alpha_composite(m, ((w - m.width) // 2, top))
    img.alpha_composite(wm, ((w - wm.width) // 2, top + m.height + gap))
    return img.convert("RGB")


def make_splash():
    """Splash syslinux 640x480 : le menu (vesamenu) est dessiné par-dessus à partir de la ligne 8."""
    w, h = 640, 480
    img = background(w, h, grid=20, glow=False)
    d = ImageDraw.Draw(img)
    lk = lockup(52)
    img.alpha_composite(lk, ((w - lk.width) // 2, 60 - lk.height // 2))
    # Cadre discret autour de la zone du menu (lignes 8 à 19 du texte 80x30)
    d.rounded_rectangle((36, 8 * 16 - 8, w - 37, 20 * 16 + 4), radius=6,
                        fill=SURFACE[:3] + (170,), outline=BORDER)
    return img.convert("RGB")


def tile_icon(size, bg, main, arm, outline=None):
    """Tuile arrondie + emblème centré (icônes)."""
    ss = 4
    S = size * ss
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = round(S * 0.04)
    d.rounded_rectangle((pad, pad, S - pad - 1, S - pad - 1), radius=round(S * 0.22), fill=bg,
                        outline=outline, width=max(ss, round(S * 0.012)) if outline else 0)
    m = mark(round(S * 0.56), main=main, arm=arm)
    img.alpha_composite(m, ((S - m.width) // 2, (S - m.height) // 2))
    return img.resize((size, size), Image.LANCZOS)


def make_logo(size):
    """Logo de la distro : tuile sombre, emblème blanc et rouge."""
    return tile_icon(size, SURFACE, FG, ACCENT,
                     outline=BORDER[:3] + (255,) if size < 64 else (255, 255, 255, 28))


def make_toolbox_icon(size):
    """Icône de la Toolbox : tuile rouge, emblème en négatif (se distingue du menu)."""
    return tile_icon(size, ACCENT, BG, FG)


def make_grub():
    out = OUT / "grub"
    out.mkdir(parents=True, exist_ok=True)
    # Fond sans texte (GRUB le recadre selon la résolution), titre en image séparée
    background(1920, 1080).convert("RGB").save(out / "background.png", optimize=True)
    lk = lockup(76)
    lk.save(out / "wordmark.png", optimize=True)
    (out / "theme.txt").write_text(grub_theme(lk.size), encoding="utf-8")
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
    return f"""# theme.txt — thème GRUB de {NAME}
# Généré par branding/generate.py (couleurs : branding/colors.env) — ne pas modifier à la main.
title-text: ""
desktop-image: "background.png"
desktop-image-scale-method: "crop"
desktop-color: "{c['COLOR_BG']}"
terminal-font: "JetBrains Mono Regular 16"
terminal-box: "menu_*.png"

+ image {{
    top = 14%
    left = 50%-{ww // 2}
    width = {ww}
    height = {wh}
    file = "wordmark.png"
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
    item_height = 32
    item_padding = 8
    item_spacing = 10
    icon_width = 0
    icon_height = 0
    item_icon_space = 0
    scrollbar = true
    scrollbar_width = 4
    scrollbar_thumb = "scroll_thumb_*.png"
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
    (OUT / "logo.svg").write_text(mark_svg(), encoding="utf-8")
    mark(512).save(OUT / "mark-512.png", optimize=True)
    for s in (32, 48, 64, 128, 256):
        make_toolbox_icon(s).save(OUT / f"toolbox-{s}.png", optimize=True)
    make_grub()
    logo = make_ascii_logo()
    (OUT / "ascii-logo.txt").write_text(logo, encoding="utf-8")
    # Variante console (tty) : la police Terminus n'a pas les traits doubles « ╗═║ »,
    # on ne garde que les blocs pleins
    tty = re.sub(r"[╗╔═║╚╝]", " ", logo.replace("$2", ""))
    (OUT / "ascii-logo-tty.txt").write_text("\n".join(l.rstrip() for l in tty.splitlines()) + "\n", encoding="utf-8")
    print(f"Visuels générés dans {OUT}")


if __name__ == "__main__":
    main()
