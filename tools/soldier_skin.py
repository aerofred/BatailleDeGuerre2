"""Tenues de couleur d'un soldat : la texture de couleur de chaque tenue, tiree de celle de la tenue standard.

    python tools/soldier_skin.py <niveau> [--skins urban forest arctic night black] [--preview] [--debug]
                                 [--color 4096 2048] [--no-front]

Les planches des tenues (BattleOfDuty/assets/originals/Soldier <Tenue> <Niveau> v3.png) sont des retouches des
planches standard : memes silhouettes au point pres, autres couleurs et autres motifs de camouflage. On ne refait
pas un repeint par tenue. Pour chaque point de la texture du jeu (sa place dans l'espace est connue, donc sa place
dans l'image de face par la camera de pixal3d, et dans l'image de dos par une camera calee sur la silhouette) :

  1. ses voisins sont cherches dans la planche STANDARD, en place et en couleur a la fois (arbre k-d sur x, y et
     la couleur Lab adoucie) : ce sont des points de la meme matiere au meme endroit de la silhouette (le gilet, le
     pantalon, le casque : un soldat porte les memes matieres devant et derriere). Le devant du modele interroge la
     vue de face, son dos la vue de dos ;
  2. ces memes points, dans la planche de la TENUE, donnent la palette de la matiere dans cette tenue. Le point
     garde son rang de clarte : le plus clair de ses voisins standard devient le plus clair de la palette de la
     tenue, et sa teinte est celle de la palette a cette clarte. Le grain et l'ombrage de la texture restent, un
     gilet beige devient noir la ou le camouflage beige devient gris ;
  3. la ou le corps se superpose a l'image de face (un modele pixal3d), les vrais points de la planche de la tenue
     sont reportes, comme pour la tenue standard (tools/reproject.py image:pixal) : le devant porte le vrai motif.

Sortie : art/soldier_<niveau>/skins/<tenue>.png, a la taille et dans le rangement de la texture du jeu
(tools/soldier_pack.py la copie a cote du .glb). --preview ecrit aussi art/.../skins/<tenue>.glb (le modele
complet avec cette texture, pour tools/blender/preview.py).

Limite connue : derriere et sur les cotes, le motif du camouflage reste celui de la tenue standard, recolore
(les planches des tenues ont d'autres motifs : gros aplats de la foret, branches de l'arctique).
"""
import argparse
import sys
import tempfile
import time
from pathlib import Path

import cv2
import numpy as np
from PIL import Image
from scipy import ndimage
from scipy.spatial import cKDTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
import reproject as rp  # noqa: E402
import soldier_pack as pack  # noqa: E402
import parts as pt  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "art"
ORIGINALS = Path("C:/Worldspaces/BattleOfDuty/assets/originals")
PLANCHE = {"assault": "Standard", "light": "Light", "heavy": "Heavy"}
SKINS = {"urban": "Urban", "forest": "Forest", "arctic": "Arctic", "night": "Night", "black": "Black"}
GREY = 206                                  # le fond des vues sources
SIDE = 1536                                 # cote des vues decoupees dans la planche (celle de photo_front.png)
NEIGHBOURS = 48
SPACE, LIGHT, HUE = 26.0, 6.0, 3.0          # ce qui pese autant : 26 points d'image, 6 de clarte, 3 de teinte (Lab)


def lab(rgb):
    return cv2.cvtColor(np.ascontiguousarray(rgb, dtype=np.float32) / 255.0, cv2.COLOR_RGB2LAB)


def rgb_of(values):
    out = cv2.cvtColor(np.ascontiguousarray(values, dtype=np.float32).reshape(-1, 1, 3), cv2.COLOR_LAB2RGB).reshape(-1, 3)
    return np.clip(out * 255.0, 0, 255)


def planche(level, skin=None):
    """La planche (trois vues : face, profil, dos) sur le fond gris des vues, avec de la marge, et son cache."""
    name = f"Soldier {SKINS[skin]} {PLANCHE[level]} v3.png" if skin else f"Soldier {PLANCHE[level]} v3.png"
    image = np.array(Image.open(ORIGINALS / name).convert("RGBA")).astype(np.float32)
    h, w = image.shape[:2]
    canvas = np.full((h + 2 * SIDE, w + 2 * SIDE, 3), GREY, dtype=np.float32)
    alpha = np.zeros(canvas.shape[:2], dtype=np.float32)
    a = image[..., 3:] / 255.0
    canvas[SIDE:SIDE + h, SIDE:SIDE + w] = image[..., :3] * a + GREY * (1 - a)
    alpha[SIDE:SIDE + h, SIDE:SIDE + w] = a[..., 0]
    return canvas, alpha


def origin_of(view_path, canvas):
    """Ou la vue (art/<id>/vue_*.png ou photo_front.png) a ete decoupee dans la planche : coin du carre de SIDE
    points, dans l'image a marge rendue par planche()."""
    view = np.array(Image.open(view_path).convert("L").resize((SIDE, SIDE), Image.LANCZOS))
    grey = cv2.cvtColor(np.clip(canvas, 0, 255).astype(np.uint8), cv2.COLOR_RGB2GRAY)
    lo, hi = SIDE // 4, 3 * SIDE // 4
    score = cv2.matchTemplate(grey, view[lo:hi, lo:hi], cv2.TM_CCOEFF_NORMED)
    _, best, _, (x, y) = cv2.minMaxLoc(score)
    if best < 0.9:
        sys.exit(f"{view_path} : place introuvable dans la planche (score {best:.2f})")
    return x - lo, y - lo


def texel_table(points, normals, uv, faces, size):
    """Pour chaque point de la texture (largeur, hauteur) couvert par une face : place dans l'espace et normale."""
    tri = uv[faces] * np.array(size, dtype=np.float64)
    ids = rp.raster_ids(tri, size)
    ys, xs = np.nonzero(ids >= 0)
    w = rp.barycentric(tri, ids, ys, xs)
    f = faces[ids[ys, xs]]
    p = (points[f] * w[..., None]).sum(axis=1)
    n = (normals[f] * w[..., None]).sum(axis=1)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    return ys, xs, p, n


def soft(values, covered, sigma):
    """Flou qui ne melange pas les points couverts avec le vide qui les entoure."""
    weight = cv2.GaussianBlur(covered.astype(np.float32), (0, 0), sigma)
    out = cv2.GaussianBlur(values * covered[..., None].astype(np.float32), (0, 0), sigma)
    return out / np.maximum(weight, 1e-4)[..., None]


class Pair:
    """Une vue de la planche standard et la meme vue dans chaque tenue : ce qui relie les couleurs de l'une aux autres."""

    def __init__(self, std, alpha, skins, stride=3):
        solid = cv2.erode((alpha > 0.9).astype(np.uint8), np.ones((5, 5), np.uint8)) > 0
        for _, other in skins.values():
            solid &= cv2.erode((other > 0.9).astype(np.uint8), np.ones((5, 5), np.uint8)) > 0
        grid = np.zeros_like(solid)
        grid[::stride, ::stride] = True
        ys, xs = np.nonzero(solid & grid)
        color = lab(std)
        smooth = soft(color, solid, 4.0)
        self.light = color[ys, xs, 0]                                     # clarte standard de chaque point retenu
        self.tree = cKDTree(np.column_stack([xs / SPACE, ys / SPACE, smooth[ys, xs, 0] / LIGHT,
                                             smooth[ys, xs, 1] / HUE, smooth[ys, xs, 2] / HUE]))
        self.skins = {name: lab(image)[ys, xs] for name, (image, _) in skins.items()}

    def neighbours(self, x, y, colour):
        query = np.column_stack([x / SPACE, y / SPACE, colour[:, 0] / LIGHT, colour[:, 1] / HUE, colour[:, 2] / HUE])
        return self.tree.query(query, k=NEIGHBOURS, workers=-1)[1]

    def transfer(self, index, light, skin):
        """La couleur (Lab) dans la tenue des points de clarte `light`, dont `index` donne les voisins standard."""
        rows = np.arange(len(index))
        std = np.sort(self.light[index], axis=1)
        # rang de clarte parmi les voisins, avec sa fraction : 0 = le plus sombre, NEIGHBOURS - 1 = le plus clair
        above = (light[:, None] > std).sum(axis=1)
        low = np.clip(above - 1, 0, NEIGHBOURS - 2)
        a, b = std[rows, low], std[rows, low + 1]
        rank = np.clip(low + (light - a) / np.maximum(b - a, 0.5), 0.0, NEIGHBOURS - 1.0)
        target = self.skins[skin][index]                                  # voisins, dans la tenue
        order = np.argsort(target[..., 0], axis=1)
        target = target[rows[:, None], order]
        k = np.clip(np.floor(rank).astype(int), 0, NEIGHBOURS - 2)
        t = (rank - k).astype(np.float32)
        out = np.empty((len(index), 3), dtype=np.float32)
        out[:, 0] = target[rows, k, 0] * (1 - t) + target[rows, k + 1, 0] * t
        # au-dela de la palette (un pli plus sombre que tout ce que la planche montre) : on prolonge, a l'echelle
        # du contraste de la tenue
        spread = lambda v: v[:, 3 * NEIGHBOURS // 4] - v[:, NEIGHBOURS // 4]
        gain = np.clip(spread(target[..., 0]) / np.maximum(spread(std), 1.0), 0.3, 1.5)
        out[:, 0] += gain * (np.minimum(light - std[:, 0], 0) + np.maximum(light - std[:, -1], 0))
        # teinte : celle de la palette autour de cette clarte
        half = NEIGHBOURS // 8
        total = np.concatenate([np.zeros((len(index), 1, 2), np.float32), np.cumsum(target[..., 1:], axis=1)], axis=1)
        first = np.clip(k - half, 0, NEIGHBOURS - 1)
        last = np.clip(k + half + 1, 1, NEIGHBOURS)
        out[:, 1:] = (total[rows, last] - total[rows, first]) / (last - first)[:, None]
        return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("level", choices=list(PLANCHE))
    ap.add_argument("--skins", nargs="+", default=list(SKINS), choices=list(SKINS))
    ap.add_argument("--color", type=int, nargs=2, default=[4096, 2048], metavar=("LARGEUR", "HAUTEUR"))
    ap.add_argument("--preview", action="store_true", help="ecrit aussi un .glb par tenue, pour un rendu de controle")
    ap.add_argument("--no-front", action="store_true", help="ne reporte pas la planche de face : tout vient des palettes")
    ap.add_argument("--debug", action="store_true", help="garde les images de controle dans skins/controle")
    args = ap.parse_args()

    start = time.time()
    asset_id = "soldier_" + args.level
    folder = ART / asset_id / "skins"
    folder.mkdir(parents=True, exist_ok=True)
    size = tuple(args.color)
    images, tiles, _, source = pack.source_images(asset_id)
    remap, rects = pack.game_layout(tiles, size)
    texture = np.array(pack.resample(images[0].convert("RGB"), rects, size))
    mesh, _, model_doc = pt.load(source)
    points, normals, faces = mesh["p"], mesh["n"], mesh["f"]
    uv = mesh["uv"].copy()
    uv[:, 0] = remap(uv[:, 0])
    body_edge = float(remap(np.array([tiles[""][2]]))[0])               # au-dela : les morceaux greffes
    extent = float(np.linalg.norm(points.max(axis=0) - points.min(axis=0)))
    ys, xs, tp, tn = texel_table(points, normals, uv, faces, size)
    covered = np.zeros(texture.shape[:2], dtype=bool)
    covered[ys, xs] = True
    print(f"{source.name} : {len(faces)} faces, {len(ys)} points de texture ({time.time() - start:.0f} s)", flush=True)

    # les vues : decoupees dans les planches au meme endroit que les vues sources
    std_canvas, std_alpha = planche(args.level)
    canvases = {skin: planche(args.level, skin) for skin in args.skins}
    cut = lambda canvas, o: canvas[o[1]:o[1] + SIDE, o[0]:o[0] + SIDE]
    origins = {"front": origin_of(ART / asset_id / "photo_front.png", std_canvas),
               "back": origin_of(ART / asset_id / "vue_back.png", std_canvas)}
    views = {}
    for name, o in origins.items():
        views[name] = (cut(std_canvas, o), cut(std_alpha, o), {s: (cut(c, o), cut(a, o)) for s, (c, a) in canvases.items()})
    print(f"vues decoupees : face {origins['front']}, dos {origins['back']}", flush=True)

    # cameras : celle de pixal3d pour la face (rien n'est cale), calee sur la silhouette pour le dos
    with tempfile.TemporaryDirectory() as work:
        square = []
        rp.matte(ART / asset_id / "vue_front.png", work, square)
    k = SIDE / Image.open(ART / asset_id / "vue_front.png").size[0]
    cams = {"front": rp.pixal_camera([v * k for v in square], 49.13)}
    cams["back"], overlap = rp.fit_camera(points, faces, views["back"][1], 180.0, 0.0, "dos")
    where = {}
    direct = None
    for name, cam in cams.items():
        std, alpha, _ = views[name]
        color, zbuf, mask, _ = rp.render(points, normals, uv, faces, cam, (SIDE, SIDE), texture)
        flow = np.zeros((SIDE, SIDE, 2), np.float32) if name == "front" else rp.align(color, mask, np.clip(std, 0, 255).astype(np.uint8), alpha, False)
        x, y, depth = rp.project(tp, cam)
        _, _, d = rp.basis(cam[0], cam[1], cam[2])
        inside = (x >= 0) & (x < SIDE - 1) & (y >= 0) & (y < SIDE - 1)
        xi, yi = np.clip(x, 0, SIDE - 1).astype(np.float32), np.clip(y, 0, SIDE - 1).astype(np.float32)
        near = ndimage.minimum_filter(zbuf, 3)[yi.astype(int), xi.astype(int)]
        seen = inside & (depth <= near + 0.012 * extent)
        qx, qy = xi + rp.sample(flow[..., 0], xi, yi), yi + rp.sample(flow[..., 1], xi, yi)
        where[name] = {"x": qx.astype(np.float32), "y": qy.astype(np.float32), "toward": (tn @ d).astype(np.float32)}
        if name == "front":
            # confiance dans le report direct, comme tools/reproject.py : loin des bords et des sauts de profondeur
            z = np.where(mask, zbuf, zbuf[mask].max() + extent)
            jump = (ndimage.maximum_filter(z, 5) - ndimage.minimum_filter(z, 5)) > 0.02 * extent
            inner = np.clip(cv2.distanceTransform((mask & ~jump).astype(np.uint8), cv2.DIST_L2, 3) / (SIDE / 170.0), 0, 1)
            solid = cv2.erode((alpha > 0.9).astype(np.uint8), np.ones((3, 3), np.uint8), iterations=2)
            solid = cv2.GaussianBlur(solid.astype(np.float32), (0, 0), SIDE / 1000.0)
            face_on = np.clip((tn @ d - 0.15) / 0.55, 0, 1) ** 2
            direct = seen * face_on * rp.sample(inner, xi, yi) * rp.sample(solid, qx, qy)
            direct = direct ** 2 / (direct ** 2 + 0.03)
            direct[xs >= body_edge * size[0]] = 0.0                       # les morceaux greffes ne suivent pas l'image au point pres
        if args.debug:
            (folder / "controle").mkdir(exist_ok=True)
            shown = np.where(mask[..., None], color, 128).astype(np.uint8)
            edge = cv2.dilate((cv2.Canny((mask * 255).astype(np.uint8), 50, 150) > 0).astype(np.uint8), np.ones((3, 3), np.uint8)) > 0
            over = np.clip(std, 0, 255).astype(np.uint8).copy()
            over[edge] = (0, 255, 0)
            Image.fromarray(np.hstack([over, shown])).resize((1536, 768)).save(folder / "controle" / f"camera_{name}.jpg", quality=88)
    print(f"cameras posees : silhouette de dos superposee a {100 * overlap:.1f} % ({time.time() - start:.0f} s)", flush=True)

    pairs = {name: Pair(std, alpha, skins) for name, (std, alpha, skins) in views.items()}
    texel_lab = lab(texture)
    smooth = soft(texel_lab, covered, 3.0)[ys, xs]
    light = texel_lab[ys, xs, 0]
    toward = where["front"]["toward"]
    share = np.clip((toward + 0.25) / 0.5, 0, 1)                         # 1 : vue de face, 0 : vue de dos
    share = share * share * (3 - 2 * share)
    result = {skin: np.zeros((len(ys), 3), dtype=np.float32) for skin in args.skins}
    step = 300000
    for first in range(0, len(ys), step):
        part = slice(first, first + step)
        for name, weight in (("front", share[part]), ("back", 1.0 - share[part])):
            use = np.nonzero(weight > 0)[0]
            if not len(use):
                continue
            index = pairs[name].neighbours(where[name]["x"][part][use], where[name]["y"][part][use], smooth[part][use])
            for skin in args.skins:
                result[skin][first + use] += weight[use, None] * pairs[name].transfer(index, light[part][use], skin)
        print(f"  palettes : {min(first + step, len(ys))} / {len(ys)} points ({time.time() - start:.0f} s)", flush=True)

    _, (iy, ix) = ndimage.distance_transform_edt(~covered, return_indices=True)
    maps = [pack.resample(im.convert("RGB"), rects, (size[0] // 2, size[1] // 2)) for im in images[1:]] if args.preview else []
    for skin in args.skins:
        color = rgb_of(result[skin])
        if not args.no_front:
            image = np.clip(views["front"][2][skin][0], 0, 255).astype(np.uint8)
            value = rp.sample(image, where["front"]["x"], where["front"]["y"], cv2.INTER_CUBIC).astype(np.float32)
            color = color * (1 - direct[:, None]) + value * direct[:, None]
        out = np.zeros_like(texture)
        out[ys, xs] = np.clip(color, 0, 255).astype(np.uint8)
        out = out[iy, ix]                                                 # marge autour des ilots
        Image.fromarray(out).save(folder / f"{skin}.png")
        print(f"{folder / (skin + '.png')} ({time.time() - start:.0f} s)", flush=True)
        if args.preview:
            pt.save(folder / f"{skin}.glb", dict(mesh, uv=uv), [Image.fromarray(out)] + maps, model_doc)
    if args.preview:                                                      # la tenue standard, au meme format, pour comparer
        pt.save(folder / "standard.glb", dict(mesh, uv=uv), [Image.fromarray(texture)] + maps, model_doc)


if __name__ == "__main__":
    main()
