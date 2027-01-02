"""Range les trois soldats refaits dans le fichier du jeu : game/assets/models/soldier/soldier.glb.

    python tools/soldier_pack.py [--levels assault light heavy] [--out game/assets/models/soldier]
                                 [--color 4096 2048] [--maps 2048 1024]
    godot --headless --path game --import      # cree les .import
    python tools/soldier_pack.py --godot       # textures compressees pour la carte graphique, mipmaps
    godot --headless --path game --import      # refait l'import des images reglees

Entrees, par niveau (id = soldier_<niveau>) :
  art/<id>/skinned.glb              le corps allege, ses poids de peau et ses brassards (tools/blender/skin_soldier.py)
  art/<id>/parts/<id>.glb           le modele en pleine resolution, dont viennent les textures (tools/parts.py),
  art/<id>/parts/<id>_tiles.json    et la place de chaque morceau dans son image ; a defaut : art/<id>/raw.glb
  art/<id>/skins/<tenue>.png        la couleur de chaque tenue, deja a la taille du jeu (tools/soldier_skin.py)
et l'ancien game/assets/models/bod/soldier.glb : ses 24 os, sa peau (matrices de repos) et ses 19 clips sont
recopies tels quels, octet pour octet ; seuls les maillages changent. Les clips complementaires restent dans
bod/soldier_anims.glb (son squelette au repos n'est pas le meme : les reunir changerait des poses).

Sorties, dans --out :
  soldier.glb                       armature, clips, Part_Soldier<Niveau> / Soldier<Niveau> (matiere du meme nom) et
                                    Part_Armbands<Niveau> / Armbands<Niveau> (matiere "Team"), images a cote
  soldier_<niveau>.png              couleur de la tenue standard (--color), soldier_<niveau>_<tenue>.png : les autres
  soldier_<niveau>_normal.png, soldier_<niveau>_orm.png   relief, occlusion/rugosite/metal (--maps)

La texture du jeu : l'image du modele complet (corps 4096 x 4096 et, a sa droite, la colonne des morceaux) est
ramenee a --color. La colonne des morceaux est reduite de moitie, le corps prend le reste de la largeur ; les
coordonnees de texture suivent. "metal" de l'element (art/assets.json) regle la part de metal gardee, "two_sided"
montre la matiere des deux cotes.
"""
import argparse
import io
import json
import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import reproject as rp  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "art"
OLD = ROOT / "game/assets/models/bod/soldier.glb"
LEVELS = {"assault": "Assault", "light": "Light", "heavy": "Heavy"}
SKINS = ("urban", "forest", "arctic", "night", "black")
KINDS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
SIZES = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
TYPES = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}

Image.MAX_IMAGE_PIXELS = None


def raw(doc, parts, index):
    """Les octets d'un accesseur, sans les interpreter."""
    acc = doc["accessors"][index]
    view = doc["bufferViews"][acc["bufferView"]]
    width = KINDS[acc["type"]] * SIZES[acc["componentType"]]
    if view.get("byteStride", width) != width:
        sys.exit("tampon entrelace : non gere")
    start = acc.get("byteOffset", 0)
    return parts[acc["bufferView"]][start:start + acc["count"] * width]


def values(doc, parts, index):
    acc = doc["accessors"][index]
    data = np.frombuffer(raw(doc, parts, index), dtype=TYPES[acc["componentType"]])
    return data.reshape(acc["count"], KINDS[acc["type"]]) if KINDS[acc["type"]] > 1 else data


class Writer:
    """Un .glb en construction : vues du tampon et accesseurs."""

    def __init__(self):
        self.parts, self.views, self.accessors = [], [], []

    def add_raw(self, data, accessor, target=None):
        self.parts.append(bytes(data))
        view = {"buffer": 0, "byteLength": len(data)}
        if target:
            view["target"] = target
        self.views.append(view)
        acc = {k: v for k, v in accessor.items() if k not in ("bufferView", "byteOffset")}
        acc["bufferView"] = len(self.views) - 1
        self.accessors.append(acc)
        return len(self.accessors) - 1

    def add(self, array, kind, comp, target, bounds=False):
        array = np.ascontiguousarray(array)
        acc = {"componentType": comp, "count": len(array), "type": kind}
        if bounds:
            acc["min"], acc["max"] = array.min(axis=0).tolist(), array.max(axis=0).tolist()
        return self.add_raw(array.tobytes(), acc, target)


def game_layout(tiles, color):
    """Ou va chaque morceau de l'image du modele complet dans la texture du jeu : une fonction u -> u' (v ne change
    pas), et les rectangles a recopier (source en fractions de l'image, destination en fractions de la texture)."""
    body = tiles[""]
    split = body[2]                                     # a gauche le corps, a droite la colonne des morceaux
    if split >= 0.999:
        return (lambda u: u), [((0.0, 1.0), (0.0, 1.0))]
    width, height = color
    # colonne des morceaux : moitie de sa taille d'origine, comme la hauteur (4096 -> 2048)
    ratio = (1.0 - split) / split                       # largeur de la colonne / largeur du corps (carre)
    column = ratio * height / width                     # part de la largeur du jeu, a l'echelle de la hauteur
    edge = 1.0 - column

    def remap(u):
        return np.where(u <= split, u * edge / split, edge + (u - split) * column / (1.0 - split))
    return remap, [((0.0, split), (0.0, edge)), ((split, 1.0), (edge, 1.0))]


def resample(image, rects, size):
    out = Image.new(image.mode, size)
    w, h = image.size
    for (s0, s1), (d0, d1) in rects:
        x0, x1 = round(d0 * size[0]), round(d1 * size[0])
        piece = image.crop((round(s0 * w), 0, round(s1 * w), h)).resize((x1 - x0, size[1]), Image.LANCZOS)
        out.paste(piece, (x0, 0))
    return out


def source_images(asset_id):
    """(couleur, orm, relief) du modele en pleine resolution, la place des morceaux, et sa matiere."""
    joined = ART / asset_id / "parts" / f"{asset_id}.glb"
    tiles_file = joined.with_name(joined.stem + "_tiles.json")
    if joined.exists() and tiles_file.exists():
        path, tiles = joined, json.loads(tiles_file.read_text(encoding="utf-8"))
    else:
        path, tiles = ART / asset_id / "raw.glb", {"": [0.0, 0.0, 1.0, 1.0]}
    doc, parts = rp.read_glb(path)
    mat = doc["materials"][0]
    slots = [mat["pbrMetallicRoughness"]["baseColorTexture"]["index"],
             mat["pbrMetallicRoughness"]["metallicRoughnessTexture"]["index"], mat["normalTexture"]["index"]]
    images = [Image.open(io.BytesIO(parts[doc["images"][doc["textures"][s]["source"]]["bufferView"]])) for s in slots]
    return images, tiles, mat, path


def godot_textures(folder):
    """Regle l'import Godot des images du dossier : compression pour la carte graphique (BC7) et mipmaps, relief
    declare comme tel. Godot ne le fait de lui-meme que dans l'editeur ; sans cela chaque image de couleur occupe
    32 Mo de memoire video au lieu de 11. Une premiere passe d'import doit avoir cree les .import ; l'ancien
    fichier importe est efface, ce qui oblige Godot a refaire l'import au lancement suivant. Rend le nombre
    d'images dont le reglage a change."""
    game = ROOT / "game"
    changed = 0
    for path in sorted(Path(folder).glob("*.png.import")):
        wanted = {"compress/mode": "2", "compress/high_quality": "true", "mipmaps/generate": "true",
                  "detect_3d/compress_to": "0", "compress/normal_map": "1" if path.name.endswith("_normal.png.import") else "2"}
        text = path.read_text(encoding="utf-8")
        new = text
        for key, value in wanted.items():
            new = re.sub(rf"^{re.escape(key)}=.*$", f"{key}={value}", new, flags=re.M)
        if new == text:
            continue
        path.write_text(new, encoding="utf-8", newline="\n")
        for found in re.findall(r'"res://(\.godot/imported/[^"]+?)\.(?:[a-z0-9]+\.)?ctex"', text):
            for old in game.glob(found + ".*"):
                old.unlink()
        changed += 1
    return changed


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--levels", nargs="+", default=list(LEVELS), choices=list(LEVELS))
    ap.add_argument("--out", default=str(ROOT / "game/assets/models/soldier"))
    ap.add_argument("--color", type=int, nargs=2, default=[4096, 2048], metavar=("LARGEUR", "HAUTEUR"))
    ap.add_argument("--maps", type=int, nargs=2, default=[2048, 1024], metavar=("LARGEUR", "HAUTEUR"),
                    help="taille du relief et de l'image occlusion/rugosite/metal")
    ap.add_argument("--name", default="soldier", help="nom du fichier .glb (sans extension)")
    ap.add_argument("--no-images", action="store_true", help="ne reecrit pas les images (maillages et poids seuls)")
    ap.add_argument("--godot", action="store_true",
                    help="ne fait que regler l'import Godot des images deja en place (apres une premiere passe de godot --import)")
    args = ap.parse_args()

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    if args.godot:
        print(f"{godot_textures(out_dir)} image(s) reglee(s) ; a faire maintenant : godot --headless --path game --import")
        return
    assets = json.loads((ART / "assets.json").read_text(encoding="utf-8"))
    old, old_parts = rp.read_glb(OLD)
    bones = [n for n in old["nodes"] if "mesh" not in n]
    names = [n["name"] for n in bones]
    joint_of = {old["nodes"][j]["name"]: k for k, j in enumerate(old["skins"][0]["joints"])}
    w = Writer()

    # squelette, peau et clips : recopies tels quels
    copied = {}

    def keep(index):
        if index not in copied:
            copied[index] = w.add_raw(raw(old, old_parts, index), old["accessors"][index])
        return copied[index]
    skin = dict(old["skins"][0])
    skin["inverseBindMatrices"] = keep(skin["inverseBindMatrices"])
    animations = []
    for clip in old["animations"]:
        clip = json.loads(json.dumps(clip))
        for sampler in clip["samplers"]:
            sampler["input"], sampler["output"] = keep(sampler["input"]), keep(sampler["output"])
        animations.append(clip)

    nodes = [json.loads(json.dumps(n)) for n in bones]
    meshes, materials, textures, images = [], [], [], []
    team = next(m for m in old["materials"] if m["name"] == "Team")
    materials.append(json.loads(json.dumps(team)))
    scene_nodes = [k for k, n in enumerate(old["nodes"]) if "mesh" not in n and k in old["scenes"][0]["nodes"]]
    report = []
    for level in args.levels:
        asset_id, title = "soldier_" + level, LEVELS[level]
        asset = assets[asset_id]
        pics, tiles, source_mat, source = source_images(asset_id)
        remap, rects = game_layout(tiles, args.color)
        files = {"color": f"{args.name}_{level}.png", "orm": f"{args.name}_{level}_orm.png", "normal": f"{args.name}_{level}_normal.png"}
        if not args.no_images:
            resample(pics[0].convert("RGB"), rects, tuple(args.color)).save(out_dir / files["color"])
            resample(pics[1].convert("RGB"), rects, tuple(args.maps)).save(out_dir / files["orm"])
            resample(pics[2].convert("RGB"), rects, tuple(args.maps)).save(out_dir / files["normal"])
            for skin_name in SKINS:
                done = ART / asset_id / "skins" / f"{skin_name}.png"
                if done.exists():
                    picture = Image.open(done).convert("RGB")
                    if picture.size != tuple(args.color):
                        picture = picture.resize(tuple(args.color), Image.LANCZOS)
                    picture.save(out_dir / f"{args.name}_{level}_{skin_name}.png")
        base = len(images)
        images += [{"uri": files["color"]}, {"uri": files["orm"]}, {"uri": files["normal"]}]
        textures += [{"sampler": 0, "source": base + k} for k in range(3)]
        material = {"name": "Soldier" + title,
                    "pbrMetallicRoughness": {"baseColorTexture": {"index": base}, "metallicRoughnessTexture": {"index": base + 1},
                                             "metallicFactor": float(asset.get("metal", 1.0)), "roughnessFactor": 1.0},
                    "normalTexture": {"index": base + 2}}
        if "occlusionTexture" in source_mat:
            material["occlusionTexture"] = {"index": base + 1}
        if asset.get("two_sided"):
            material["doubleSided"] = True
        materials.append(material)

        doc, parts = rp.read_glb(ART / asset_id / "skinned.glb")
        mine = [doc["nodes"][j]["name"] for j in doc["skins"][0]["joints"]]
        to_old = np.array([joint_of[n] for n in mine])
        for part, mat_index in (("Armbands" + title, 0), ("Soldier" + title, len(materials) - 1)):
            node = next(n for n in doc["nodes"] if n.get("name") == "Part_" + part)
            prims = []
            for prim in doc["meshes"][node["mesh"]]["primitives"]:
                a = prim["attributes"]
                position = values(doc, parts, a["POSITION"]).astype(np.float32)
                weights = values(doc, parts, a["WEIGHTS_0"]).astype(np.float32)
                joints = to_old[values(doc, parts, a["JOINTS_0"]).astype(np.int64)]
                joints[weights <= 0] = 0
                weights /= np.maximum(weights.sum(axis=1, keepdims=True), 1e-9)
                attrs = {"POSITION": w.add(position, "VEC3", 5126, 34962, True),
                         "NORMAL": w.add(values(doc, parts, a["NORMAL"]).astype(np.float32), "VEC3", 5126, 34962),
                         "JOINTS_0": w.add(joints.astype(np.uint8), "VEC4", 5121, 34962),
                         "WEIGHTS_0": w.add(weights, "VEC4", 5126, 34962)}
                if "TEXCOORD_0" in a and mat_index:
                    uv = values(doc, parts, a["TEXCOORD_0"]).astype(np.float64)
                    uv[:, 0] = remap(uv[:, 0])
                    attrs["TEXCOORD_0"] = w.add(uv.astype(np.float32), "VEC2", 5126, 34962)
                index = values(doc, parts, prim["indices"]).astype(np.uint32)
                prims.append({"attributes": attrs, "indices": w.add(index, "SCALAR", 5125, 34963), "material": mat_index})
                report.append(f"{part} : {len(index) // 3} triangles, {len(position)} sommets, "
                              f"de {position.min(axis=0).round(3).tolist()} a {position.max(axis=0).round(3).tolist()}")
            meshes.append({"name": part, "primitives": prims})
            nodes.append({"name": "Part_" + part, "mesh": len(meshes) - 1, "skin": 0})
            scene_nodes.append(len(nodes) - 1)

    doc = {"asset": {"version": "2.0", "generator": "tools/soldier_pack.py"}, "scene": 0, "scenes": [{"nodes": scene_nodes}],
           "nodes": nodes, "meshes": meshes, "materials": materials, "skins": [skin], "animations": animations,
           "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 33071, "wrapT": 33071}],
           "textures": textures, "images": images, "accessors": w.accessors, "bufferViews": w.views}
    target = out_dir / f"{args.name}.glb"
    rp.write_glb(target, doc, w.parts)
    print(f"{target} : {target.stat().st_size / 1e6:.1f} Mo, {len(animations)} clips, {len(names)} os")
    for line in report:
        print("  " + line)


if __name__ == "__main__":
    main()
