"""Telecharge les matieres photographiques des decors (Poly Haven, CC0) et regle leur import Godot.

    python tools/fetch_textures.py            # tout ce qui manque
    python tools/fetch_textures.py --list     # la liste, avec la taille reelle de chaque matiere

Chaque matiere va dans game/assets/textures/<nom>/ : <nom>_diff_2k.jpg (couleur), <nom>_nor_gl_2k.jpg
(relief), <nom>_arm_2k.jpg (occlusion, rugosite, metal dans R, V, B). Les matieres "vues de haut" (MACRO)
n'ont que la couleur, en 1K : elles donnent au sol ses grandes taches vues de loin.

TAILLE est le cote reel de la photographie, en metres (donne par Poly Haven) : tools/build_map.py en tire
l'echelle de projection, pour qu'une brique ou une tuile ait sa vraie taille.

L'import est regle ici (compression pour la carte graphique, mipmaps, cartes de relief declarees) parce que
Godot ne le fait de lui-meme que dans l'editeur : sans cela chaque image occupe 16 Mo de memoire video.
Ensuite : godot --headless --path game --import
"""
import json
import sys
import urllib.request
from pathlib import Path

TEXTURES = Path(__file__).resolve().parent.parent / "game" / "assets" / "textures"

# nom Poly Haven -> cote reel (m)
TAILLE = {
    # enduits et pierres du village
    "painted_plaster_wall": 2.0, "white_rough_plaster": 1.0, "plastered_wall_04": 3.1,
    "castle_wall_varriation": 2.0, "stone_wall_04": 1.7, "clay_roof_tiles_02": 2.5,
    "weathered_brown_planks": 1.7, "dark_wooden_planks": 2.0, "wood_shutter": 1.0, "wooden_garage_door": 1.9,
    "cobblestone_floor_08": 2.0,
    # beton, tole, acier
    "concrete_wall_008": 2.7, "dirty_concrete": 3.0, "concrete_brick_wall_001": 3.0, "concrete_floor_worn_001": 3.0,
    "hangar_concrete_floor": 2.0, "factory_brick": 1.5,
    "corrugated_iron_02": 2.7, "corrugated_iron": 1.1, "factory_wall": 3.0, "painted_metal_shutter": 2.0,
    "rusty_metal_sheet": 1.9, "rusty_metal_02": 1.0, "rusty_metal_04": 2.0, "metal_plate_02": 2.0, "metal_plate": 0.5,
    "container_side": 2.5, "asphalt_04": 4.0, "gravel_floor_02": 2.0,
    # nature
    "forrest_ground_01": 2.0, "grass_path_2": 2.0, "leafy_grass": 2.0, "rock_face_03": 2.6,
    "snow_02": 2.0, "snow_01": 2.0, "wood_plank_wall": 1.0, "wood_floor_deck": 1.7, "bark_brown_02": 1.0,
}
MACRO = {"rocky_terrain_02": 90.0, "snow_field_aerial": 80.0}
MAPS = ("diff", "nor_gl", "arm")

IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality={hq}
compress/normal_map={normal}
mipmaps/generate=true
detect_3d/compress_to=0
"""


def fetch(url, dst):
    if dst.exists():
        return False
    dst.parent.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": "asset-fetch"})
    with urllib.request.urlopen(req, timeout=180) as response:
        data = response.read()
    if not data.startswith(b"\xff\xd8"):
        raise ValueError(f"contenu inattendu : {url}")
    dst.write_bytes(data)
    print(f"{dst.relative_to(TEXTURES)}  {len(data) / 1e6:.1f} Mo", flush=True)
    return True


def links(name, size):
    """Adresses des cartes d'une matiere (les noms de fichier varient d'une matiere a l'autre) : diff, nor_gl, arm."""
    req = urllib.request.Request(f"https://api.polyhaven.com/files/{name}", headers={"User-Agent": "asset-fetch"})
    with urllib.request.urlopen(req, timeout=60) as response:
        files = json.loads(response.read().decode("utf-8"))
    return {kind: files[key][size]["jpg"]["url"] for kind, key in (("diff", "Diffuse"), ("nor_gl", "nor_gl"), ("arm", "arm")) if key in files}


def settle(image, kind):
    """Le reglage d'import d'une image neuve (un .import deja la n'est pas touche)."""
    path = image.with_name(image.name + ".import")
    if not path.exists():
        path.write_text(IMPORT.format(hq="true" if kind == "diff" else "false", normal="1" if kind == "nor_gl" else "2"),
                        encoding="utf-8", newline="\n")


def main():
    if "--list" in sys.argv:
        for name, size in sorted({**TAILLE, **MACRO}.items()):
            print(f"{name:28s} {size:5.1f} m")
        return
    for name, maps, size in [(n, MAPS, "2k") for n in TAILLE] + [(n, ("diff",), "2k") for n in MACRO]:
        targets = {kind: TEXTURES / name / f"{name}_{kind}_{size}.jpg" for kind in maps}
        if not all(t.exists() for t in targets.values()):
            found = links(name, size)
            for kind, dst in targets.items():
                if kind not in found:
                    sys.exit(f"{name} : pas de carte {kind} chez Poly Haven")
                fetch(found[kind], dst)
        for kind, dst in targets.items():
            settle(dst, kind)


if __name__ == "__main__":
    main()
