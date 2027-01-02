"""Reporte les points des images sources sur la texture d'un modele TRELLIS.

    python tools/reproject.py <entree.glb> <sortie.glb> --view face.png[:az[:el]] [--view dos.png:180] ...
                              [--up 2] [--debug dossier]

TRELLIS ne copie pas l'image : il la decrit (DINOv3) puis repeint le modele d'apres cette description. Les
couleurs, les motifs et les visages s'y perdent. Ici on reprend les vrais points de l'image :

  1. le fond de chaque image est detoure (BiRefNet, par trellis-cli --bg-only) ;
  2. une camera est calee sur la silhouette (azimut, elevation, echelle, perspective) ; az "auto" cherche
     l'angle tout autour du modele, pour un objet photographie de trois quarts ;
  3. le modele est rendu depuis cette camera avec sa texture actuelle, puis ce rendu est aligne finement sur
     l'image (flot optique) : le modele n'a jamais exactement les proportions de la photographie ;
  4. chaque point de la texture visible depuis une camera prend la couleur de l'image, avec un poids qui
     tombe quand la surface fuit le regard ou approche d'un bord ; ce qu'aucune image ne voit garde la
     texture de TRELLIS, ramenee aux couleurs du reste.

Seule l'image de couleur du .glb change : maillage, depliage, relief et occlusion restent ceux d'origine, donc
un modele deja anime peut recevoir la nouvelle texture sans etre refait.

Angles comme dans trellis-cli : 0 face, 90 camera a droite de l'objet vu de face, 180 dos, 270 gauche.
image:pixal : le modele a ete tire de cette image meme par pixal3d, dont la camera est connue (elle vise le
centre du carre decoupe autour du sujet, champ de --fov degres) : rien n'est cale. A preferer pour l'image
source d'un modele pixal3d, et a prendre pour un morceau coupe par le bord de son image (un buste, une main),
ou le calage sur la silhouette se trompe.
"""
import argparse
import io
import json
import math
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

import cv2
import numpy as np
from PIL import Image
from scipy import ndimage, optimize
from scipy.spatial import cKDTree

TRELLIS_CLI = "C:/ai/bin/trellis/current/trellis-cli.exe"
TRELLIS_MODELS = "C:/ai/models/3d/TRELLIS.2"
SD_CLI = "C:/ai/bin/sd/cuda/current/sd-cli.exe"
ESRGAN = "C:/ai/models/upscale/RealESRGAN_x4plus.pth"
NAMES = {"front": 0.0, "right": 90.0, "back": 180.0, "left": 270.0}


# ---------------------------------------------------------------- fichier glb

def read_glb(path):
    data = open(path, "rb").read()
    size = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:20 + size])
    start = 20 + size
    binary = data[start + 8: start + 8 + struct.unpack_from("<I", data, start)[0]]
    parts = [binary[v.get("byteOffset", 0): v.get("byteOffset", 0) + v["byteLength"]] for v in doc["bufferViews"]]
    return doc, parts


def write_glb(path, doc, parts):
    offset = 0
    chunks = []
    for view, part in zip(doc["bufferViews"], parts):
        view["byteOffset"] = offset
        view["byteLength"] = len(part)
        pad = (-len(part)) % 4
        chunks.append(part + b"\0" * pad)
        offset += len(part) + pad
    binary = b"".join(chunks)
    doc["buffers"] = [{"byteLength": len(binary)}]
    text = json.dumps(doc, separators=(",", ":")).encode("utf-8")
    text += b" " * ((-len(text)) % 4)
    total = 12 + 8 + len(text) + 8 + len(binary)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(text), 0x4E4F534A) + text)
        f.write(struct.pack("<II", len(binary), 0x004E4942) + binary)


def accessor(doc, parts, index):
    acc = doc["accessors"][index]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    kind = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}[acc["componentType"]]
    view = doc["bufferViews"][acc["bufferView"]]
    if view.get("byteStride"):
        sys.exit("tampon entrelace : non gere")
    raw = np.frombuffer(parts[acc["bufferView"]], dtype=kind, count=acc["count"] * width, offset=acc.get("byteOffset", 0))
    return raw.reshape(acc["count"], width) if width > 1 else raw


def load_mesh(doc, parts):
    """Tous les maillages du fichier reunis, dans le repere du monde ; un seul materiau attendu."""
    points, normals, coords, faces = [], [], [], []
    base = 0

    def visit(index, matrix):
        nonlocal base
        node = doc["nodes"][index]
        local = np.eye(4)
        if "matrix" in node:
            local = np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T
        else:
            t = node.get("translation", [0, 0, 0])
            x, y, z, w = node.get("rotation", [0, 0, 0, 1])
            s = node.get("scale", [1, 1, 1])
            rot = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
            local[:3, :3] = rot * np.array(s)
            local[:3, 3] = t
        world = matrix @ local
        if "mesh" in node:
            for prim in doc["meshes"][node["mesh"]]["primitives"]:
                attrs = prim["attributes"]
                if "TEXCOORD_0" not in attrs:
                    continue
                p = accessor(doc, parts, attrs["POSITION"]).astype(np.float64)
                p = p @ world[:3, :3].T + world[:3, 3]
                n = accessor(doc, parts, attrs["NORMAL"]).astype(np.float64) @ np.linalg.inv(world[:3, :3])
                points.append(p)
                normals.append(n)
                coords.append(accessor(doc, parts, attrs["TEXCOORD_0"]).astype(np.float64))
                faces.append(accessor(doc, parts, prim["indices"]).astype(np.int64).reshape(-1, 3) + base)
                base += len(p)
        for child in node.get("children", []):
            visit(child, world)

    for root in doc["scenes"][doc.get("scene", 0)]["nodes"]:
        visit(root, np.eye(4))
    n = np.concatenate(normals)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    return np.concatenate(points), n, np.concatenate(coords), np.concatenate(faces)


def base_image(doc):
    """Numero de bufferView de l'image de couleur."""
    texture = doc["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]["index"]
    image = doc["images"][doc["textures"][texture]["source"]]
    if image.get("mimeType") not in ("image/png", "image/jpeg"):
        sys.exit("texture de couleur ni PNG ni JPEG : regenerer avec --webp off")
    return image["bufferView"], image


# ---------------------------------------------------------------- detourage

def matte(path, work, square=None):
    """Image RVB et cache du sujet (0..1), dans les points de l'image. `square` (une liste) recoit le carre que
    trellis-cli decoupe autour du sujet : x, y, cote."""
    rgb = np.array(Image.open(path).convert("RGB"))
    out = Path(work) / (Path(path).stem + "_m.glb")
    cut = out.with_name(out.stem + "_cutout.png")
    run = subprocess.run([TRELLIS_CLI, str(path), str(out), "--models", TRELLIS_MODELS, "--gpu", "-1", "--bg-only", "--dump-bg"],
                         capture_output=True, text=True, errors="replace")
    if not cut.exists():
        sys.exit("detourage en echec :\n" + run.stdout[-800:] + run.stderr[-800:])
    crop = np.array(Image.open(cut).convert("RGBA"))
    # le detourage est recadre autour du sujet, a la meme echelle, et peut deborder de l'image : on retrouve
    # sa place avec le carre le plus plein du sujet (ses points opaques seuls : le fond y est noir)
    h, w = crop.shape[:2]
    half = min(128, h // 4)
    full = cv2.boxFilter((crop[..., 3] > 250).astype(np.float32), -1, (2 * half, 2 * half))
    full[:half], full[-half:], full[:, :half], full[:, -half:] = 0, 0, 0, 0
    cy, cx = np.unravel_index(int(full.argmax()), full.shape)
    patch = crop[cy - half:cy + half, cx - half:cx + half]
    opaque = np.repeat((patch[..., 3:] > 250).astype(np.uint8), 3, axis=2)
    score = cv2.matchTemplate(rgb, patch[..., :3], cv2.TM_SQDIFF, mask=opaque)
    _, _, (mx, my), _ = cv2.minMaxLoc(score)
    error = math.sqrt(score[my, mx] / max(int(opaque.sum()), 1))
    if error > 6.0:
        sys.exit(f"detourage : place introuvable dans {path} (ecart moyen {error:.1f})")
    ox, oy = mx - (cx - half), my - (cy - half)
    alpha = np.zeros(rgb.shape[:2], dtype=np.float32)
    x0, y0 = max(ox, 0), max(oy, 0)
    x1, y1 = min(ox + w, rgb.shape[1]), min(oy + h, rgb.shape[0])
    alpha[y0:y1, x0:x1] = crop[y0 - oy:y1 - oy, x0 - ox:x1 - ox, 3] / 255.0
    if square is not None:
        square[:] = [int(ox), int(oy), int(w)]
    return rgb, alpha


# ---------------------------------------------------------------- camera

def basis(az, el, roll):
    a, e, r = math.radians(az), math.radians(el), math.radians(roll)
    d = np.array([math.sin(a) * math.cos(e), math.sin(e), math.cos(a) * math.cos(e)])     # vers la camera
    right = np.array([math.cos(a), 0.0, -math.sin(a)])
    up = np.cross(d, right)
    c, s = math.cos(r), math.sin(r)
    return right * c + up * s, up * c - right * s, d


def project(points, cam):
    """cam = (az, el, roll, echelle, cx, cy, k[, centre x, y, z]) -> x, y en points d'image et profondeur (croit en
    s'eloignant, comptee depuis le centre)."""
    right, up, d = basis(cam[0], cam[1], cam[2])
    if len(cam) > 7:
        points = points - np.asarray(cam[7:10])
    depth = -(points @ d)
    persp = 1.0 + cam[6] * depth
    return cam[4] + cam[3] * (points @ right) / persp, cam[5] - cam[3] * (points @ up) / persp, depth


def silhouette(points, faces, cam, size, scale, exact=False):
    """Cache du modele vu de la camera. Les triangles donnes ensemble a fillPoly s'evident la ou ils se recouvrent
    en nombre pair : assez pour caler une camera, et rapide ; `exact` les remplit un par un, pour une mesure."""
    x, y, _ = project(points, cam)
    tri = np.stack([x[faces] * scale, y[faces] * scale], axis=-1)
    mask = np.zeros((size, size), dtype=np.uint8)
    if exact:
        for one in np.round(tri * 16).astype(np.int32):
            cv2.fillConvexPoly(mask, one, 255, shift=4)
    else:
        cv2.fillPoly(mask, np.round(tri * 16).astype(np.int32), 255, shift=4)
    return mask


def fit_camera(points, faces, alpha, az, el, label):
    """Cale la camera sur la silhouette du cache. az None : cherche tout autour."""
    size = 256
    scale = size / alpha.shape[0]
    target = cv2.resize(alpha, (size, size), interpolation=cv2.INTER_AREA)
    soft = cv2.GaussianBlur(target, (0, 0), 2.0)
    ys, xs = np.nonzero(alpha > 0.5)
    box = (xs.min(), xs.max(), ys.min(), ys.max())

    def start(a, e):
        right, up, _ = basis(a, e, 0.0)
        u, v = points @ right, points @ up
        s = min((box[1] - box[0]) / (u.max() - u.min()), (box[3] - box[2]) / (v.max() - v.min()))
        cx = (box[0] + box[1]) / 2 - s * (u.max() + u.min()) / 2
        cy = (box[2] + box[3]) / 2 + s * (v.max() + v.min()) / 2
        return np.array([a, e, 0.0, s, cx, cy, 0.0])

    def cost(cam):
        mask = silhouette(points, faces, cam, size, scale).astype(np.float32) / 255.0
        mask = cv2.GaussianBlur(mask, (0, 0), 2.0)
        return float(((mask - soft) ** 2).sum() / (np.maximum(mask, soft) ** 2).sum())

    if az is None:
        tries = [start(a, e) for e in (0.0, 15.0, 30.0, 45.0) for a in range(0, 360, 15)]
    else:
        tries = [start(az, el)]
    tries.sort(key=cost)
    best = None
    unit = np.array([5.0, 5.0, 2.0, 0.03 * tries[0][3], 6.0, 6.0, 0.15])
    for first in tries[:4]:
        simplex = np.vstack([np.zeros(7), np.eye(7)])        # un pas par reglage, a l'echelle de "unit"
        found = optimize.minimize(lambda p: cost(first + p * unit), np.zeros(7), method="Nelder-Mead",
                                  options={"xatol": 0.02, "fatol": 1e-6, "maxiter": 900, "initial_simplex": simplex})
        found = optimize.minimize(lambda p: cost(first + p * unit), found.x, method="Nelder-Mead",
                                  options={"xatol": 0.01, "fatol": 1e-7, "maxiter": 600, "initial_simplex": found.x + 0.3 * simplex})
        if best is None or found.fun < best[0]:
            best = (found.fun, first + found.x * unit)
    cam = best[1]
    mask = silhouette(points, faces, cam, size, scale) > 127
    inter = (mask & (target > 0.5)).sum() / max((mask | (target > 0.5)).sum(), 1)
    print(f"  camera {label} : azimut {cam[0] % 360:.1f}, elevation {cam[1]:.1f}, roulis {cam[2]:.1f}, "
          f"perspective {cam[6]:.3f}, silhouettes superposees a {inter * 100:.1f} %", flush=True)
    return cam, inter


def pixal_camera(square, fov):
    """La camera de pixal3d pour l'image dont le modele est tire : elle vise le centre du carre decoupe autour du
    sujet (x, y, cote), dont les bords sont ceux de son champ, a la distance 0,5 / tan(champ / 2) du centre du
    modele, qui tient dans un cube de cote 1."""
    x, y, side = square
    return np.array([0.0, 0.0, 0.0, float(side), x + side / 2.0, y + side / 2.0, 2.0 * math.tan(math.radians(fov) / 2.0)])


def preview_camera(points, az, el, zoom, aim, size):
    """La camera de tools/blender/preview.py (objectif de 60 mm, modele cadre en entier, --zoom et --aim) pour une
    image carree de "size" points : un rendu fait par lui se replace sans rien caler."""
    lo, hi = points.min(axis=0), points.max(axis=0)
    center = (lo + hi) / 2
    center[1] = lo[1] + (hi[1] - lo[1]) * aim                 # la verticale est Y dans un .glb
    dist = np.linalg.norm(hi - lo) / 2 / zoom / 0.3 * 1.08
    return np.array([az, el, 0.0, size / 2 / 0.3 / dist, size / 2, size / 2, 1.0 / dist, *center])


# ---------------------------------------------------------------- rendu

def raster_ids(tri, size, order=None):
    """Numero de face par point (-1 = vide) : triangles remplis dans l'ordre donne (le dernier gagne)."""
    ids = np.zeros((size[1], size[0], 3), dtype=np.uint8)
    pts = np.round(tri * 16).astype(np.int32)
    for f in (range(len(tri)) if order is None else order):
        c = int(f) + 1
        cv2.fillConvexPoly(ids, pts[f], (c & 255, (c >> 8) & 255, (c >> 16) & 255), shift=4)
    ids = ids.astype(np.int64)
    return ids[..., 0] + (ids[..., 1] << 8) + (ids[..., 2] << 16) - 1


def barycentric(tri, ids, ys, xs):
    """Poids des trois sommets pour les points (xs, ys) couverts par les faces ids[ys, xs]."""
    t = tri[ids[ys, xs]]
    a, b, c = t[:, 0], t[:, 1], t[:, 2]
    px, py = xs + 0.5, ys + 0.5
    den = (b[:, 1] - c[:, 1]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 1] - c[:, 1])
    den = np.where(np.abs(den) < 1e-12, 1e-12, den)
    w0 = ((b[:, 1] - c[:, 1]) * (px - c[:, 0]) + (c[:, 0] - b[:, 0]) * (py - c[:, 1])) / den
    w1 = ((c[:, 1] - a[:, 1]) * (px - c[:, 0]) + (a[:, 0] - c[:, 0]) * (py - c[:, 1])) / den
    w = np.clip(np.stack([w0, w1, 1 - w0 - w1], axis=1), 0, 1)
    return w / w.sum(axis=1, keepdims=True)


def render(points, normals, coords, faces, cam, size, texture):
    """Rendu du modele depuis la camera : couleur de sa texture, profondeur, cache."""
    x, y, depth = project(points, cam)
    _, _, d = basis(cam[0], cam[1], cam[2])
    tri = np.stack([x[faces], y[faces]], axis=-1)
    zf = depth[faces].mean(axis=1)
    e1, e2 = tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]
    front = (e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) < 0          # y d'image vers le bas : face vue = sens horaire
    order = np.argsort(-zf)
    order = order[front[order]]
    ids = raster_ids(tri, size, order)
    ys, xs = np.nonzero(ids >= 0)
    w = barycentric(tri, ids, ys, xs)
    f = faces[ids[ys, xs]]
    zbuf = np.full((size[1], size[0]), np.inf, dtype=np.float32)
    zbuf[ys, xs] = (depth[f] * w).sum(axis=1)
    uv = (coords[f] * w[..., None]).sum(axis=1)
    th, tw = texture.shape[:2]
    color = np.zeros((size[1], size[0], 3), dtype=np.uint8)
    color[ys, xs] = texture[np.clip((uv[:, 1] * th).astype(int), 0, th - 1), np.clip((uv[:, 0] * tw).astype(int), 0, tw - 1)]
    facing = np.zeros((size[1], size[0]), dtype=np.float32)
    facing[ys, xs] = ((normals[f] * w[..., None]).sum(axis=1) @ d)
    return color, zbuf, ids >= 0, facing


def align(color, mask, rgb, alpha, detail):
    """Flot du rendu vers l'image : le point p du rendu correspond au point p + flot(p) de l'image."""
    h, w = mask.shape
    grey = np.full((h, w, 3), 128, dtype=np.float32)
    a = mask[..., None].astype(np.float32)
    left = color.astype(np.float32) * a + grey * (1 - a)
    right = rgb.astype(np.float32) * alpha[..., None] + grey * (1 - alpha[..., None])

    def prepare(img, m):
        lab = cv2.cvtColor(np.clip(img, 0, 255).astype(np.uint8), cv2.COLOR_RGB2LAB)[..., 0]
        lab = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8)).apply(lab)
        # la silhouette compte autant que le dessin : fond clair uni, sujet tel quel
        return np.where(m > 0.5, (lab.astype(np.float32) * 0.75).astype(np.uint8), 255).astype(np.uint8)

    # 1. silhouettes : deux passes de flot sur les caches adoucis (grands ecarts de proportions)
    flow = np.zeros((h, w, 2), dtype=np.float32)
    grid = np.stack(np.meshgrid(np.arange(w, dtype=np.float32), np.arange(h, dtype=np.float32)), axis=-1)
    dis = cv2.DISOpticalFlow_create(cv2.DISOPTICAL_FLOW_PRESET_MEDIUM)
    dis.setFinestScale(1)
    dis.setVariationalRefinementAlpha(40.0)
    dis.setVariationalRefinementIterations(8)
    for sigma in (w / 40.0, w / 120.0):
        src = cv2.GaussianBlur(mask.astype(np.float32) * 255, (0, 0), sigma).astype(np.uint8)
        dst = cv2.GaussianBlur(alpha * 255, (0, 0), sigma)
        warped = cv2.remap(dst, grid + flow, None, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE).astype(np.uint8)
        step = dis.calc(src, warped, None)
        step = cv2.GaussianBlur(step, (0, 0), sigma)
        flow += step
    if not detail:
        return flow
    # 2. dessin : flot sur la luminance, lisse pour ne pas dechirer les motifs
    a8, b8 = prepare(left, mask), prepare(right, alpha)
    for sigma in (w / 64.0, w / 128.0):
        warped = cv2.remap(b8, grid + flow, None, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
        step = dis.calc(a8, warped, None)
        step = cv2.GaussianBlur(step, (0, 0), sigma)
        flow += step
    return flow


# ---------------------------------------------------------------- texture

def texels(points, normals, coords, faces, size):
    """Pour chaque point de la texture couvert par une face : sa place dans l'espace et sa normale."""
    tri = coords[faces] * np.array([size, size], dtype=np.float64)
    ids = raster_ids(tri, (size, size))
    ys, xs = np.nonzero(ids >= 0)
    w = barycentric(tri, ids, ys, xs)
    f = faces[ids[ys, xs]]
    p = (points[f] * w[..., None]).sum(axis=1)
    n = (normals[f] * w[..., None]).sum(axis=1)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    return ys, xs, p, n


def sample(img, x, y, mode=cv2.INTER_LINEAR):
    count, cols = len(x), 4096                      # cv2.remap refuse plus de 32 767 points de cote : on range en lignes
    rows = -(-count // cols)
    mx = np.zeros(rows * cols, dtype=np.float32)
    my = np.zeros(rows * cols, dtype=np.float32)
    mx[:count], my[:count] = x, y
    out = cv2.remap(img, mx.reshape(rows, cols), my.reshape(rows, cols), mode, borderMode=cv2.BORDER_REPLICATE)
    return out.reshape(rows * cols, -1)[:count] if out.ndim == 3 else out.reshape(rows * cols)[:count]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--view", action="append", required=True,
                    help="image[:azimut[:elevation]] ; azimut = nombre, nom ou auto. image:azimut:elevation:zoom:visee = "
                         "un rendu de tools/blender/preview.py (repeint ou non) : sa camera est connue, rien n'est cale")
    ap.add_argument("--equal", action="store_true",
                    help="toutes les vues se valent (rendus repeints) : en chaque point la mieux placee l'emporte, au lieu "
                         "de la premiere citee")
    ap.add_argument("--up", type=float, default=2.0, help="agrandissement de l'image avant le report (finesse du rendu d'alignement)")
    ap.add_argument("--esrgan", type=int, default=-1, metavar="GPU",
                    help="agrandit l'image avec RealESRGAN sur cette carte (index CUDA) au lieu d'une simple interpolation")
    ap.add_argument("--keep", type=float, default=0.03, help="poids de la texture d'origine face aux images")
    ap.add_argument("--flow", choices=("none", "silhouette", "detail"), default="silhouette",
                    help="alignement du rendu sur l'image : aucun, sur la silhouette (defaut), ou aussi sur le dessin "
                         "(a reserver a une texture d'origine deja proche de l'image : sinon il tord les visages)")
    ap.add_argument("--fill", action="store_true",
                    help="ce qu'aucune vue ne montre (aisselles, entrejambe : a reserver a un tour complet) prend la couleur "
                         "de la surface vue la plus proche, au lieu de garder la texture d'origine")
    ap.add_argument("--fov", type=float, default=49.13, help="champ de la camera de pixal3d (image:pixal), celui de trellis-cli")
    ap.add_argument("--debug", help="dossier ou ecrire les images de controle")
    ap.add_argument("--cameras", help="fichier .json ou ecrire les cameras calees (azimut, elevation, recouvrement)")
    ap.add_argument("--fit-only", action="store_true", help="cale les cameras et s'arrete (avec --cameras) : rien n'est ecrit dans dst")
    args = ap.parse_args()

    doc, parts = read_glb(args.src)
    points, normals, coords, faces = load_mesh(doc, parts)
    view_index, image_info = base_image(doc)
    texture = np.array(Image.open(io.BytesIO(parts[view_index])).convert("RGB"))
    size = texture.shape[0]
    extent = float(np.linalg.norm(points.max(axis=0) - points.min(axis=0)))
    print(f"{args.src} : {len(faces)} faces, texture {size}", flush=True)
    debug = Path(args.debug) if args.debug else None
    if debug:
        debug.mkdir(parents=True, exist_ok=True)

    fitted = []
    finest = 0.0
    if not args.fit_only:
        ys, xs, tp, tn = texels(points, normals, coords, faces, size)
        total = np.zeros((len(ys), 3), dtype=np.float64)
        weight = np.zeros(len(ys), dtype=np.float64)       # somme des poids : le partage entre les vues
        trust = np.zeros(len(ys), dtype=np.float64)        # confiance dans les images face a la texture d'origine
    with tempfile.TemporaryDirectory() as work:
        for number, spec in enumerate(args.view):
            # chemin Windows "C:/..." : le deux-points du lecteur n'est pas un separateur, on part de la fin
            path, rest = spec, []
            for cut in (4, 2, 1):
                pieces = spec.rsplit(":", cut)
                if len(pieces) == cut + 1 and Path(pieces[0]).is_file():
                    path, rest = pieces[0], pieces[1:]
                    break
            known = bool(rest) and rest[0] == "pixal"
            az = 0.0 if not rest or known else None if rest[0] == "auto" else NAMES[rest[0]] if rest[0] in NAMES else float(rest[0])
            el = float(rest[1]) if len(rest) > 1 else 0.0
            label = Path(path).stem
            square = []
            rgb, alpha = matte(path, work, square)
            if known:
                cam = pixal_camera(square, args.fov)
                mask = silhouette(points, faces, cam, alpha.shape[0], 1.0, exact=True) > 127
                inter = (mask & (alpha > 0.5)).sum() / max((mask | (alpha > 0.5)).sum(), 1)
                print(f"  camera {label} : celle de pixal3d, silhouettes superposees a {inter * 100:.1f} %", flush=True)
            elif len(rest) == 4:
                cam, inter = preview_camera(points, az, el, float(rest[2]), float(rest[3]), rgb.shape[0]), 1.0
            else:
                cam, inter = fit_camera(points, faces, alpha, az, el, label)
            fitted.append({"image": str(path), "azimuth": float(cam[0] % 360), "elevation": float(cam[1]), "roll": float(cam[2]),
                           "perspective": float(cam[6]), "overlap": float(inter)})
            if args.fit_only:
                continue
            if args.up != 1.0:
                big = (round(rgb.shape[1] * args.up), round(rgb.shape[0] * args.up))
                if args.esrgan >= 0:
                    # RealESRGAN (x4) redessine le grain que l'image n'a pas ; on revient ensuite a la taille voulue
                    sharp = Path(work) / f"{label}_x4.png"
                    run = subprocess.run([SD_CLI, "-M", "upscale", "--upscale-model", ESRGAN, "-i", str(path), "-o", str(sharp),
                                          "--backend", f"upscaler=cuda{args.esrgan}"], capture_output=True, text=True, errors="replace")
                    if not sharp.exists():
                        sys.exit("agrandissement en echec :\n" + run.stdout[-800:] + run.stderr[-800:])
                    rgb = cv2.resize(np.array(Image.open(sharp).convert("RGB")), big, interpolation=cv2.INTER_AREA)
                else:
                    rgb = cv2.resize(rgb, big, interpolation=cv2.INTER_LANCZOS4)
                alpha = cv2.resize(alpha, big, interpolation=cv2.INTER_LINEAR)
                cam = cam.copy()
                cam[3:6] *= args.up
            h, w = alpha.shape
            color, zbuf, mask, facing = render(points, normals, coords, faces, cam, (w, h), texture)
            flow = np.zeros((h, w, 2), dtype=np.float32) if args.flow == "none" else align(color, mask, rgb, alpha, args.flow == "detail")

            # confiance dans l'image : loin des bords du sujet et des sauts de profondeur du rendu
            z = np.where(mask, zbuf, zbuf[mask].max() + extent)
            jump = (ndimage.maximum_filter(z, 5) - ndimage.minimum_filter(z, 5)) > 0.02 * extent
            inner = cv2.distanceTransform((mask & ~jump).astype(np.uint8), cv2.DIST_L2, 3)
            inner = np.clip(inner / (w / 170.0), 0, 1)
            solid = cv2.erode((alpha > 0.9).astype(np.uint8), np.ones((3, 3), np.uint8), iterations=max(1, round(w / 700)))
            solid = cv2.GaussianBlur(solid.astype(np.float32), (0, 0), w / 1000.0)

            x, y, depth = project(tp, cam)
            _, _, d = basis(cam[0], cam[1], cam[2])
            inside = (x >= 0) & (x < w - 1) & (y >= 0) & (y < h - 1)
            xi, yi = np.clip(x, 0, w - 1), np.clip(y, 0, h - 1)
            near = ndimage.minimum_filter(zbuf, 3)[yi.astype(int), xi.astype(int)]
            seen = inside & (depth <= near + 0.012 * extent)
            face_on = np.clip((tn @ d - 0.15) / 0.55, 0, 1) ** 2
            fx = sample(flow[..., 0], xi, yi)
            fy = sample(flow[..., 1], xi, yi)
            qx, qy = xi + fx, yi + fy
            value = sample(rgb, qx, qy, cv2.INTER_CUBIC)
            wv = seen * face_on * sample(inner, xi, yi) * sample(solid, qx, qy)
            # un grand deplacement du flot dit que le modele et l'image ne concordent pas a cet endroit
            wv = wv * np.exp(-((fx ** 2 + fy ** 2) / (0.03 * w) ** 2))
            if number > 0 or args.equal:
                # les vues d'appoint (dos, profils generes apres coup, pose un peu differente) et les rendus repeints
                # (ou FLUX laisse parfois un fantome de la photographie) ne sont crus que la ou ils s'accordent en gros
                # avec la texture d'origine : un bras a la place du torse, des planches sous une bache, se voient a la
                # couleur
                grid = np.stack(np.meshgrid(np.arange(w, dtype=np.float32), np.arange(h, dtype=np.float32)), axis=-1)
                warped = cv2.remap(rgb, grid + flow, None, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
                both = mask & (cv2.remap(alpha, grid + flow, None, cv2.INTER_LINEAR) > 0.9)
                la = cv2.cvtColor(cv2.GaussianBlur(color, (0, 0), w / 90.0), cv2.COLOR_RGB2LAB).astype(np.float32)
                lb = cv2.cvtColor(cv2.GaussianBlur(warped, (0, 0), w / 90.0), cv2.COLOR_RGB2LAB).astype(np.float32)
                la = (la - la[both].mean(axis=0)) / np.maximum(la[both].std(axis=0), 1.0) * lb[both].std(axis=0) + lb[both].mean(axis=0)
                gap = np.sqrt((((la - lb) * np.array([0.5, 1.0, 1.0], dtype=np.float32)) ** 2).sum(axis=-1))
                wv = wv * np.exp(-(sample(gap, xi, yi) / 28.0) ** 2)
            # un gros plan s'arrete au bord de son image : il s'y efface en douceur
            wv = wv * np.clip(np.minimum.reduce([x, y, w - 1 - x, h - 1 - y]) / (0.07 * w), 0, 1)
            if args.equal:
                finest = finest or cam[3]                  # echelle de la premiere vue : la reference
                trust = np.maximum(trust, wv ** 2)
                wv = wv * math.sqrt(cam[3] / finest)       # a placement egal, une vue plus fine (un gros plan) passe devant
                wv = wv ** 6                               # la vue la mieux placee l'emporte, passage court de l'une a l'autre
            else:
                wv = wv ** 2                               # la meilleure vue l'emporte nettement : pas de double image
                wv = wv * (1.0 - np.clip(weight / 0.5, 0, 1))  # premiere citee, premiere servie : les suivantes comblent
                trust += wv
            total += value * wv[:, None]
            weight += wv
            print(f"  {label} : {100 * (wv > 0.05).mean():.0f} % de la texture", flush=True)
            if debug:
                warped = cv2.remap(rgb, (np.stack(np.meshgrid(np.arange(w, dtype=np.float32), np.arange(h, dtype=np.float32)), axis=-1) + flow),
                                   None, cv2.INTER_LINEAR)
                small = lambda im: cv2.resize(im, (768, 768), interpolation=cv2.INTER_AREA)
                shown = np.where(mask[..., None], color, 128).astype(np.uint8)
                cut = (rgb * alpha[..., None] + 128 * (1 - alpha[..., None])).astype(np.uint8)
                mixed = np.where(mask[..., None], warped, 128).astype(np.uint8)
                edge = cv2.Canny((mask * 255).astype(np.uint8), 50, 150) > 0
                over = cut.copy()
                over[cv2.dilate(edge.astype(np.uint8), np.ones((3, 3), np.uint8)) > 0] = (0, 255, 0)
                Image.fromarray(np.hstack([small(cut), small(over), small(shown), small(mixed)])).save(debug / f"vue{number}_{label}.jpg", quality=88)

    if args.cameras:
        Path(args.cameras).write_text(json.dumps(fitted, indent=1), encoding="utf-8")
    if args.fit_only:
        return
    original = texture[ys, xs].astype(np.float64)
    painted = total / np.maximum(weight, 1e-12)[:, None]
    sure = trust > 0.5
    if sure.sum() > 1000:
        # la texture d'origine est ramenee aux couleurs des images (moyenne et contraste de chaque canal, en Lab)
        lab = lambda rgb_: cv2.cvtColor(np.clip(rgb_, 0, 255).astype(np.uint8).reshape(-1, 1, 3), cv2.COLOR_RGB2LAB).reshape(-1, 3).astype(np.float64)
        new, old = lab(painted[sure]), lab(original[sure])
        all_old = lab(original)
        gain = np.clip(new.std(axis=0) / np.maximum(old.std(axis=0), 1e-3), 0.6, 1.6)
        fixed = (all_old - old.mean(axis=0)) * gain + new.mean(axis=0)
        original = cv2.cvtColor(np.clip(fixed, 0, 255).astype(np.uint8).reshape(-1, 1, 3), cv2.COLOR_LAB2RGB).reshape(-1, 3).astype(np.float64)
    hidden = trust < 0.3
    if args.fill and sure.sum() > 1000 and hidden.any():
        # les zones cachees : la moyenne des points vus alentour dans l'espace, d'autant plus large que le premier est
        # loin (un fondu, pas une mosaique). La texture d'origine de pixal3d y est quelconque (noir, bleu vif), et un
        # bras qui se leve la decouvre
        pick = np.nonzero(sure)[0][::200]
        tree, seen_color = cKDTree(tp[pick]), painted[pick]
        todo = np.nonzero(hidden)[0]
        for start in range(0, len(todo), 400000):
            part = todo[start:start + 400000]
            dist, index = tree.query(tp[part], k=32, workers=-1)
            w = np.exp(-(dist / (1.5 * dist[:, :1] + 0.004 * extent)) ** 2)
            original[part] = (seen_color[index] * w[..., None]).sum(axis=1) / w.sum(axis=1, keepdims=True)
        print(f"  zones cachees : {100 * hidden.mean():.1f} % de la texture prend la couleur de ses voisines", flush=True)
    result = (painted * trust[:, None] + args.keep * original) / (trust + args.keep)[:, None]

    out = np.zeros_like(texture)
    out[ys, xs] = np.clip(result, 0, 255).astype(np.uint8)
    covered = np.zeros(texture.shape[:2], dtype=bool)
    covered[ys, xs] = True
    _, (iy, ix) = ndimage.distance_transform_edt(~covered, return_indices=True)
    out = out[iy, ix]                                      # marge autour des ilots : le point couvert le plus proche
    buffer = io.BytesIO()
    Image.fromarray(out).save(buffer, format="PNG")
    parts[view_index] = buffer.getvalue()
    image_info["mimeType"] = "image/png"
    write_glb(args.dst, doc, parts)
    print(f"{args.dst} : {100 * (trust > 0.05).mean():.0f} % de la texture vient des images", flush=True)
    if debug:
        share = np.zeros(texture.shape[:2], dtype=np.uint8)
        share[ys, xs] = np.clip(trust / (trust + args.keep) * 255, 0, 255).astype(np.uint8)
        Image.fromarray(cv2.resize(share, (1024, 1024), interpolation=cv2.INTER_AREA)).save(debug / "part_images.png")
        Image.fromarray(cv2.resize(out, (1024, 1024), interpolation=cv2.INTER_AREA)).save(debug / "texture.jpg", quality=88)


if __name__ == "__main__":
    main()
