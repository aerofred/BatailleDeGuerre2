"""Pose un corps refait (art/soldier_<niveau>/body.glb) sur le squelette du soldat du jeu.

    blender --background --python tools/blender/skin_soldier.py -- <body.glb> <sortie.glb> --level Assault
            [--old game/assets/models/bod/soldier.glb] [--faces 30000] [--smooth 12] [--tiles morceaux.json]
            [--info mesures.json]

Le squelette (24 os) et les clips du jeu ne sont pas refaits : l'ancien soldat (maillages SoldierAssault,
SoldierHeavy, SoldierLight de soldier.glb) a ete tire des memes planches, dans la meme pose en A. Ici :

  1. l'ancien soldier.glb est importe : son armature et l'ancien maillage du niveau servent de reference ;
  2. les coutures du depliage sont reunies (l'import glTF laisse un sommet par cote de couture : le maillage
     s'ouvrirait a chaque pose) et les miettes flottantes retirees (--crumbs) ; le nouveau corps est cale sur
     l'ancien maillage (une echelle en largeur, une en hauteur, une inclinaison, une position : recalage point a
     surface ; quand les mains sont connues par --tiles, la largeur est fixee par l'ecart des poignets, que
     les poses des bras du jeu supposent), puis pose au sol ;
  3. il est allege (--faces triangles ; le depliage est garde, les details fins restent dans la carte de relief) ;
  4. les poids de peau de l'ancien maillage lui sont reportes : ceux de la face la plus proche qui regarde du
     meme cote (le flanc du gilet ne prend pas les poids de l'interieur du bras, qui lui fait face), les sommets
     sans face compatible etant combles depuis leurs voisins ; puis ils sont lisses (--smooth passes), le long
     des aretes et d'une coque a sa voisine (un modele pixal3d est fait de coques disjointes). La posture est reprise avec ces poids : semelles
     mises a plat (pixal3d fait pointer les bottes vers le ciel), tete ramenee a la place de l'ancienne ;
  5. la tete et les mains sont rendues rigides : une tete ne suit que l'os Head (un casque ne se deforme pas),
     une main que Wrist et HandTip. Ce sont les morceaux greffes par tools/parts.py, reconnus a leur place dans
     la texture (--tiles : le fichier <id>_tiles.json ecrit par parts.py) ; sans ce fichier, ce qui depasse le
     poignet et ce qui entoure l'os de la tete au-dessus du col. Pres de la coupe le morceau garde les poids du
     corps qu'il recouvre, pour que le col et le poignet plient avec lui. Les mains de l'image sont plus
     longues que celles de l'ancien modele, sur lesquelles le jeu pose les armes : elles sont resserrees autour
     du poignet (--hand-scale) ; le passage du torse au bras est etale autour de l'epaule (--shoulder) ;
  6. les brassards d'equipe sont refaits : un manchon net autour du haut de chaque bras, a la hauteur des
     anciens brassards, dont le rayon est cherche par lancer de rayons vers l'os et decolle de quelques
     millimetres (--band-lift ; matiere "Team", que le jeu teinte) ;
  7. le tout est rattache a l'armature et exporte (armature, Part_Soldier<Niveau>, Part_Armbands<Niveau>), sans
     image ni clip : tools/soldier_pack.py range ensuite les trois niveaux, les clips d'origine et les textures
     dans le fichier du jeu.
"""
import argparse
import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from mathutils.interpolate import poly_3d_calc
from mathutils.kdtree import KDTree

ROOT = Path(__file__).resolve().parent.parent.parent
ARM_BONES = ("UpperArm", "LowerArm", "Wrist", "HandTip")
BAND_SIDES, BAND_ROWS = 28, 6            # l'anneau d'un brassard : points par tour, rangs le long du bras


def parse():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--level", required=True, choices=("Assault", "Heavy", "Light"))
    ap.add_argument("--old", default=str(ROOT / "game/assets/models/bod/soldier.glb"))
    ap.add_argument("--faces", type=int, default=30000, help="triangles du modele du jeu")
    ap.add_argument("--smooth", type=int, default=12, help="passes de lissage des poids")
    ap.add_argument("--shoulder", type=float, default=0.24, help="rayon (m) autour de l'articulation de l'epaule ou le passage du torse au bras est etale")
    ap.add_argument("--shoulder-passes", type=int, default=60)
    ap.add_argument("--reach", type=float, default=0.05, help="distance (m) ou chercher une face de l'ancien maillage tournee du meme cote")
    ap.add_argument("--near", type=float, default=0.012, help="distance (m) sous laquelle deux coques voisines partagent leurs poids")
    ap.add_argument("--hand-scale", type=float, default=0.88, help="taille des mains autour du poignet (1 = celles de l'image)")
    ap.add_argument("--curl", type=float, default=95.0, help="enroulement des doigts vers la paume, en degres au bout des doigts (0 : mains ouvertes de l'image)")
    ap.add_argument("--close", type=float, default=0.3, help="resserrement des doigts ecartes (0 a 1)")
    ap.add_argument("--crumbs", type=int, default=50, help="les ensembles de moins de tant de sommets sont retires")
    ap.add_argument("--tiles", help="fichier <id>_tiles.json de parts.py : la place des morceaux dans la texture")
    ap.add_argument("--band-lift", type=float, default=0.006, help="decollement des brassards (m)")
    ap.add_argument("--keep-feet", dest="flat_feet", action="store_false", help="ne met pas les semelles a plat")
    ap.add_argument("--keep-head", dest="head_back", action="store_false", help="ne ramene pas la tete a la place de l'ancienne")
    ap.add_argument("--info", help="fichier JSON ou ecrire les mesures")
    return ap.parse_args(argv)


def coords(obj):
    pts = np.empty(len(obj.data.vertices) * 3, dtype=np.float64)
    obj.data.vertices.foreach_get("co", pts)
    return pts.reshape(-1, 3)


def select_only(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def bvh_of(obj):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    tree = BVHTree.FromBMesh(bm)
    bm.free()
    return tree


def tilted(theta):
    """Rotation autour de l'axe gauche-droite (x) : positive, le haut du corps part vers l'arriere (+y de Blender)."""
    c, s = math.cos(theta), math.sin(theta)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def fit(new, old, fixed=None):
    """Echelles, inclinaison et translation qui posent `new` sur `old` : recalage point a surface. Les deux sont
    tires de la meme image, debout, de face : la seule rotation cherchee est l'inclinaison avant-arriere, celle
    d'un modele pixal3d qui n'est pas d'aplomb. Deux echelles, une en hauteur et une en largeur et profondeur :
    l'ancien modele n'a pas tout a fait les proportions de l'image (3 a 4 % plus elance), et c'est sur lui que le
    squelette est pose ; une seule echelle laisserait le choix entre des mains 3 cm au-dela des poignets et une
    tete 7 cm trop bas. Depart : meme hauteur, meme milieu. `fixed` impose l'echelle en largeur (celle qui met
    les poignets a leur place, voir main) : le long d'un bras, cylindre sur cylindre, le recalage glisse."""
    p = coords(new)
    q = coords(old)
    k = np.ptp(q[:, 2]) / np.ptp(p[:, 2])
    s, theta = np.array([k, k, k]), 0.0
    t = (q.min(axis=0) + q.max(axis=0)) / 2 - s * (p.min(axis=0) + p.max(axis=0)) / 2
    tree = bvh_of(old)
    rng = np.random.default_rng(0)
    pick = p[rng.choice(len(p), min(len(p), 6000), replace=False)]
    nearest = lambda pts: np.array([tree.find_nearest(Vector(v))[0] for v in pts])
    for _ in range(40):
        moved = (pick @ tilted(theta).T) * s + t
        near = nearest(moved)
        dist = np.linalg.norm(near - moved, axis=1)
        keep = dist < np.quantile(dist, 0.8)                # ce que l'ancien modele n'a pas ne compte pas
        a, b = pick[keep], near[keep]
        ca, cb = a.mean(axis=0), b.mean(axis=0)
        a0, b0 = a - ca, b - cb
        theta = math.atan2((a0[:, 1] * b0[:, 2] - a0[:, 2] * b0[:, 1]).sum(), (a0[:, 1] * b0[:, 1] + a0[:, 2] * b0[:, 2]).sum())
        r = a0 @ tilted(theta).T
        wide = fixed or float((r[:, :2] * b0[:, :2]).sum() / (r[:, :2] ** 2).sum())
        tall = float((r[:, 2] * b0[:, 2]).sum() / (r[:, 2] ** 2).sum())
        tall = float(np.clip(tall, wide / 1.06, wide * 1.06))
        s = np.array([wide, wide, tall])
        t = cb - (tilted(theta) @ ca) * s
    moved = (pick @ tilted(theta).T) * s + t
    return s, theta, t, float(np.median(np.linalg.norm(nearest(moved) - moved, axis=1)))


def weights_of(obj, names):
    """Tableau sommets x os des poids de peau."""
    index = {obj.vertex_groups[n].index: k for k, n in enumerate(names) if n in obj.vertex_groups}
    w = np.zeros((len(obj.data.vertices), len(names)))
    for v in obj.data.vertices:
        for g in v.groups:
            if g.group in index:
                w[v.index, index[g.group]] = g.weight
    return w


def set_weights(obj, names, w, most=4):
    """Ecrit les poids : les `most` plus forts de chaque sommet, ramenes a une somme de 1."""
    order = np.argsort(-w, axis=1)[:, :most]
    top = np.take_along_axis(w, order, axis=1)
    top /= np.maximum(top.sum(axis=1, keepdims=True), 1e-9)
    for group in list(obj.vertex_groups):
        obj.vertex_groups.remove(group)
    groups = [obj.vertex_groups.new(name=n) for n in names]
    for v in range(len(w)):
        for k in range(most):
            if top[v, k] > 1e-4:
                groups[order[v, k]].add([v], float(top[v, k]), "REPLACE")


def transfer_weights(new, old, names, reach):
    """Poids de l'ancien maillage reportes sur le nouveau, sans se tromper de membre. Le point le plus proche ne
    suffit pas : sous l'aisselle, le flanc du gilet est plus pres de l'interieur du bras de l'ancien modele que de
    son torse, et prendrait les poids du bras (au premier geste, des eclats de gilet suivent le bras). Un sommet
    ne prend donc que les poids d'une face proche (a moins de `reach`) qui regarde du meme cote que lui ; les
    autres sont combles ensuite depuis leurs voisins (inpaint). Rend les poids et les sommets servis."""
    bm = bmesh.new()
    bm.from_mesh(old.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.faces.ensure_lookup_table()
    bm.normal_update()
    tree = BVHTree.FromBMesh(bm)
    source = weights_of(old, names)
    source /= np.maximum(source.sum(axis=1, keepdims=True), 1e-9)
    corners = [[v.index for v in f.verts] for f in bm.faces]
    places = [[v.co.copy() for v in f.verts] for f in bm.faces]
    facing = [f.normal.copy() for f in bm.faces]
    w = np.zeros((len(new.data.vertices), len(names)))
    found = np.zeros(len(w), dtype=bool)
    for v in new.data.vertices:
        best = None
        for loc, _, index, dist in tree.find_nearest_range(v.co, reach):
            if facing[index].dot(v.normal) > 0.35 and (best is None or dist < best[2]):
                best = (loc, index, dist)
        if best is None:
            loc, _, index, _ = tree.find_nearest(v.co)      # a defaut : le plus proche, a corriger par les voisins
        else:
            loc, index = best[0], best[1]
            found[v.index] = True
        share = poly_3d_calc(places[index], loc)
        w[v.index] = sum(source[c] * k for c, k in zip(corners[index], share))
    bm.free()
    return w, found


def neighbours(obj, near):
    """Les liens le long desquels les poids se lissent : les aretes du maillage, plus les sommets tout proches
    (a moins de `near`) qui regardent du meme cote. pixal3d rend un corps en plusieurs coques disjointes (le gilet
    sur la veste, une poche sur le gilet) : sans ces liens chaque coque garderait ses propres poids, et deux
    coques voisines se dechireraient l'une de l'autre."""
    edges = np.empty(len(obj.data.edges) * 2, dtype=np.int64)
    obj.data.edges.foreach_get("vertices", edges)
    links = [edges.reshape(-1, 2)]
    tree = KDTree(len(obj.data.vertices))
    for v in obj.data.vertices:
        tree.insert(v.co, v.index)
    tree.balance()
    extra = []
    for v in obj.data.vertices:
        count = 0
        for _, index, _ in tree.find_range(v.co, near):
            if index > v.index and obj.data.vertices[index].normal.dot(v.normal) > 0.5:
                extra.append((v.index, index))
                count += 1
                if count >= 8:
                    break
    if extra:
        links.append(np.array(extra, dtype=np.int64))
    return np.concatenate(links)


def spread(w, links, passes, locked, blend=1.0):
    """Chaque sommet libre va vers la moyenne de ses voisins ; les sommets `locked` ne bougent pas."""
    count = np.zeros(len(w))
    np.add.at(count, links[:, 0], 1)
    np.add.at(count, links[:, 1], 1)
    free = ~locked & (count > 0)
    for _ in range(passes):
        total = np.zeros_like(w)
        np.add.at(total, links[:, 0], w[links[:, 1]])
        np.add.at(total, links[:, 1], w[links[:, 0]])
        mean = total / np.maximum(count, 1)[:, None]
        w = np.where(free[:, None], (1 - blend) * w + blend * mean, w)
    return w / np.maximum(w.sum(axis=1, keepdims=True), 1e-9)


def vertex_uv(obj):
    """Une coordonnee de texture par sommet (celle d'un de ses coins : assez pour savoir dans quel morceau il est)."""
    uv = np.zeros((len(obj.data.vertices), 2))
    layer = obj.data.uv_layers.active.data
    for loop in obj.data.loops:
        uv[loop.vertex_index] = layer[loop.index].uv
    return uv


def main():
    args = parse()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=args.old)
    arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
    old = bpy.data.objects["Part_Soldier" + args.level]
    old_band = bpy.data.objects["Part_Armbands" + args.level]
    for obj in bpy.context.scene.objects:                  # les noms du jeu sont pour les nouveaux maillages
        if obj.type == "MESH":
            obj.name = obj.data.name = "ancien_" + obj.name
    # l'import laisse un clip en cours : les poids se reportent depuis l'ancien maillage au repos, pas en pleine pose
    arm.animation_data_clear()
    arm.data.pose_position = "REST"
    bpy.context.view_layer.update()
    names = [b.name for b in arm.data.bones]
    head_of = {b.name: np.array(arm.matrix_world @ b.head_local) for b in arm.data.bones}
    before = set(bpy.context.scene.objects)
    # sommets confondus reunis : le maillage d'un .glb est decoupe le long des coutures de son depliage, et
    # l'allegement comme le lissage des poids doivent passer par-dessus
    bpy.ops.import_scene.gltf(filepath=args.src, merge_vertices=True)
    new = next(o for o in bpy.context.scene.objects if o not in before and o.type == "MESH")
    select_only(new)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    # l'import ne reunit pas deux sommets confondus dont les normales different : chaque couture resterait une
    # fente, dont les deux levres recevraient des poids un peu differents (des fils de jour dans toutes les poses)
    seams = len(new.data.vertices)
    bm = bmesh.new()
    bm.from_mesh(new.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
    # miettes : les eclats de quelques triangles que pixal3d laisse flotter pres de la surface, et ce qui reste du
    # corps au bord d'une greffe. Le corps, la tete et les mains sont de grands ensembles d'un seul tenant
    seen, crumbs = set(), []
    for start in bm.verts:
        if start in seen:
            continue
        stack, group = [start], [start]
        seen.add(start)
        while stack:
            for edge in stack.pop().link_edges:
                for other in edge.verts:
                    if other not in seen:
                        seen.add(other)
                        stack.append(other)
                        group.append(other)
        if len(group) < args.crumbs:
            crumbs += group
    bmesh.ops.delete(bm, geom=crumbs, context="VERTS")
    bm.to_mesh(new.data)
    bm.free()
    new.data.update()
    print(f"COUTURES {seams} -> {len(new.data.vertices)} sommets, dont {len(crumbs)} de miettes retires", flush=True)
    info = {"level": args.level, "source_faces": len(new.data.polygons)}

    # 2. calage sur l'ancien maillage
    s, theta, t, gap = fit(new, old)
    tiles = json.loads(Path(args.tiles).read_text(encoding="utf-8")) if args.tiles and Path(args.tiles).exists() else {}
    if "hand_l" in tiles and "hand_r" in tiles:
        # les poignets a leur place : la coupe des mains greffees sur le debut des mains de l'ancien modele (ce que
        # porte son os du poignet). C'est la que le jeu pose les mains sur l'arme.
        uv = vertex_uv(new)
        uv[:, 1] = 1.0 - uv[:, 1]
        inside = lambda name: (uv[:, 0] >= tiles[name][0]) & (uv[:, 0] <= tiles[name][2]) & (uv[:, 1] >= tiles[name][1]) & (uv[:, 1] <= tiles[name][3])
        wo = weights_of(old, names)
        held = lambda side: coords(old)[wo[:, names.index("Wrist." + side)] + wo[:, names.index("HandTip." + side)] > 0.5]
        span_old = np.quantile(held("L")[:, 0], 0.02) - np.quantile(held("R")[:, 0], 0.98)
        moved = (coords(new) @ tilted(theta).T) * s + t
        span_new = np.quantile(moved[inside("hand_l"), 0], 0.02) - np.quantile(moved[inside("hand_r"), 0], 0.98)
        print(f"POIGNETS ecartes de {span_new:.3f} m, {span_old:.3f} sur l'ancien modele : largeur reprise", flush=True)
        s, theta, t, gap = fit(new, old, float(s[0] * span_old / span_new))
    p = (coords(new) @ tilted(theta).T) * s + t
    p[:, 2] -= p[:, 2].min()                                # pieds au sol
    new.data.vertices.foreach_set("co", p.ravel())
    new.data.update()
    q = coords(old)
    info.update(scale=[float(v) for v in s], tilt=math.degrees(theta), shift=[float(v) for v in t], gap_cm=100 * gap, height=float(p[:, 2].max()),
                old_height=float(q[:, 2].max()), width=[float(p[:, 0].min()), float(p[:, 0].max())],
                old_width=[float(q[:, 0].min()), float(q[:, 0].max())])
    print(f"CALAGE echelle {s[0]:.4f} en largeur et {s[2]:.4f} en hauteur, inclinaison restante {math.degrees(theta):+.2f} deg, ecart median a l'ancien maillage {100 * gap:.2f} cm ; hauteur {p[:, 2].max():.3f} m "
          f"(ancien {q[:, 2].max():.3f}) ; largeur {p[:, 0].min():.3f} a {p[:, 0].max():.3f} (ancien {q[:, 0].min():.3f} a {q[:, 0].max():.3f})",
          flush=True)

    # 3. allegement
    triangles = sum(len(f.vertices) - 2 for f in new.data.polygons)
    if triangles > args.faces:
        mod = new.modifiers.new("Decimate", "DECIMATE")
        mod.ratio = args.faces / triangles
        mod.use_collapse_triangulate = True
        select_only(new)
        bpy.ops.object.modifier_apply(modifier=mod.name)
    if "custom_normal" in new.data.attributes:              # les normales de l'ancien maillage ne valent plus
        new.data.attributes.remove(new.data.attributes["custom_normal"])
    for poly in new.data.polygons:
        poly.use_smooth = True
    info["faces"] = sum(len(f.vertices) - 2 for f in new.data.polygons)
    info["vertices"] = len(new.data.vertices)
    print(f"ALLEGEMENT {triangles} -> {info['faces']} triangles, {info['vertices']} sommets", flush=True)

    # 4. poids de l'ancien maillage
    w, found = transfer_weights(new, old, names, args.reach)
    links = neighbours(new, args.near)
    w = spread(w, links, 300, found)                        # les sommets sans face compatible : depuis leurs voisins
    info["matched"] = float(found.mean())
    print(f"POIDS reportes d'une face compatible pour {100 * found.mean():.0f} % des sommets, combles pour les autres", flush=True)
    p = coords(new)

    # 5. tete et mains : quels sommets, et a quel point ils sont rigides (0 pres de la coupe, 1 au-dela)
    rigid = {}                                              # nom -> (sommets, raideur de 0 a 1, os permis)
    uv = vertex_uv(new)
    uv[:, 1] = 1.0 - uv[:, 1]                               # les tuiles sont donnees comme dans le .glb : v compte du haut
    for side in ("L", "R"):
        wrist, tip = head_of["Wrist." + side], head_of["HandTip." + side]
        elbow = head_of["LowerArm." + side]
        axis = (wrist - elbow) / np.linalg.norm(wrist - elbow)
        along = (p - wrist) @ axis                          # au-dela du poignet, le long de l'avant-bras
        name = "hand_l" if side == "L" else "hand_r"
        if name in tiles:
            u0, v0, u1, v1 = tiles[name]
            inside = (uv[:, 0] >= u0) & (uv[:, 0] <= u1) & (uv[:, 1] >= v0) & (uv[:, 1] <= v1)
        else:
            inside = (along > -0.01) & (np.linalg.norm(p - wrist - np.outer(along, axis), axis=1) < 0.12)
        stiff = np.clip((along + 0.005) / 0.02, 0.0, 1.0)
        rigid[name] = (inside, stiff, ["Wrist." + side, "HandTip." + side])
        wo_h = weights_of(old, names)
        held = q[wo_h[:, names.index("Wrist." + side)] + wo_h[:, names.index("HandTip." + side)] > 0.5]
        info[name + "_gap_cm"] = [100 * float(v) for v in held.mean(axis=0) - p[inside].mean(axis=0)]
        print(f"MAIN {side} : ancienne en {held.mean(axis=0).round(3)}, nouvelle en {p[inside].mean(axis=0).round(3)} ; "
              f"le long du bras {((held - wrist) @ axis).min():+.3f} a {((held - wrist) @ axis).max():+.3f} contre "
              f"{along[inside].min():+.3f} a {along[inside].max():+.3f}", flush=True)
    neck, skull = head_of["Neck"], head_of["Head"]
    if "head" in tiles:
        u0, v0, u1, v1 = tiles["head"]
        inside = (uv[:, 0] >= u0) & (uv[:, 0] <= u1) & (uv[:, 1] >= v0) & (uv[:, 1] <= v1)
        low = float(p[inside, 2].min())                     # la coupe du morceau
        stiff = np.clip((p[:, 2] - low - 0.012) / 0.03, 0.0, 1.0)
    else:
        chin = skull[2] - 0.10                              # bas du masque, au-dessus du col
        inside = (p[:, 2] > chin) & (np.hypot(p[:, 0] - skull[0], p[:, 1] - skull[1]) < 0.11 + 0.8 * np.clip(p[:, 2] - chin, 0, 0.1))
        stiff = np.clip((p[:, 2] - chin) / 0.03, 0.0, 1.0)
    rigid["head"] = (inside, stiff, ["Head"])
    locked = np.zeros(len(p), dtype=bool)
    for name, (inside, stiff, bones) in rigid.items():
        allowed = np.array([n in bones for n in names])
        only = w * allowed[None, :]
        empty = only.sum(axis=1) < 1e-6
        only[empty, names.index(bones[0])] = 1.0
        only /= only.sum(axis=1, keepdims=True)
        mix = np.where(inside, stiff, 0.0)[:, None]
        w = w * (1 - mix) + only * mix
        locked |= inside & (stiff >= 1.0)
        info[name + "_vertices"] = int(inside.sum())
    # un morceau greffe ne touche pas le corps : ses poids pres de la coupe sont ceux du corps qu'il recouvre,
    # lisses avec lui ; les sommets rigides ne bougent pas
    w = spread(w, links, args.smooth, locked, 0.5)
    # l'epaule. pixal3d soude le haut du bras au gilet sur une quinzaine de centimetres sous l'articulation : l'ancien
    # modele, fait de coques separees, y passe du torse au bras d'un sommet a l'autre, et un bras leve a 90 degres
    # etirerait chaque triangle du passage en eclat. Autour de l'articulation le passage est donc etale sur toute
    # la zone (--shoulder), les poids du bord restant ceux deja trouves.
    for side in ("L", "R"):
        zone = np.linalg.norm(p - head_of["UpperArm." + side], axis=1) < args.shoulder
        w = spread(w, links, args.shoulder_passes, ~zone | locked, 0.5)
    for name, (inside, stiff, bones) in rigid.items():      # le lissage n'a pas fait fuir un os etranger dans la partie rigide
        allowed = np.array([n in bones for n in names])
        full = inside & (stiff >= 1.0)
        w[np.ix_(full, ~allowed)] = 0.0
    w /= np.maximum(w.sum(axis=1, keepdims=True), 1e-9)
    # 5 bis. posture. pixal3d voit les bottes d'en haut et les fait pointer vers le ciel : chaque pied tourne
    # autour de sa cheville jusqu'a ce que sa semelle soit a plat. La tete revient a la place de l'ancienne, autour
    # de son os (le regard et le haut du casque, que le jeu mesure depuis l'os, restent justes). Chaque sommet suit
    # selon ses poids : le bas du pantalon et le col accompagnent.
    wo = weights_of(old, names)
    for side in ("L", "R"):
        share = w[:, names.index("Foot." + side)] + w[:, names.index("Toe." + side)]
        foot = share > 0.6
        if foot.sum() < 50:
            continue
        ankle = head_of["Foot." + side]
        y, z = p[foot, 1], p[foot, 2]
        edges = np.linspace(y.min(), y.max(), 13)
        mid, low = [], []
        for k in range(1, 10):                              # du talon (y grand) vers la pointe, sans le bout releve
            inside = (y >= edges[12 - k - 1]) & (y < edges[12 - k])
            if inside.any():
                mid.append((edges[12 - k - 1] + edges[12 - k]) / 2)
                low.append(z[inside].min())
        slope = math.atan(np.polyfit(mid, low, 1)[0])       # pointe en -y : positive = pointe vers le bas
        turn = tilted(-slope) if args.flat_feet else np.eye(3)
        p += share[:, None] * ((p - ankle) @ turn.T + ankle - p)
        info["sole_" + side] = -math.degrees(slope)
    if args.flat_feet:
        print(f"SEMELLES pointe relevee de {info.get('sole_L', 0):+.1f} et {info.get('sole_R', 0):+.1f} deg : mises a plat", flush=True)
    # les mains. Celles de l'image font 23 cm du revers de la manche au bout des doigts, celles de l'ancien modele
    # 15 : le jeu pose l'os du poignet pour que la paume de l'ancienne tienne la poignee de l'arme. Les nouvelles sont
    # un peu resserrees autour du poignet (--hand-scale), la paume revient vers la poignee
    for side, name in (("L", "hand_l"), ("R", "hand_r")):
        inside, stiff, _ = rigid[name]
        wrist = head_of["Wrist." + side]
        pull = np.where(inside, stiff, 0.0)[:, None] * (1.0 - args.hand_scale)
        p += pull * (wrist - p)
    # les doigts. Les mains de l'image sont ouvertes, doigts ecartes, et le squelette n'a pas de doigts : une main
    # a plat sous le garde-main se voit. Au-dela des jointures, les doigts sont enroules vers la paume a courbure
    # constante (--curl : l'angle au bout des doigts) et resserres (--close). Le repere de la main vient de sa
    # forme : les doigts dans sa longueur, le pouce du cote ou elle finit plus tot, la paume d'apres le cote du corps.
    for side, name in (("L", "hand_l"), ("R", "hand_r")):
        inside, stiff, _ = rigid[name]
        if args.curl <= 0 or (inside & (stiff >= 1.0)).sum() < 100:
            continue
        hand = inside & (stiff > 0.0)
        wrist, elbow = head_of["Wrist." + side], head_of["LowerArm." + side]
        centre = p[hand].mean(axis=0)
        _, _, vt = np.linalg.svd(p[hand] - centre, full_matrices=False)
        fingers = vt[0] * (1.0 if vt[0] @ (wrist - elbow) > 0 else -1.0)
        along = (p[hand] - centre) @ fingers
        across = (p[hand] - centre) @ vt[1]
        # le pouce finit avant les autres doigts : c'est le cote ou la main retrecit le plus vers son bout
        s_min, s_max = np.quantile(along, 0.002), np.quantile(along, 0.998)
        rel = (along - s_min) / (s_max - s_min)
        wide, tip = across[(rel > 0.5) & (rel < 0.7)], across[(rel > 0.78) & (rel < 0.92)]
        shrink_low = np.quantile(tip, 0.01) - np.quantile(wide, 0.01)
        shrink_high = np.quantile(wide, 0.99) - np.quantile(tip, 0.99)
        thumb = vt[1] * (1.0 if shrink_high > shrink_low else -1.0)
        palm = np.cross(fingers, thumb) * (1.0 if side == "L" else -1.0)
        across = (p[hand] - centre) @ thumb
        depth = (p[hand] - centre) @ palm
        length = 0.40 * (s_max - s_min)                          # des jointures au bout des doigts
        knuckle = s_max - length
        beyond = np.clip(along - knuckle, 0.0, None)
        share = np.clip(beyond / length, 0.0, 1.0)
        radius = length / math.radians(args.curl)
        theta = np.minimum(beyond, length) / radius
        near = np.abs(along - knuckle) < 0.01
        h0 = np.median(depth[near]) if near.any() else 0.0
        lat0 = np.median(across[beyond > 0]) if (beyond > 0).any() else 0.0
        reach = radius - (depth - h0)
        over = np.clip(beyond - length, 0.0, None)               # le bout, au-dela de l'arc : tout droit
        new_along = np.where(beyond > 0, knuckle + reach * np.sin(theta) + over * np.cos(theta), along)
        new_depth = np.where(beyond > 0, h0 + radius - reach * np.cos(theta) + over * np.sin(theta), depth)
        new_across = lat0 + (across - lat0) * (1.0 - args.close * share)
        p[hand] = centre + np.outer(new_along, fingers) + np.outer(new_across, thumb) + np.outer(new_depth, palm)
        info[name + "_curl"] = {"fingers": [float(v) for v in fingers], "thumb": [float(v) for v in thumb],
                                "palm": [float(v) for v in palm], "finger_cm": 100 * float(length)}
        print(f"DOIGTS {side} : {int((beyond > 0).sum())} sommets enroules de {args.curl:.0f} deg sur {100 * length:.1f} cm ; "
              f"doigts {fingers.round(2)}, pouce {thumb.round(2)}, paume {palm.round(2)}", flush=True)
    head_new, head_old = w[:, names.index("Head")], wo[:, names.index("Head")]
    if (head_new > 0.9).sum() > 50 and (head_old > 0.9).sum() > 50:
        # recalage de la tete seule, en translation : le casque sur le casque. Le milieu des boites ne vaut rien ici
        # (la monture de vision nocturne depasse plus ou moins devant selon le modele)
        tree = bvh_of(old)
        mine = p[head_new > 0.9]
        mine = mine[np.random.default_rng(1).choice(len(mine), min(len(mine), 1500), replace=False)]
        move = np.zeros(3)
        for _ in range(12):
            near = np.array([tree.find_nearest(Vector(v))[0] for v in mine + move])
            gap = near - (mine + move)
            dist = np.linalg.norm(gap, axis=1)
            step = gap[dist < np.quantile(dist, 0.7)].mean(axis=0)
            step[0] = 0.0
            move += step
        info["head_shift_cm"] = [100 * float(v) for v in move]
        print(f"TETE a {100 * move[1]:+.1f} cm d'avant en arriere et {100 * move[2]:+.1f} cm en hauteur de l'ancienne"
              + (" : ramenee" if args.head_back else ""), flush=True)
        if args.head_back:
            p += head_new[:, None] * move
    p[:, 2] -= p[:, 2].min()
    new.data.vertices.foreach_set("co", p.ravel())
    new.data.update()

    set_weights(new, names, w)
    print("POIDS " + ", ".join(f"{n} {info[n + '_vertices']} sommets" for n in rigid), flush=True)

    # 6. brassards : la bande des anciens, le long de l'os du haut du bras. Un anneau net pose sur la manche : de
    # chaque point d'un cercle autour de l'os, un rayon va vers l'os et s'arrete sur la manche (ce qui est au
    # flanc ou au gilet, que le bras touche, est traverse)
    band_mesh = bpy.data.meshes.new("Armbands" + args.level)
    band = bpy.data.objects.new("Part_Armbands" + args.level, band_mesh)
    bpy.context.scene.collection.objects.link(band)
    ob = coords(old_band)
    tree = KDTree(len(p))
    for i, v in enumerate(p):
        tree.insert(v, i)
    tree.balance()
    surface = bvh_of(new)
    corners = [list(poly.vertices) for poly in new.data.polygons]
    out = bmesh.new()
    for side in ("L", "R"):
        a, b = head_of["UpperArm." + side], head_of["LowerArm." + side]
        axis = (b - a) / np.linalg.norm(b - a)
        mine = ob[(ob[:, 0] > head_of["Chest"][0]) == (side == "L")]
        along_old = (mine - a) @ axis
        lo, hi = float(along_old.min()), float(along_old.max())
        arm_w = w[:, [names.index(n + "." + side) for n in ARM_BONES]].sum(axis=1)
        radius = float(np.median(np.linalg.norm(mine - a - np.outer(along_old, axis), axis=1)))     # celui de l'ancien brassard
        wide = max(radius, 0.065)                               # l'ancien modele n'a pas deux bras de meme grosseur
        u = np.cross(axis, [0.0, 1.0, 0.0])
        u /= np.linalg.norm(u)
        v = np.cross(axis, u)
        rows = []
        for at in np.linspace(lo, hi, BAND_ROWS):
            centre = a + axis * at
            reach = np.full(BAND_SIDES, np.nan)
            for k in range(BAND_SIDES):
                angle = 2 * math.pi * k / BAND_SIDES
                d = math.cos(angle) * u + math.sin(angle) * v
                start = 2.4 * wide
                for _ in range(6):                              # a travers ce qui n'est pas le bras
                    hit, normal, index, dist = surface.ray_cast(Vector(centre + d * start), Vector(-d), start)
                    if hit is None:
                        break
                    if np.dot(normal, d) > 0.2 and start - dist < 1.8 * wide:      # tournee vers l'exterieur, pres de l'os
                        reach[k] = start - dist
                        break
                    start -= dist + 0.002
                    if start <= 0.01:
                        break
            known = np.nonzero(~np.isnan(reach))[0]
            if len(known) < BAND_SIDES // 3:
                reach[:] = radius
            else:                                               # trous combles le long du cercle
                holes = np.nonzero(np.isnan(reach))[0]
                reach[holes] = np.interp(holes, np.concatenate([known - BAND_SIDES, known, known + BAND_SIDES]), np.tile(reach[known], 3))
            rows.append(reach)
        # un manchon : a chaque angle, le plus grand rayon rencontre le long de la bande et chez ses voisins (les plis
        # de la manche ne le percent pas), sans les pointes (une poche, une epaulette)
        tube = np.max(rows, axis=0)
        tube = np.clip(tube, 0.6 * np.median(tube), 1.3 * np.median(tube)) + args.band_lift
        ring = [math.cos(2 * math.pi * k / BAND_SIDES) * u + math.sin(2 * math.pi * k / BAND_SIDES) * v for k in range(BAND_SIDES)]
        rows = [[out.verts.new(a + axis * at + ring[k] * tube[k]) for k in range(BAND_SIDES)] for at in np.linspace(lo, hi, BAND_ROWS)]
        for low, high in zip(rows, rows[1:]):
            for k in range(BAND_SIDES):
                n = (k + 1) % BAND_SIDES
                face = out.faces.new([low[k], low[n], high[n], high[k]])
                face.normal_update()
                if np.dot(np.array(face.normal), np.array(face.calc_center_median()) - a - axis * np.dot(np.array(face.calc_center_median()) - a, axis)) < 0:
                    face.normal_flip()
        info["band_" + side] = {"from": lo, "to": hi, "radius": radius}
    bmesh.ops.triangulate(out, faces=out.faces)
    out.to_mesh(band_mesh)
    out.free()
    band_mesh.update()
    for poly in band_mesh.polygons:
        poly.use_smooth = True
    # poids : ceux du sommet du corps le plus proche
    out_weights = np.array([w[tree.find(v.co)[1]] for v in band_mesh.vertices]) if len(band_mesh.vertices) else np.zeros((0, len(names)))
    out_verts, out_faces = band_mesh.vertices, band_mesh.polygons
    team = bpy.data.materials.new("Team")
    band_mesh.materials.append(team)
    if len(out_verts):
        set_weights(band, names, out_weights)
    info["band_faces"] = len(out_faces)
    print(f"BRASSARDS {len(out_faces)} faces", flush=True)

    # 7. rattachement et export
    new.name = "Part_Soldier" + args.level
    new.data.name = "Soldier" + args.level
    for material in new.data.materials:
        if material:
            material.name = "Soldier" + args.level
    for obj in (new, band):
        obj.parent = arm
        mod = obj.modifiers.new("Armature", "ARMATURE")
        mod.object = arm
    for obj in list(bpy.context.scene.objects):
        if obj not in (arm, new, band):
            bpy.data.objects.remove(obj, do_unlink=True)
    arm.data.pose_position = "POSE"
    bpy.ops.object.select_all(action="DESELECT")
    for obj in (arm, new, band):
        obj.select_set(True)
    bpy.context.view_layer.objects.active = arm
    Path(args.dst).parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=args.dst, export_format="GLB", use_selection=True, export_animations=False,
                              export_skins=True, export_image_format="NONE", export_tangents=False, export_yup=True,
                              export_apply=False, export_all_influences=False)
    if args.info:
        Path(args.info).write_text(json.dumps(info, indent=1), encoding="utf-8")
    print("SKIN", args.dst, flush=True)


main()
