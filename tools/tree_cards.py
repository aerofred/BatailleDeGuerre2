"""Silhouettes lointaines des arbres : un portrait de chaque modele, pose en jeu sur trois plans croises.

    python tools/tree_cards.py

Pour chaque arbre de ARBRES, Blender (sous le verrou de la carte de l'ecran) rend le modele de face en couleur
seule (tools/blender/tree_card.py) ; l'image va dans game/assets/models/nature/cards/<nom>.png, avec une
variante enneigee <nom>_snow.png pour les coniferes. Le jeu (map_root.gd, _build_trees) les affiche au-dela
de la distance ou le vrai modele disparait, et pour les forets des collines.
"""
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image

import gpulock

ROOT = Path(__file__).resolve().parent.parent
BLENDER = r"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
OUT = ROOT / "game/assets/models/nature/cards"
ARBRES = {                      # nom : (modele, variante enneigee, teinte lineaire du feuillage)
    "pine": ("game/assets/models/nature/pine_tree.glb", True, (0.45, 0.6, 0.26)),
    "cedar": ("game/assets/models/nature/cedar_tree.glb", True, (0.7, 1.0, 0.6)),
    "orchard_a": ("game/assets/models/bod/tree_orchard_a.glb", False, (1.0, 1.0, 1.0)),
    "orchard_b": ("game/assets/models/bod/tree_orchard_b.glb", False, (1.0, 1.0, 1.0)),
}                               # la teinte est aussi dans TREE_MODELS de game/scripts/world/map_root.gd (arbres proches)
IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality=true
mipmaps/generate=true
process/fix_alpha_border=true
detect_3d/compress_to=0
"""


def smooth(lo, hi, x):
    t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def foliage(rgb_linear):
    """Le feuillage (1) et l'ecorce (0) : l'ecorce est plus rouge que verte. Comme game/shaders/tree.gdshader."""
    return 1.0 - smooth(0.02, 0.09, rgb_linear[..., 0] - rgb_linear[..., 1])


def tinted(image, tint):
    """Le feuillage multiplie par la teinte, en lineaire, comme le fait le shader des arbres proches."""
    a = np.asarray(image).astype(np.float32) / 255.0
    lin = np.where(a[..., :3] <= 0.04045, a[..., :3] / 12.92, ((a[..., :3] + 0.055) / 1.055) ** 2.4)
    leaf = foliage(lin)[..., None]
    lin = lin * (1.0 - leaf + leaf * np.array(tint, dtype=np.float32))
    srgb = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * np.clip(lin, 0.0, 1.0) ** (1 / 2.4) - 0.055)
    return Image.fromarray((np.concatenate([srgb, a[..., 3:]], axis=2) * 255.0 + 0.5).astype(np.uint8), "RGBA")


def snowy(image, raw):
    """Neige posee sur le feuillage : le haut de chaque masse claire blanchit, le tronc reste."""
    a = np.asarray(image).astype(np.float32) / 255.0
    rgb, alpha = a[..., :3], a[..., 3:]
    r = np.asarray(raw).astype(np.float32) / 255.0
    green = foliage(((r[..., :3] + 0.055) / 1.055) ** 2.4)                         # feuillage, pas l'ecorce
    luma = rgb @ np.array([0.3, 0.59, 0.11], dtype=np.float32)
    # Ce qui est eclaire par le haut : plus clair que ce qu'il y a juste au-dessous.
    below = np.roll(luma, -6, axis=0)
    lit = np.clip((luma - below) * 5.0 + 0.45, 0.0, 1.0)
    rng = np.random.default_rng(7)
    grain = rng.random(luma.shape, dtype=np.float32) * 0.25
    amount = np.clip(green * (0.3 + 0.6 * lit) + grain * green - 0.08, 0.0, 0.85)[..., None]
    snow = np.array([0.93, 0.95, 1.0], dtype=np.float32)
    out = rgb * (1.0 - amount) + snow * amount
    return Image.fromarray((np.concatenate([out, alpha], axis=2) * 255.0 + 0.5).astype(np.uint8), "RGBA")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (model, snow, tint) in ARBRES.items():
        dst = OUT / f"{name}.png"
        with gpulock.hold(0, f"portrait de l'arbre {name} (Blender)"):
            done = subprocess.run([BLENDER, "--background", "--python", str(ROOT / "tools/blender/tree_card.py"),
                                   "--", str(ROOT / model), str(dst)], capture_output=True, text=True)
        size = [line for line in done.stdout.splitlines() if line.startswith("CARTE ")]
        if done.returncode != 0 or not size or not dst.exists():
            sys.exit(f"{name} : Blender a echoue\n{done.stdout[-2000:]}\n{done.stderr[-2000:]}")
        raw = Image.open(dst).convert("RGBA")
        image = tinted(raw, tint)
        image.save(dst)
        print(f"{name:10s} {image.width}x{image.height}  hauteur et envergure du modele : {size[-1][6:]}")
        files = [dst]
        if snow:
            files.append(OUT / f"{name}_snow.png")
            snowy(image, raw).save(files[-1])
        for f in files:
            f.with_name(f.name + ".import").write_text(IMPORT, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
