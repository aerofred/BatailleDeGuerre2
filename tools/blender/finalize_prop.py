"""Met au propre un modele TRELLIS pour le jeu : un seul objet, a l'echelle, pose au sol, centre.

    blender --background --python tools/blender/finalize_prop.py -- <raw.glb> <sortie.glb>
            --height 1.9 [--length 4.0] [--align] [--yaw 90] [--tilt -6] [--name Lanterne]

--height : hauteur finale en metres. --align : tourne l'objet pour que sa plus grande dimension au sol
soit l'axe X de Blender (murs, clotures). --length : avec --align, etire legerement en X pour que la
longueur tombe juste (pieces modulaires qui se suivent). --yaw : rotation finale autour de la verticale.
--uniform : avec --length et sans --height, l'echelle vient de la longueur seule, sans etirement (objets
plats dont l'epaisseur ne se mesure pas bien : tatami, panneau de plafond).
--depth : epaisseur finale (m), l'objet est aplati ou epaissi d'avant en arriere (panneaux de mur).
--mirror : garde la moitie avant de l'objet et la reflete vers l'arriere (panneau de mur vu des deux cotes).
--widen <bande> <facteur> <milieu> : elargit de ce facteur une bande de l'objet (sa largeur en m, et la
position en X de son milieu), la ramene au milieu de l'objet et resserre les deux cotes d'autant, la
longueur ne change pas : une porte trop etroite et decentree dans son panneau s'ouvre plus large, au
milieu, encadrement compris.
--hole : avec --mirror, ouvre la fenetre ou la porte du panneau, que le generateur a bouchee (voir open_hole).
--cut-below : retire tout ce qui est plus bas que cette hauteur (m, une fois a l'echelle) et repose l'objet
au sol (la charpente sur poteaux qu'un toit genere seul apporte avec lui).
--cut-inside : retire tout ce qui est a l'aplomb d'un carre de ce cote (m), centre sur l'objet : le toit
en pyramide devient l'auvent qui entoure un etage plus etroit.
--body : hauteur (m) sous laquelle l'objet est etire en X jusqu'a toute sa longueur : le corps d'une
section de mur, que le generateur a faite plus courte que son toit, va ainsi jusqu'au bout et rejoint la
section voisine ; le toit, au-dessus, ne change pas.
--keep-end : ne garde que ce bout de l'objet, de cette longueur (m) ; negatif : le bout du cote -X. L'objet
n'est pas recentre : il se pose comme la section entiere, dont il est la fin (piece d'angle d'un mur).
--tilt : redresse un modele penche, en degres autour de l'axe gauche-droite (negatif : ramene vers l'arriere un
modele qui penche en avant). Un modele pixal3d sort dans le repere de l'appareil photo, pas d'aplomb.
--info <fichier.json> : y ecrit les dimensions finales (m) et le nombre de triangles.
"""
import argparse
import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix


def parse():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--height", type=float)
    ap.add_argument("--length", type=float)
    ap.add_argument("--align", action="store_true")
    ap.add_argument("--uniform", action="store_true")
    ap.add_argument("--depth", type=float)
    ap.add_argument("--hole", action="store_true")
    ap.add_argument("--hole-at", type=float, nargs=2, metavar=("X", "Z"),
                    help="ou est l'ouverture, en fractions de la largeur et de la hauteur du panneau (defaut : au milieu)")
    ap.add_argument("--hole-box", type=float, nargs=4, metavar=("GAUCHE", "DROITE", "BAS", "HAUT"),
                    help="avec --hole : l'ouverture est donnee, par l'epaisseur du cadre gardee de chaque cote (metres)")
    ap.add_argument("--cut-below", type=float)
    ap.add_argument("--cut-inside", type=float)
    ap.add_argument("--clear-middle", type=float, nargs=2, metavar=("HAUTEUR", "LARGEUR"),
                    help="ote ce qui depasse HAUTEUR dans la bande du milieu, large de LARGEUR en x (un garde-corps qui barre un passage)")
    ap.add_argument("--clear-side", type=float, default=0.0,
                    help="avec --clear-middle : n'ote que d'un cote, -1 l'avant (y negatif), 1 l'arriere (une nacelle ouverte cote facade)")
    ap.add_argument("--body", type=float)
    ap.add_argument("--keep-end", type=float)
    ap.add_argument("--mirror", action="store_true")
    ap.add_argument("--widen", type=float, nargs=3, metavar=("BANDE", "FACTEUR", "MILIEU"))
    ap.add_argument("--yaw", type=float, default=0.0)
    ap.add_argument("--tilt", type=float, default=0.0)
    ap.add_argument("--two-sided", action="store_true",
                    help="faces vues des deux cotes : pour un maillage sorti avec des faces retournees")
    ap.add_argument("--name")
    ap.add_argument("--info", help="fichier JSON ou ecrire les dimensions finales")
    return ap.parse_args(argv)


def world_points(obj):
    pts = np.empty(len(obj.data.vertices) * 3, dtype=np.float32)
    obj.data.vertices.foreach_get("co", pts)
    return pts.reshape(-1, 3)


def apply_matrix(obj, matrix):
    obj.data.transform(matrix)
    obj.data.update()


def base_color(obj):
    """Pixels (h, w, 3) de la texture de couleur du modele."""
    for material in obj.data.materials:
        if not material or not material.use_nodes:
            continue
        for node in material.node_tree.nodes:
            if node.type != "BSDF_PRINCIPLED":
                continue
            todo = [link.from_node for link in node.inputs["Base Color"].links]
            while todo:
                source = todo.pop()
                if source.type == "TEX_IMAGE" and source.image:
                    w, h = source.image.size
                    return np.array(source.image.pixels[:], dtype=np.float32).reshape(h, w, -1)[:, :, :3]
                todo += [link.from_node for socket in source.inputs for link in socket.links]
    sys.exit("pas de texture de couleur")


def largest_rectangle(free):
    """Plus grand rectangle de cellules vraies : (i0, i1, j0, j1), bornes hautes exclues."""
    ny, nx = free.shape
    heights = np.zeros(nx, dtype=int)
    best = (0, 0, 0, 0, 0)
    for j in range(ny):
        heights = np.where(free[j], heights + 1, 0)
        stack = []
        for i in range(nx + 1):
            h = heights[i] if i < nx else 0
            start = i
            while stack and stack[-1][1] >= h:
                start, top = stack.pop()
                if top * (i - start) > best[0]:
                    best = (top * (i - start), start, i, j - top + 1, j + 1)
            stack.append((start, h))
    return best[1:]


def open_hole(obj, bm, at=(0.5, 0.5), cell=0.03, tolerance=0.1, box=None):
    """Ouvre la fenetre ou la porte d'un panneau (--hole). Le generateur bouche l'ouverture par une
    surface unie de la couleur du fond de l'image. Cette surface est reconnue a sa couleur, celle du
    milieu du panneau (ou du point `at`, en fractions de sa largeur et de sa hauteur, quand l'ouverture
    n'est pas au milieu : --hole-at) ; son plus grand rectangle est l'ouverture. Ses faces sont retirees, et le bord
    du trou est prolonge jusqu'au plan du milieu du panneau (l'embrasure), que le miroir referme.
    Avec `box` (--hole-box : du bord gauche, du bord droit, du bas, du haut, en metres), le rectangle est
    donne au lieu d'etre cherche : pour une baie que le generateur a bouchee d'une surface bariolee."""
    pixels = base_color(obj)
    height, width = pixels.shape[:2]
    uv = bm.loops.layers.uv.active
    # la moitie gardee est d'un seul cote du plan du milieu : `side` dit lequel, ses faces vues de
    # dehors ont leur normale de ce cote
    side = 1.0 if sum(v.co.y for v in bm.verts) > 0.0 else -1.0
    faces = [f for f in bm.faces if f.normal.y * side > 0.5]
    colour = np.empty((len(faces), 3))
    centre = np.empty((len(faces), 3))
    for k, face in enumerate(faces):
        u = sum(loop[uv].uv.x for loop in face.loops) / len(face.loops)
        v = sum(loop[uv].uv.y for loop in face.loops) / len(face.loops)
        colour[k] = pixels[min(int(v % 1.0 * height), height - 1), min(int(u % 1.0 * width), width - 1)]
        centre[k] = face.calc_center_median()
    lo, hi = centre.min(axis=0), centre.max(axis=0)
    middle = ((np.abs(centre[:, 0] - (lo[0] + at[0] * (hi[0] - lo[0]))) < 0.2)
              & (np.abs(centre[:, 2] - (lo[2] + at[1] * (hi[2] - lo[2]))) < 0.2))
    if not middle.any():
        print("HOLE deja ouvert : aucune face au milieu du panneau")
        return
    if box:
        x0, x1, z0, z1 = lo[0] + box[0] - cell, hi[0] - box[1] + cell, lo[2] + box[2] - cell, hi[2] - box[3] + cell
        print(f"HOLE (donne) {x1 - x0:.2f} m de large, de {z0 - lo[2]:.2f} a {z1 - lo[2]:.2f} m du sol")
        return cut_hole(bm, side, x0, x1, z0, z1)
    pane = np.median(colour[middle], axis=0)
    alike = np.linalg.norm(colour - pane, axis=1) < tolerance
    # vue de face, la face la plus en avant de chaque cellule : fond ou non
    nx, nz = int(np.ceil((hi[0] - lo[0]) / cell)), int(np.ceil((hi[2] - lo[2]) / cell))
    front = np.full((nz, nx), np.inf)
    is_pane = np.zeros((nz, nx), dtype=bool)
    xs = lo[0] + (np.arange(nx) + 0.5) * cell
    zs = lo[2] + (np.arange(nz) + 0.5) * cell
    for k, face in enumerate(faces):
        pts = np.array([v.co for v in face.verts])
        i0, i1 = np.searchsorted(xs, pts[:, 0].min()), np.searchsorted(xs, pts[:, 0].max())
        j0, j1 = np.searchsorted(zs, pts[:, 2].min()), np.searchsorted(zs, pts[:, 2].max())
        i0, j0 = max(i0 - 1, 0), max(j0 - 1, 0)
        a, b, c = pts[0], pts[1], pts[2]
        det = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
        if abs(det) < 1e-12:
            continue
        px, pz = np.meshgrid(xs[i0:i1 + 1], zs[j0:j1 + 1])
        s = ((b[2] - c[2]) * (px - c[0]) + (c[0] - b[0]) * (pz - c[2])) / det
        t = ((c[2] - a[2]) * (px - c[0]) + (a[0] - c[0]) * (pz - c[2])) / det
        inside = (s >= -0.02) & (t >= -0.02) & (s + t <= 1.02) & (-side * centre[k, 1] < front[j0:j1 + 1, i0:i1 + 1])
        front[j0:j1 + 1, i0:i1 + 1][inside] = -side * centre[k, 1]
        is_pane[j0:j1 + 1, i0:i1 + 1][inside] = alike[k]
    i0, i1, j0, j1 = largest_rectangle(is_pane)
    x0, x1, z0, z1 = lo[0] + i0 * cell, lo[0] + i1 * cell, lo[2] + j0 * cell, lo[2] + j1 * cell
    if x1 - x0 < 0.4 or z1 - z0 < 0.5:
        sys.exit(f"--hole : ouverture introuvable ({x1 - x0:.2f} x {z1 - z0:.2f} m)")
    print(f"HOLE {x1 - x0:.2f} m de large, de {z0:.2f} a {z1:.2f} m du sol, a {x0 - lo[0]:.2f} m du bord")
    # coupe nette, une cellule plus loin : dans le bois du cadre, pour ne laisser aucun reste du fond
    x0, x1, z0, z1 = x0 - cell, x1 + cell, z0 - cell, z1 + cell
    cut_hole(bm, side, x0, x1, z0, z1)
    # une vitre aux coins arrondis depasse du rectangle : ce qui reste de la couleur du fond autour s'en va aussi
    near, left = 0.35, []
    for face in bm.faces:
        at = face.calc_center_median()
        if face.normal.y * side > 0.5 and x0 - near < at.x < x1 + near and z0 - near < at.z < z1 + near:
            u = sum(loop[uv].uv.x for loop in face.loops) / len(face.loops)
            v = sum(loop[uv].uv.y for loop in face.loops) / len(face.loops)
            shade = pixels[min(int(v % 1.0 * height), height - 1), min(int(u % 1.0 * width), width - 1)]
            if np.linalg.norm(shade - pane) < 2.2 * tolerance:
                left.append(face)
    bmesh.ops.delete(bm, geom=left, context="FACES")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])


def cut_hole(bm, side, x0, x1, z0, z1):
    """Retire les faces du rectangle et prolonge le bord du trou jusqu'au plan du milieu (l'embrasure)."""
    for at, normal in (((x0, 0.0, 0.0), (1.0, 0.0, 0.0)), ((x1, 0.0, 0.0), (1.0, 0.0, 0.0)),
                       ((0.0, 0.0, z0), (0.0, 0.0, 1.0)), ((0.0, 0.0, z1), (0.0, 0.0, 1.0))):
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=at, plane_no=normal)
    gone = []
    for face in bm.faces:
        at = face.calc_center_median()
        if x0 < at.x < x1 and z0 < at.z < z1:
            gone.append(face)
    bmesh.ops.delete(bm, geom=gone, context="FACES")
    edge = 0.002
    rim = [e for e in bm.edges if e.is_boundary and e.link_faces[0].normal.y * side > 0.5 and all(
        x0 - edge < v.co.x < x1 + edge and z0 - edge < v.co.z < z1 + edge and v.co.y * side > 0.004 for v in e.verts)]
    made = bmesh.ops.extrude_edge_only(bm, edges=rim)
    for item in made["geom"]:
        if isinstance(item, bmesh.types.BMVert):
            item.co.y = 0.0
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])


def main():
    args = parse()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=args.src)
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if not meshes:
        sys.exit("aucun maillage dans " + args.src)
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    for other in [o for o in bpy.context.scene.objects if o is not obj]:
        bpy.data.objects.remove(other)

    if args.align:
        # la plus petite rotation (45 degres au plus) qui range l'objet dans le plus petit rectangle au
        # sol : juste aussi pour un objet carre, et la face avant reste devant
        pts = world_points(obj)[:, :2]
        pts = pts[:: max(1, len(pts) // 20000)]
        best = None
        for angle in np.radians(np.arange(-45.0, 45.01, 0.25)):
            c, si = math.cos(angle), math.sin(angle)
            x = pts[:, 0] * c - pts[:, 1] * si
            y = pts[:, 0] * si + pts[:, 1] * c
            area = float(np.ptp(x) * np.ptp(y))
            if best is None or area < best[0]:
                best = (area, angle, float(np.ptp(x)), float(np.ptp(y)))
        apply_matrix(obj, Matrix.Rotation(best[1], 4, "Z"))
        if best[3] > best[2] * 1.05:
            apply_matrix(obj, Matrix.Rotation(math.radians(90.0), 4, "Z"))
    if args.tilt:
        apply_matrix(obj, Matrix.Rotation(math.radians(args.tilt), 4, "X"))
    if args.yaw:
        apply_matrix(obj, Matrix.Rotation(math.radians(args.yaw), 4, "Z"))

    pts = world_points(obj)
    lo, hi = pts.min(axis=0), pts.max(axis=0)
    if args.uniform:
        scale = args.length / (hi[0] - lo[0])
    else:
        scale = args.height / (hi[2] - lo[2])
    sx = scale
    if args.length:
        sx = args.length / (hi[0] - lo[0])
    center = (lo + hi) / 2
    apply_matrix(obj, Matrix.Translation((-center[0], -center[1], -lo[2])))
    sy = scale
    if args.depth:
        sy = args.depth / (hi[1] - lo[1])
    apply_matrix(obj, Matrix.Diagonal((sx, sy, scale, 1.0)))

    if args.body:
        # sous cette hauteur, le corps est plus court que le toit : il est etire jusqu'aux deux bouts
        # (la transition se fait sur 4 cm, cachee sous l'avant-toit)
        pts = world_points(obj)
        half = float(np.abs(pts[:, 0]).max())
        low = pts[(pts[:, 2] > 0.25 * args.body) & (pts[:, 2] < 0.9 * args.body)]
        gain = half / float(np.abs(low[:, 0]).max())
        for vert in obj.data.vertices:
            k = 1.0 + (gain - 1.0) * min(1.0, max(0.0, (args.body - vert.co.z) / 0.04))
            vert.co.x = min(half, max(-half, vert.co.x * k))
        obj.data.update()

    if args.keep_end:
        pts = world_points(obj)
        side = 1.0 if args.keep_end > 0.0 else -1.0
        at = side * (float(np.abs(pts[:, 0]).max()) - abs(args.keep_end))
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(at, 0.0, 0.0),
                               plane_no=(side, 0.0, 0.0), clear_inner=True)
        bm.to_mesh(obj.data)
        bm.free()

    if args.cut_below:
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0.0, 0.0, args.cut_below),
                               plane_no=(0.0, 0.0, 1.0), clear_inner=True)
        bm.to_mesh(obj.data)
        bm.free()
        apply_matrix(obj, Matrix.Translation((0.0, 0.0, -args.cut_below)))

    if args.clear_middle:
        above, half = args.clear_middle[0], args.clear_middle[1] / 2.0
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        side = args.clear_side
        gone = [f for f in bm.faces if f.calc_center_median().z > above and abs(f.calc_center_median().x) < half
                and (side == 0.0 or f.calc_center_median().y * side > 0.0)]
        bmesh.ops.delete(bm, geom=gone, context="FACES")
        bm.to_mesh(obj.data)
        bm.free()

    if args.cut_inside:
        half = args.cut_inside / 2.0
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        for at, normal in (((-half, 0.0, 0.0), (1.0, 0.0, 0.0)), ((half, 0.0, 0.0), (1.0, 0.0, 0.0)),
                           ((0.0, -half, 0.0), (0.0, 1.0, 0.0)), ((0.0, half, 0.0), (0.0, 1.0, 0.0))):
            bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=at, plane_no=normal)
        gone = []
        for face in bm.faces:
            at = face.calc_center_median()
            if abs(at.x) < half and abs(at.y) < half:
                gone.append(face)
        bmesh.ops.delete(bm, geom=gone, context="FACES")
        bm.to_mesh(obj.data)
        bm.free()

    if args.mirror:
        # panneau vu des deux cotes : la moitie avant (celle de l'image, cote -Y) remplace l'arriere,
        # que le generateur a invente
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0.0, 0.0, 0.0),
                               plane_no=(0.0, 1.0, 0.0), clear_inner=True)
        if args.hole:
            open_hole(obj, bm, args.hole_at or (0.5, 0.5), box=args.hole_box)
        bm.to_mesh(obj.data)
        bm.free()
        mirror = obj.modifiers.new("Mirror", "MIRROR")
        mirror.use_axis = (False, True, False)
        mirror.use_clip = True
        mirror.merge_threshold = 0.002
        bpy.ops.object.modifier_apply(modifier=mirror.name)

    if args.widen:
        half, factor, middle = args.widen[0] / 2.0, args.widen[1], args.widen[2]
        pts = world_points(obj)
        low, high = float(pts[:, 0].min()), float(pts[:, 0].max())
        for vertex in obj.data.vertices:
            x = vertex.co.x - middle
            if abs(x) <= half:
                vertex.co.x = x * factor
            elif x > 0.0:
                vertex.co.x = half * factor + (x - half) * (high - half * factor) / (high - middle - half)
            else:
                vertex.co.x = -half * factor + (x + half) * (-half * factor - low) / (middle - half - low)
        obj.data.update()

    obj.name = args.name or Path(args.dst).stem
    obj.data.name = obj.name
    for poly in obj.data.polygons:
        poly.use_smooth = True
    if args.two_sided:
        for material in obj.data.materials:
            if material:
                material.use_backface_culling = False

    pts = world_points(obj)
    dims = (pts.max(axis=0) - pts.min(axis=0)).tolist()
    Path(args.dst).parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=args.dst, export_format="GLB", export_apply=True,
                              export_tangents=True, export_yup=True, export_animations=False)
    info = {"size_x_m": round(float(dims[0]), 3), "depth_y_m": round(float(dims[1]), 3),
            "height_z_m": round(float(dims[2]), 3),
            "triangles": sum(len(p.vertices) - 2 for p in obj.data.polygons),
            "stretch_x": round(float(sx / scale), 3)}
    if args.info:
        Path(args.info).write_text(json.dumps(info, indent=2), encoding="utf-8")
    print("FINALIZE", json.dumps(info))


main()
