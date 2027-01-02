"""Tete et mains d'un personnage generees a part, puis greffees sur le corps.

    python tools/parts.py <id> [--only image mesh paint join] [--gpu 0] [--mesh-gpu 1] [--force]

TRELLIS donne a un objet une image de 1024 points et une grille de taille fixe. Sur un personnage entier, bras
ecartes, la tete en recoit 130 points de haut et une main 60 : le visage est approximatif, les doigts se soudent.
Generee seule, chaque partie remplit le cadre. Ici, pour chaque morceau du reglage "parts" de l'element :

  image : le morceau est recadre dans l'image de face, agrandi (RealESRGAN), puis redessine par FLUX en partant
          du recadrage lui-meme, l'image de face en reference : un vrai gros plan, ou rien n'a bouge de place.
          -> art/<id>/parts/<morceau>.png
  mesh  : pixal3d en tire un modele (un buste, une main et son poignet). -> art/<id>/parts/<morceau>_raw.glb
  paint : le modele est repeint tout autour (tools/repaint.py), puis son gros plan y est reporte point pour
          point (tools/reproject.py, camera de pixal3d). -> art/<id>/parts/<morceau>.glb
  join  : les morceaux sont places sur art/<id>/raw.glb, le corps est coupe, les textures sont rangees cote a
          cote dans une seule image. -> art/<id>/parts/<id>.glb, que tools/blender/finalize_prop.py prend a la
          place de raw.glb, et <id>_tiles.json : la place de chaque texture dans l'image (u0, v0, u1, v1).

Le reglage, dans art/assets.json (les points sont ceux de l'image de face, 1024 x 1024) :

    "parts": {"head": {"crop": [384, 14, 256],              le carre recadre : x, y, cote
                       "cut": [[400, 218], [620, 218]],     la ligne de coupe (deux points, ou plus : voir plus bas)
                       "keep": [512, 120],                  un point du cote du morceau
                       "upright": true,                     garde l'aplomb de son propre modele (la tete)
                       "shows": "the head and shoulders of this exact man: same face, ...",
                       "what": "man", "details": "...",     pour le repeint (tools/repaint.py)
                       "faces": 40000, "atlas": 2048, "lap": 0.012, "tuck": 0.005, "tilt": 0, "weld": 0}}

Le calage. pixal3d construit chaque modele dans le repere de sa camera : elle vise le centre du carre que
trellis-cli decoupe autour du sujet, champ de 49,13 degres, a 0,5 / tan(champ / 2) du centre du modele. Le gros
plan etant un detail de l'image de face, son centre donne le rayon de la camera du corps sur lequel se trouve le
morceau, et le rapport des deux cadrages donne l'echelle ; reste la profondeur, cherchee la ou le morceau colle
le mieux au corps. Le morceau est tourne vers la camera du corps, comme l'est cette partie du corps ; la tete
("upright") garde au contraire son propre aplomb, a l'inclinaison "tilt" de l'element pres, que finalize_prop.py
redressera : dans le corps, que pixal3d fait pencher vers son appareil, elle piquerait du nez.

La coupe. Le plan passe par l'oeil de la camera et par la ligne "cut". Le corps est coupe sur ce plan, le
morceau un peu plus loin ("lap", en fraction de la taille) : il recouvre le bord du corps, qui est rentre dessous
("tuck"). Une coupe se cache au mieux sur un bord de vetement : le col, le revers d'une manche.

Une ligne "cut" de plus de deux points donne un plan par segment : le morceau est ce qui se trouve du cote de
"keep" de tous les plans a la fois (un contour convexe). Une capuche qui retombe sur les epaules n'a pas de cou
ou couper droit : la ligne descend le long d'elle, passe sous sa pointe et remonte, sans emporter les epaules.

La soudure ("weld", en fraction de la taille ; 0 = aucune). Le buste d'un gros plan n'a pas l'epaisseur de celui
du corps entier : a la coupe, l'un depasse de l'autre. Sur la hauteur "weld" au-dessus de la coupe, le morceau
glisse peu a peu vers ce qui reste du corps, et son bord en suit la surface, a la distance "skin" au-dessus d'elle
(0,0015 de la taille ; davantage pour un vetement pose sur un autre, qui doit rester dessus).

"seed" : la graine de la forme de ce morceau, a la place de celle de l'element (art/<id>/pick.json), quand
pixal3d invente quelque chose (une monture de casque prolongee en arceau jusqu'a la nuque).

"rough" (0 a 1) est la rugosite la plus basse permise au morceau. pixal3d donne aux gros plans une matiere
plus lisse qu'au corps entier (0,55 contre 1 sur le meme coton) : sans cela la capuche luit comme du satin
sur un vetement mat.
"""
import argparse
import io
import json
import math
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import cv2
import numpy as np
from PIL import Image
from scipy.spatial import cKDTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
import reproject as rp  # noqa: E402
from views import front_image  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "art"
SD_CLI = Path("C:/ai/bin/sd/cuda/current/sd-cli.exe")
SD_MODELS = Path("C:/ai/models/sd-catalog/image")
ESRGAN = "C:/ai/models/upscale/RealESRGAN_x4plus.pth"
TRELLIS_CLI = Path("C:/ai/bin/trellis/current/trellis-cli.exe")
TRELLIS_MODELS = Path("C:/ai/models/3d/TRELLIS.2")

STEPS = ("image", "mesh", "paint", "join")
PROMPT = ("A real close-up studio photograph of {shows}, as in the reference image. Same viewpoint, same outline, same "
          "position and size in the frame: every part stays exactly where it is. Soft even studio lighting, no cast "
          "shadow, plain light grey seamless background, photorealistic, highly detailed, sharp focus. No text, no logo.")
AROUND = ["0:0", "60:0", "120:0", "180:0", "240:0", "300:0", "0:55", "180:55"]      # les angles du repeint
FOV = math.radians(49.13)           # la camera de pixal3d, que trellis-cli ecrit dans son journal
TAN = math.tan(FOV / 2)
DIST = 0.5 / TAN
EYE = np.array([0.0, 0.0, DIST])    # dans le repere du modele : x a droite de l'image, y en haut, z vers l'appareil

Image.MAX_IMAGE_PIXELS = None


def run(cmd, log):
    start = time.time()
    with open(log, "w", encoding="utf-8", errors="replace") as f:
        code = subprocess.call([str(c) for c in cmd], stdout=f, stderr=subprocess.STDOUT)
    return code, time.time() - start


# ---------------------------------------------------------------- les trois premieres etapes

def make_image(asset_id, name, part, out, gpu):
    front = front_image(asset_id)
    x0, y0, side = part["crop"]
    small, big, start = out.with_name(name + "_crop.png"), out.with_name(name + "_x4.png"), out.with_name(name + "_start.png")
    # photo_front.png : la meme image de face en plus fin (1536 points quand vue_front.png en a 1024) ; le
    # recadrage, donne en points de vue_front.png, y est pris quand elle existe
    fine = front.with_name("photo_front.png")
    if fine.exists():
        k = Image.open(fine).size[0] / Image.open(front).size[0]
        Image.open(fine).convert("RGB").crop(tuple(round(v * k) for v in (x0, y0, x0 + side, y0 + side))).save(small)
    else:
        Image.open(front).convert("RGB").crop((x0, y0, x0 + side, y0 + side)).save(small)
    code, _ = run([SD_CLI, "-M", "upscale", "--upscale-model", ESRGAN, "-i", small, "-o", big, "--backend", f"upscaler=cuda{gpu}"],
                  out.with_suffix(".log"))
    if code != 0 or not big.exists():
        sys.exit(f"agrandissement en echec, voir {out.with_suffix('.log')}")
    Image.open(big).convert("RGB").resize((1024, 1024), Image.LANCZOS).save(start)
    dev = f"cuda{gpu}"
    code, secs = run([SD_CLI,
                      "--diffusion-model", SD_MODELS / "diffusion_models/flux3-image-klein-Q8_0.gguf",
                      "--llm", SD_MODELS / "text_encoders/Qwen3VL-4B-Instruct-Q8_0.gguf",
                      "--llm_vision", SD_MODELS / "text_encoders/mmproj-Qwen3VL-4B-Instruct-Q8_0.gguf",
                      "--vae", SD_MODELS / "vae/flux2-vae.safetensors",
                      "--cfg-scale", "1.0", "--steps", "16", "--sampling-method", "euler",
                      "--attn-type", "off,diffusion=flash", "--offload-to-cpu", "--max-vram", "-1",
                      "--backend", f"diffusion={dev},te={dev},vae={dev}",
                      "-W", "1024", "-H", "1024", "-s", part.get("seed", 1), "-p", PROMPT.format(shows=part["shows"]),
                      "-i", start, "--strength", part.get("strength", 0.5), "-r", front, "-o", out], out.with_suffix(".log"))
    if code != 0 or not out.exists():
        sys.exit(f"gros plan en echec, voir {out.with_suffix('.log')}")
    for extra in (small, big, start, out.with_suffix(".log")):
        extra.unlink(missing_ok=True)
    print(f"{out}  ({secs:.0f} s)", flush=True)


def make_mesh(image, part, out, gpu, seed):
    code, secs = run([TRELLIS_CLI, image, out, "--models", TRELLIS_MODELS, "--gpu", gpu, "--require-gpu", "--res", 1024,
                      "--faces", part.get("faces", 30000), "--atlas", part.get("atlas", 2048), "--seed", seed,
                      "--normal-map", "on", "--webp", "off", "--cull-hidden", "--verbose", "--model", "pixal3d"], out.with_suffix(".log"))
    if code != 0 or not out.exists():
        sys.exit(f"modele en echec, voir {out.with_suffix('.log')}")
    for extra in (".ply", "_base.png", "_cutout.png", "_normal.png", "_orm.png"):
        out.with_name(out.stem + extra).unlink(missing_ok=True)
    print(f"{out}  ({secs:.0f} s)", flush=True)


def paint(image, part, raw, out, gpu):
    work = out.with_name(out.stem + "_vues")
    painted = out.with_name(out.stem + "_repeint.glb")
    cmd = [sys.executable, ROOT / "tools/repaint.py", raw, painted, "--what", part.get("what", "object"), "--photo", image,
           "--views", *AROUND, "--gpu", gpu, "--work", work]
    if part.get("details"):
        cmd += ["--details", part["details"]]
    code, secs = run(cmd, out.with_suffix(".log"))
    if code == 0:
        code, more = run([sys.executable, ROOT / "tools/reproject.py", painted, out, "--view", f"{image}:pixal", "--esrgan", gpu],
                         out.with_suffix(".log"))
        secs += more
    if code != 0 or not out.exists():
        sys.exit(f"repeint en echec, voir {out.with_suffix('.log')}")
    shutil.rmtree(work, ignore_errors=True)
    painted.unlink(missing_ok=True)
    out.with_suffix(".log").unlink(missing_ok=True)
    print(f"{out}  ({secs:.0f} s)", flush=True)


# ---------------------------------------------------------------- maillage

def load(path):
    doc, parts = rp.read_glb(path)
    node = doc["nodes"][0]
    if len(doc["nodes"]) != 1 or any(k in node for k in ("matrix", "rotation", "scale", "translation")):
        sys.exit(f"{path} : un seul noeud sans transformation attendu (une sortie de trellis-cli)")
    prim = doc["meshes"][node["mesh"]]["primitives"][0]
    a = prim["attributes"]
    mesh = {"p": rp.accessor(doc, parts, a["POSITION"]).astype(np.float64),
            "n": rp.accessor(doc, parts, a["NORMAL"]).astype(np.float64),
            "t": rp.accessor(doc, parts, a["TANGENT"]).astype(np.float64),
            "uv": rp.accessor(doc, parts, a["TEXCOORD_0"]).astype(np.float64),
            "f": rp.accessor(doc, parts, prim["indices"]).astype(np.int64).reshape(-1, 3)}
    mat = doc["materials"][0]
    slots = [mat["pbrMetallicRoughness"]["baseColorTexture"]["index"],
             mat["pbrMetallicRoughness"]["metallicRoughnessTexture"]["index"], mat["normalTexture"]["index"]]
    images = [Image.open(io.BytesIO(parts[doc["images"][doc["textures"][s]["source"]]["bufferView"]])) for s in slots]
    return mesh, images, doc


def compact(mesh, keep_faces):
    f = mesh["f"][keep_faces]
    used = np.zeros(len(mesh["p"]), dtype=bool)
    used[f.ravel()] = True
    index = np.cumsum(used) - 1
    return {"p": mesh["p"][used], "n": mesh["n"][used], "t": mesh["t"][used], "uv": mesh["uv"][used], "f": index[f]}


def close_holes(mesh, widest, most=12):
    """Rebouche les petits trous du maillage (pixal3d en laisse : un point de jour au milieu d'un dos). Un trou est
    une boucle de bords d'au plus `most` sommets et `widest` de large ; il recoit un eventail de faces d'une seule
    couleur, prise a deux aretes de son bord (le bord lui-meme, qu'aucune image ne voit de face, est mal peint).
    Rend le nombre de trous bouches."""
    p, f = mesh["p"], mesh["f"]
    _, same = np.unique(np.round(p, 6), axis=0, return_inverse=True)     # sommets dedoubles aux coutures de texture
    g = same[f]
    half = {}                                           # demi-arete (a, b) -> sommet d'origine de a
    for a, b in ((0, 1), (1, 2), (2, 0)):
        for u, v, origin in zip(g[:, a].tolist(), g[:, b].tolist(), f[:, a].tolist()):
            half[(u, v)] = -1 if (u, v) in half else origin              # deux fois la meme : maillage douteux
    after, start = {}, {}
    for (u, v), origin in half.items():
        if origin >= 0 and (v, u) not in half:
            after[u] = -1 if u in after else v          # deux bords partent du meme sommet : on n'y touche pas
            start[u] = origin
    alone = {frozenset(face) for face in g.tolist()}
    beside, origin_of = {}, {}
    for face, corners in zip(g.tolist(), f.tolist()):
        for k in range(3):
            beside.setdefault(face[k], set()).update((face[k - 1], face[k - 2]))
            origin_of[face[k]] = corners[k]
    done, added, faces = set(), [], []
    for first in list(after):
        loop, at = [], first
        while at not in done and after.get(at, -1) >= 0 and len(loop) <= most:
            done.add(at)
            loop.append(at)
            at = after[at]
        if at != first or not 3 <= len(loop) <= most or frozenset(loop) in alone:
            continue
        rim = np.array([start[k] for k in loop[::-1]])  # a rebours du bord : la face regarde du meme cote que ses voisines
        if np.ptp(p[rim], axis=0).max() > widest:
            continue
        ring = set(loop)
        for _ in range(2):
            wider = set().union(*(beside[k] for k in ring)) - ring
            ring = wider or ring
        tint = origin_of[min(ring)]
        base = len(p) + len(added)
        added.extend(rim.tolist())
        faces.extend([base, base + k, base + k + 1] for k in range(1, len(rim) - 1))
        for index in range(base, base + len(rim)):
            start[index] = tint
    if not faces:
        return 0
    added = np.array(added)
    for key in ("p", "n", "t"):
        mesh[key] = np.concatenate([mesh[key], mesh[key][added]])
    color = np.array([start[len(p) + k] for k in range(len(added))])     # une seule couleur par trou
    mesh["uv"] = np.concatenate([mesh["uv"], mesh["uv"][color]])
    mesh["f"] = np.concatenate([f, np.array(faces, dtype=f.dtype)])
    return len({start[len(p) + k] for k in range(len(added))})


def save(path, mesh, images, model_doc):
    """Un .glb d'un seul maillage et d'un seul materiau : couleur, metal et rugosite, relief."""
    parts, views, accessors = [], [], []

    def add(array, kind, comp, target, bounds=False):
        data = np.ascontiguousarray(array)
        parts.append(data.tobytes())
        views.append({"buffer": 0, "byteLength": data.nbytes, "target": target})
        acc = {"bufferView": len(views) - 1, "componentType": comp, "count": len(array), "type": kind}
        if bounds:
            acc["min"], acc["max"] = array.min(axis=0).tolist(), array.max(axis=0).tolist()
        accessors.append(acc)
        return len(accessors) - 1

    attrs = {"POSITION": add(mesh["p"].astype(np.float32), "VEC3", 5126, 34962, True),
             "NORMAL": add(mesh["n"].astype(np.float32), "VEC3", 5126, 34962),
             "TEXCOORD_0": add(mesh["uv"].astype(np.float32), "VEC2", 5126, 34962),
             "TANGENT": add(mesh["t"].astype(np.float32), "VEC4", 5126, 34962)}
    indices = add(mesh["f"].astype(np.uint32).ravel(), "SCALAR", 5125, 34963)
    pics = []
    for image in images:
        buffer = io.BytesIO()
        image.save(buffer, format="PNG")
        parts.append(buffer.getvalue())
        views.append({"buffer": 0, "byteLength": len(parts[-1])})
        pics.append({"bufferView": len(views) - 1, "mimeType": "image/png"})
    material = json.loads(json.dumps(model_doc["materials"][0]))
    material["pbrMetallicRoughness"]["baseColorTexture"]["index"] = 0
    material["pbrMetallicRoughness"]["metallicRoughnessTexture"]["index"] = 1
    material["normalTexture"]["index"] = 2
    if "occlusionTexture" in material:
        material["occlusionTexture"]["index"] = 1
    doc = {"asset": {"version": "2.0", "generator": "tools/parts.py"}, "scene": 0, "scenes": [{"nodes": [0]}],
           "nodes": [{"mesh": 0}], "meshes": [{"primitives": [{"attributes": attrs, "indices": indices, "material": 0}]}],
           "materials": [material], "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 33071, "wrapT": 33071}],
           "textures": [{"sampler": 0, "source": k} for k in range(3)], "images": pics,
           "accessors": accessors, "bufferViews": views}
    rp.write_glb(path, doc, parts)


# ---------------------------------------------------------------- calage

def pixels(points, square):
    """Ou tombent les points du modele dans l'image dont il est tire ; square = le carre decoupe autour du sujet."""
    ox, oy, side = square
    q = side / 2.0
    depth = (DIST - points[:, 2]) * TAN
    return ox + q * (1.0 + points[:, 0] / depth), oy + q * (1.0 - points[:, 1] / depth)


def ray(px, square):
    """Direction (non normee, z = -1) du rayon de la camera qui passe par ce point de l'image."""
    ox, oy, side = square
    q = side / 2.0
    return np.array([(px[0] - ox - q) / q * TAN, -(px[1] - oy - q) / q * TAN, -1.0])


def overlap(mesh, square, alpha):
    x, y = pixels(mesh["p"], square)
    tri = np.stack([x[mesh["f"]], y[mesh["f"]]], axis=-1)
    mask = np.zeros(alpha.shape, dtype=np.uint8)
    for one in np.round(tri * 16).astype(np.int32):     # un par un : donnes ensemble, fillPoly evide les recouvrements
        cv2.fillConvexPoly(mask, one, 255, shift=4)
    mask = mask > 127
    return (mask & (alpha > 0.5)).sum() / max((mask | (alpha > 0.5)).sum(), 1)


def turn(a, b):
    """La plus petite rotation qui amene la direction a sur b."""
    a, b = a / np.linalg.norm(a), b / np.linalg.norm(b)
    v, c = np.cross(a, b), float(a @ b)
    k = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]])
    return np.eye(3) + k + k @ k / (1.0 + c)


def placement(square_b, square_p, crop, z0):
    """Similitude morceau -> corps (X_corps = s R X_morceau + t) quand le centre du morceau est a la profondeur z0
    dans le repere du corps."""
    x0, y0, side = crop
    f = side / 1024.0
    center = (x0 + f * (square_p[0] + square_p[2] / 2.0), y0 + f * (square_p[1] + square_p[2] / 2.0))
    r = ray(center, square_b)
    where = EYE + r * (DIST - z0)
    cos = 1.0 / np.linalg.norm(r)
    # un meme ecart sur le cote se voit sous un angle plus petit loin de l'axe : cos^2 vers le bord, cos le long
    s = f * square_p[2] / square_b[2] * (DIST - z0) * math.sqrt(cos) / DIST
    return s, turn(np.array([0.0, 0.0, 1.0]), -r), where


def settle(source, target, square_b, square_p, crop):
    """Cherche la profondeur du morceau : celle ou il colle le mieux au corps (les 60 % de points les plus proches :
    le morceau a des doigts, un visage, que le corps n'a qu'en gros)."""
    tree = cKDTree(target)
    rng = np.random.default_rng(0)
    pts = source[rng.choice(len(source), min(len(source), 8000), replace=False)]

    def gap(z):
        s, rot, t = placement(square_b, square_p, crop, z)
        dist, _ = tree.query(s * pts @ rot.T + t)
        return float(np.sort(dist)[:int(0.6 * len(dist))].mean())
    lo, hi = target[:, 2].min() - 0.03, target[:, 2].max() + 0.03
    zs = np.linspace(lo, hi, 61)
    best = zs[int(np.argmin([gap(z) for z in zs]))]
    fine = np.linspace(best - (hi - lo) / 60, best + (hi - lo) / 60, 21)
    best = fine[int(np.argmin([gap(z) for z in fine]))]
    s, rot, t = placement(square_b, square_p, crop, best)
    dist, _ = tree.query(s * pts @ rot.T + t)
    return s, rot, t, best, float(np.median(dist))


def surface(mesh, count, normals=False):
    tri = mesh["p"][mesh["f"]]
    area = np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1)
    rng = np.random.default_rng(1)
    pick = rng.choice(len(tri), count, p=area / area.sum())
    w = rng.dirichlet((1, 1, 1), count)
    points = (tri[pick] * w[..., None]).sum(axis=1)
    if not normals:
        return points
    facing = (mesh["n"][mesh["f"][pick]] * w[..., None]).sum(axis=1)
    return points, facing / np.maximum(np.linalg.norm(facing, axis=1, keepdims=True), 1e-9)


def clamp(mesh, side, limit, drop_above, where=None):
    """Retire les faces entierement du mauvais cote de la coupe et ramene sur elle les sommets qui depassent : un
    bord net, sans refaire le maillage. side(points) -> distance a la coupe et normale du plan qui la donne ;
    where : les sommets que la coupe concerne (les autres restent)."""
    dist, normal = side(mesh["p"])
    beyond = (dist > limit) if drop_above else (dist < limit)
    if where is not None:
        beyond &= where
    fb = beyond[mesh["f"]]
    keep = ~fb.all(axis=1)
    edge = np.zeros(len(dist), dtype=bool)
    edge[mesh["f"][keep & fb.any(axis=1)].ravel()] = True
    edge &= beyond
    for _ in range(3):                                  # dans un angle de la coupe, un plan puis l'autre
        mesh["p"][edge] -= (dist[edge] - limit)[:, None] * normal[edge]
        dist, normal = side(mesh["p"])
        edge &= (dist > limit + 1e-9) if drop_above else (dist < limit - 1e-9)
    return keep


def join(asset_id, asset, folder, out):
    parts_cfg = asset["parts"]
    body, body_images, body_doc = load(ART / asset_id / "raw.glb")
    height = float(np.ptp(body["p"][:, 1]))
    print(f"  corps : {close_holes(body, 0.015 * height)} petits trous bouches", flush=True)
    squares = {}
    with tempfile.TemporaryDirectory() as work:
        for name, image, glb in [("", front_image(asset_id), ART / asset_id / "raw.glb")] + \
                                [(n, folder / f"{n}.png", folder / f"{n}.glb") for n in parts_cfg]:
            square = []
            _, alpha = rp.matte(image, work, square)
            squares[name] = square
            print(f"  {name or 'corps'} : silhouette du modele et de son image superposees a "
                  f"{100 * overlap(load(glb)[0], square, alpha):.1f} %", flush=True)
    square_b = squares[""]

    target_all, target_normals = surface(body, 600000, True)   # le corps d'avant les coupes
    tx, ty = pixels(target_all, square_b)
    size = body_images[0].size[0]
    # rangement des textures : le corps a gauche, les morceaux en colonne a droite
    loaded = {n: load(folder / f"{n}.glb") for n in parts_cfg}
    column = max(images[0].size[0] for _, images, _ in loaded.values())
    sheet = []
    for k, im in enumerate(body_images):
        fill = (128, 128, 255, 255) if k == 2 else (128, 128, 128, 255)
        sheet.append(Image.new(im.mode, (size + column, size), fill[:len(im.getbands())]))
        sheet[k].paste(im, (0, 0))
    body["uv"] = body["uv"] * np.array([size / (size + column), 1.0])
    pieces = []
    tiles = {"": [0.0, 0.0, size / (size + column), 1.0]}   # la place de chaque texture dans l'image : u0, v0, u1, v1
    cursor = [size, 0, 0]                               # x, y, hauteur de la rangee en cours
    for name, part in parts_cfg.items():
        mesh, images, _ = loaded[name]
        x0, y0, side = part["crop"]
        margin = 0.15 * side
        near = (tx > x0 - margin) & (tx < x0 + side + margin) & (ty > y0 - margin) & (ty < y0 + side + margin)
        s, rot, t, depth, gap = settle(mesh["p"], target_all[near], square_b, squares[name], part["crop"])
        print(f"{name} : echelle {s:.4f}, profondeur {depth:+.3f}, ecart median au corps {gap / height * 100 * asset.get('height_m', 1.75):.2f} cm", flush=True)
        if part.get("upright"):
            # la tete garde l'aplomb de son propre modele, a l'inclinaison pres que finalize_prop.py redressera ;
            # elle pivote autour de la base du cou, qui reste ou le calage l'a mise
            angle = math.radians(-asset.get("tilt", 0.0))
            straight = np.array([[1, 0, 0], [0, math.cos(angle), -math.sin(angle)], [0, math.sin(angle), math.cos(angle)]])
            x, y = pixels(s * mesh["p"] @ rot.T + t, square_b)
            close = np.zeros(len(x), dtype=bool)
            for (ax, ay), (bx, by) in zip(part["cut"][:-1], part["cut"][1:]):
                ux, uy = bx - ax, by - ay
                along = ((x - ax) * ux + (y - ay) * uy) / (ux * ux + uy * uy)
                if len(part["cut"]) > 2:                    # coupe en plusieurs segments : chacun sur sa longueur
                    along = np.clip(along, 0.0, 1.0)
                close |= np.hypot(x - ax - along * ux, y - ay - along * uy) < 6.0
            pivot = mesh["p"][close].mean(axis=0)
            t = (s * rot @ pivot + t) - s * straight @ pivot
            rot = straight
        mesh["p"] = s * mesh["p"] @ rot.T + t
        mesh["n"] = mesh["n"] @ rot.T
        mesh["t"][:, :3] = mesh["t"][:, :3] @ rot.T

        # coupe : un plan par segment de la ligne "cut". Chacun passe par l'oeil de la camera et par son segment,
        # puis bascule autour de lui ; le morceau est ce qui se trouve du cote de "keep" de tous les plans.
        mid = float(np.median(mesh["p"][:, 2]))
        at = lambda px: EYE + ray(px, square_b) * (DIST - mid)
        tilt = math.radians(part.get("tilt", 0.0))
        origins, normals = [], []
        for first, second in zip(part["cut"][:-1], part["cut"][1:]):
            a, b = at(first), at(second)
            along = (b - a) / np.linalg.norm(b - a)
            origin = (a + b) / 2
            sight = (origin - EYE) / np.linalg.norm(origin - EYE)
            normal = np.cross(along, sight)
            normal /= np.linalg.norm(normal)
            if (at(part["keep"]) - a) @ normal < 0:
                normal = -normal
            if tilt:                                        # positif : la coupe s'eloigne du morceau vers l'arriere
                normal = normal * math.cos(tilt) - sight * math.sin(tilt)
                normal /= np.linalg.norm(normal)
            origins.append(origin)
            normals.append(normal)
        origins, normals = np.array(origins), np.array(normals)

        def side(points):
            """Distance a la coupe, positive du cote du morceau, et normale du plan qui la donne."""
            each = np.einsum("pkc,kc->pk", points[:, None, :] - origins[None], normals)
            which = each.argmin(axis=1)
            return each[np.arange(len(points)), which], normals[which]
        lap, tuck = part.get("lap", 0.012) * height, part.get("tuck", 0.005) * height
        weld = part.get("weld", 0.0) * height
        if weld > 0:
            # soudure : sur cette hauteur au-dessus de la coupe, le morceau glisse peu a peu, le long de la coupe,
            # vers ce qui reste du corps, et sous la coupe il en suit la surface (un rien au-dessus). Sans cela une
            # capuche, un col, un poignet plus etroits ou plus larges que ceux du corps laissent une marche.
            d, dn = side(mesh["p"])
            stay = side(target_all)[0] < 0.25 * weld
            gap, index = cKDTree(target_all[stay]).query(mesh["p"])
            move = target_all[stay][index] + target_normals[stay][index] * (part.get("skin", 0.0015) * height) - mesh["p"]
            above = d > 0
            move[above] -= (move[above] * dn[above]).sum(axis=1, keepdims=True) * dn[above]
            u = np.clip((weld - d) / weld, 0.0, 1.0)
            w = u * u * (3.0 - 2.0 * u) * np.clip(2.0 - gap / (0.04 * height), 0.0, 1.0)
            # chaque sommet suit la moyenne de ses voisins : les plis et les epaisseurs du morceau (un col sous une
            # capuche) glissent ensemble au lieu de s'ecraser l'un sur l'autre a la surface du corps
            near = cKDTree(mesh["p"]).query(mesh["p"], k=min(48, len(mesh["p"])))[1]
            mesh["p"] += move[near].mean(axis=1) * w[:, None]

        mesh = compact(mesh, clamp(mesh, side, -lap, False))
        center = mesh["p"].mean(axis=0)
        radius = 1.25 * float(np.linalg.norm(mesh["p"] - center, axis=1).max())
        local = np.linalg.norm(body["p"] - center, axis=1) < radius      # hors de cette boule, le corps ne bouge pas
        dist = side(body["p"])[0]
        keep = clamp(body, side, 0.0, True, local)
        band = local & (dist > -lap) & (dist <= 1e-9)
        body["p"][band] -= body["n"][band] * (tuck * (1.0 + dist[band] / lap))[:, None]
        body = compact(body, keep)
        print(f"  coupe : {int((~keep).sum())} faces du corps retirees, {len(mesh['f'])} faces du morceau gardees", flush=True)

        w = images[0].size[0]
        if cursor[0] + w > size + column:                   # rangee suivante
            cursor = [size, cursor[1] + cursor[2], 0]
        if cursor[1] + w > size:
            sys.exit("les textures des morceaux ne tiennent pas a cote de celle du corps : reduire leur \"atlas\"")
        if part.get("rough"):                               # canal vert de la texture metal/rugosite
            bands = list(images[1].convert("RGB").split())
            floor = int(round(255 * float(part["rough"])))
            bands[1] = bands[1].point(lambda v: max(v, floor))
            images[1] = Image.merge("RGB", bands)
        for slot, im in enumerate(images):
            sheet[slot].paste(im.convert(sheet[slot].mode), (cursor[0], cursor[1]))
        mesh["uv"] = (mesh["uv"] * w + np.array([cursor[0], cursor[1]])) / np.array([size + column, size])
        tiles[name] = [cursor[0] / (size + column), cursor[1] / size, (cursor[0] + w) / (size + column), (cursor[1] + w) / size]
        cursor = [cursor[0] + w, cursor[1], max(cursor[2], w)]
        pieces.append(mesh)

    base = 0
    merged = {k: [] for k in ("p", "n", "t", "uv", "f")}
    for mesh in [body] + pieces:
        for k in ("p", "n", "t", "uv"):
            merged[k].append(mesh[k])
        merged["f"].append(mesh["f"] + base)
        base += len(mesh["p"])
    merged = {k: np.concatenate(v) for k, v in merged.items()}
    merged["n"] = merged["n"] / np.maximum(np.linalg.norm(merged["n"], axis=1, keepdims=True), 1e-9)
    save(out, merged, sheet, body_doc)
    # qui est ou dans la texture : tools/blender/skin_soldier.py y reconnait la tete et les mains (rigides), et
    # tools/soldier_pack.py y range la texture du jeu
    out.with_name(out.stem + "_tiles.json").write_text(json.dumps(tiles, indent=1), encoding="utf-8")
    print(f"{out} : {len(merged['f'])} faces, texture {sheet[0].size[0]} x {sheet[0].size[1]}", flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("id")
    ap.add_argument("--only", nargs="+", choices=STEPS, help="ne faire que ces etapes")
    ap.add_argument("--part", nargs="+", help="ne refaire que ces morceaux (l'assemblage les prend toujours tous)")
    ap.add_argument("--gpu", type=int, default=0, help="carte des images et du repeint (index CUDA)")
    ap.add_argument("--mesh-gpu", type=int, default=1, help="carte de pixal3d")
    ap.add_argument("--force", action="store_true", help="refaire ce qui est deja fait")
    args = ap.parse_args()

    assets = json.loads((ART / "assets.json").read_text(encoding="utf-8"))
    asset = assets.get(args.id) or sys.exit(f"{args.id} n'est pas dans art/assets.json")
    if not asset.get("parts"):
        sys.exit(f'{args.id} : pas de reglage "parts"')
    folder = ART / args.id / "parts"
    folder.mkdir(parents=True, exist_ok=True)
    seed = json.loads((ART / args.id / "pick.json").read_text(encoding="utf-8")).get("trellis_seed", 42)
    steps = args.only or STEPS
    for name, part in asset["parts"].items():
        if args.part and name not in args.part:
            continue
        image, raw, done = folder / f"{name}.png", folder / f"{name}_raw.glb", folder / f"{name}.glb"
        if "image" in steps and (args.force or not image.exists()):
            make_image(args.id, name, part, image, args.gpu)
        if "mesh" in steps and (args.force or not raw.exists()):
            make_mesh(image, part, raw, args.mesh_gpu, part.get("seed", seed))
        if "paint" in steps and (args.force or not done.exists()):
            paint(image, part, raw, done, args.gpu)
    if "join" in steps:
        join(args.id, asset, folder, folder / f"{args.id}.glb")


if __name__ == "__main__":
    main()
