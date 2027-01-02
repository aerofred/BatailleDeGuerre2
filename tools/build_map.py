"""Ecrit les scenes des cartes (game/scenes/maps/<nom>.tscn, .bin et textures de sol) a partir des plans
releves dans BattleOfDuty (tools/plans/, ecrits par tools/dump_maps.sh).

Le plan donne les collisions telles quelles : blocs, pans de toit, cylindres, echelles, relief. L'habillage
est fait ici, bloc par bloc selon son style (materiaux PBR, modeles repris) ; il est provisoire.

    python tools/build_map.py            toutes les cartes
    python tools/build_map.py village    une seule
"""
import json
import math
import os
import struct
import sys

from PIL import Image, ImageFilter

from fetch_textures import MACRO, TAILLE as SIZES
from mapkit import L_SOLID, L_TERRAIN, Scene, f, vec3

HERE = os.path.dirname(os.path.abspath(__file__))
PLANS = os.path.join(HERE, "plans")
OUT = os.path.join(HERE, "..", "game", "scenes", "maps")
TEX = "res://assets/textures/"
BOD = "res://assets/models/bod/"
PORT = "res://assets/models/port/"
L_RAIL = 8                      # arrete les corps, pas les balles (garde-corps de la tour ronde)
NAMES = ["proving", "village", "airport", "harbor", "summit", "valley"]

# Sols : indice GroundType de BattleOfDuty -> (matiere Poly Haven, teinte, rugosite, part de jaunissement,
# part de la grande texture "vue d'avion" de la carte, qui fait varier la teinte sur des dizaines de metres)
GROUNDS = [
    ("forrest_ground_01", (0.46, 0.6, 0.32), 0.95, 0.5, 1.0) ,  # herbe
    ("gravel_floor_02", (0.8, 0.8, 0.8), 0.95, 0.0, 0.25),       # gravier
    ("asphalt_04", (0.6, 0.6, 0.62), 0.85, 0.0, 0.15),            # asphalte
    ("cobblestone_floor_08", (0.9, 0.9, 0.9), 0.8, 0.0, 0.0),    # pave
    ("grass_path_2", (0.78, 0.74, 0.66), 0.9, 0.0, 0.5),         # terre
    ("concrete_floor_worn_001", (0.8, 0.8, 0.8), 0.85, 0.0, 0.1),  # beton
    ("snow_02", (1.5, 1.52, 1.56), 0.8, 0.0, 0.6),               # neige (photographie grise : la teinte la blanchit)
    ("snow_01", (1.28, 1.3, 1.35), 0.7, 0.0, 0.3),               # piste damee
    ("rock_face_03", (0.95, 1.0, 1.08), 0.9, 0.0, 0.0),          # roche
]
SKY_SUN = 34.2         # azimut du soleil dans l'image du ciel, en degres a droite de son centre
# Sol des abords (OutskirtsGround) -> GroundType
OUTSKIRTS_GROUND = [0, 0, 0, 5, 6]


def mean_color(asset):
    """Couleur moyenne (lineaire) de la photographie d'une matiere."""
    image = Image.open(os.path.join(HERE, "..", "game", "assets", "textures", asset, asset + "_diff_2k.jpg")).convert("RGB").resize((64, 64), Image.BOX)
    total = [0.0, 0.0, 0.0]
    for pixel in list(image.getdata()):
        for i in range(3):
            c = pixel[i] / 255.0
            total[i] += c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    return [v / (64 * 64) for v in total]


def seed_of(box):
    """Hasard stable propre a un bloc."""
    v = int(box[0] * 73.1 + box[1] * 31.7 + box[2] * 191.3 + box[3] * 17.9 + box[5] * 57.3)
    return (v * 2654435761) & 0xFFFFFFFF


def gvec(p):
    """Point ou direction du plan -> Vector3 Godot."""
    return vec3(p[0], p[1], -p[2])


def gvecs(points):
    return "[" + ", ".join(gvec(p) for p in points) + "]"


def gbox(b):
    """Boite du plan -> (min, max) Godot."""
    return vec3(b[0], b[1], -b[5]), vec3(b[3], b[4], -b[2])


class Builder:
    def __init__(self, name):
        self.name = name
        with open(os.path.join(PLANS, name + ".json"), encoding="utf-8") as fh:
            self.plan = json.load(fh)
        with open(os.path.join(PLANS, name + ".bin"), "rb") as fh:
            self.raw = fh.read()
        self.s = Scene(name.capitalize(), "res://scripts/world/map_root.gd")
        self.b = self.plan["bounds"]
        self.big = self.b[3] - self.b[0] > 600
        self.chunk = 96.0
        self.night = bool(self.plan["night"])
        self.winter = bool(self.plan["winter"])
        self.boxes = {}          # (materiau, troncon) -> [(cx, cy, cz, sx, sy, sz, teinte)]
        self.round_meshes = {}
        self.trees = []          # (genre, x, y, z, lacet, taille) repere Godot
        self.buildings = self.plan["buildings"]
        self.solid_building = {}
        for bi, b in enumerate(self.buildings):
            for k in range(b["first"], b["first"] + b["count"]):
                self.solid_building[k] = bi
        t = self.plan["terrain"]
        self.heights = struct.unpack_from(f"<{int(t['nx']) * int(t['nz'])}f", self.raw, 0)
        self.hn = (int(t["nx"]), int(t["nz"]), t["cell"])
        self.outer = None
        self.water_level = self.plan["water"][0][4] if self.plan["water"] else None
        self.groups_made = set()
        self._materials()

    # --- Materiaux --------------------------------------------------------------
    def _materials(self):
        s = self.s
        vc = ["vertex_color_use_as_albedo = true"]
        common = {}
        if self.winter:
            common.update(snow=1.0, snow_tex=TEX + "snow_02/snow_02_diff_2k.jpg")
        if self.plan["wetness"] > 0:
            common["wet"] = min(1.0, self.plan["wetness"])
        rust = (0.3, 0.16, 0.08)

        def surf(key, asset, **kw):
            params = dict(common)
            params.update(kw)
            return s.surface(key, f"{TEX}{asset}/{asset}", SIZES[asset], **params)
        m = {}
        # Enduits du village : trois mains differentes, teintees par maison.
        m["plaster"] = surf("plaster", "painted_plaster_wall", grime=0.75, streaks=0.6, moss=0.3, macro=0.4, tint=(1.12, 1.1, 1.06))
        m["plaster_b"] = surf("plaster_b", "white_rough_plaster", grime=0.7, streaks=0.5, moss=0.35, macro=0.35)
        m["plaster_c"] = surf("plaster_c", "plastered_wall_04", grime=0.8, streaks=0.65, moss=0.3, macro=0.4, tint=(1.15, 1.12, 1.08))
        m["stone"] = surf("stone", "castle_wall_varriation", grime=0.45, streaks=0.3, moss=0.55, macro=0.3)
        m["stone_b"] = surf("stone_b", "stone_wall_04", grime=0.4, streaks=0.2, moss=0.6, macro=0.3)
        m["stone_block"] = surf("stone_block", "castle_wall_varriation", grime=0.45, streaks=0.2, moss=0.5, macro=0.3, bevel=0.03, edge_wear=0.3)
        for key, turn in (("tiles", False), ("tiles_t", True)):
            m[key] = surf(key, "clay_roof_tiles_02", grime=0.0, streaks=0.0, macro=0.5, relief=1.4, top_turn=turn, tint=(0.8, 0.72, 0.68))
        m["wood"] = surf("wood", "weathered_brown_planks", grime=0.45, streaks=0.25, macro=0.3, bevel=0.012, edge_wear=0.25)
        m["planks"] = surf("planks", "dark_wooden_planks", grime=0.2, streaks=0.0, macro=0.3)
        m["shutter"] = surf("shutter", "wood_shutter", grime=0.2, streaks=0.3, macro=0.35, bevel=0.01, edge_wear=0.6, neutral=0.85)
        m["door"] = surf("door", "wooden_garage_door", grime=0.5, streaks=0.1, macro=0.15, bevel=0.015, edge_wear=0.2)
        m["cobble"] = surf("cobble", "cobblestone_floor_08", grime=0.3, streaks=0.0, moss=0.3)
        # Beton, parpaing, brique.
        m["concrete"] = surf("concrete", "dirty_concrete", grime=0.6, streaks=0.6, macro=0.3, bevel=0.02, edge_wear=0.45)
        m["concrete_wall"] = surf("concrete_wall", "concrete_wall_008", grime=0.7, streaks=0.8, macro=0.3)
        m["blocks"] = surf("blocks", "concrete_brick_wall_001", grime=0.7, streaks=0.6, macro=0.3, bevel=0.02, edge_wear=0.3)
        m["brick"] = surf("brick", "factory_brick", grime=0.6, streaks=0.5, macro=0.3, bevel=0.02, edge_wear=0.3)
        m["floor"] = surf("floor", "concrete_floor_worn_001", grime=0.0, streaks=0.0, macro=0.35, bevel=0.02, edge_wear=0.3)
        m["hangar_floor"] = surf("hangar_floor", "hangar_concrete_floor", grime=0.0, streaks=0.0, macro=0.3, tint=(1.5, 1.5, 1.5))
        m["asphalt"] = surf("asphalt", "asphalt_04", grime=0.0, streaks=0.0)
        m["gravel"] = surf("gravel", "gravel_floor_02", grime=0.0, streaks=0.0)
        # Toles et aciers.
        for key, asset, tint in (("tole_a", "factory_wall", (1, 1, 1)), ("tole_b", "corrugated_iron_02", (1.25, 1.3, 1.4)),
                                 ("tole_c", "corrugated_iron", (1, 1, 1))):
            m[key] = surf(key, asset, grime=0.55, streaks=0.8, macro=0.3, grime_color=rust, tint=tint)
        for key, turn in (("tole_roof", False), ("tole_roof_t", True)):
            m[key] = surf(key, "corrugated_iron", grime=0.0, streaks=0.0, macro=0.45, top_turn=turn, tint=(0.8, 0.82, 0.85))
        m["shutter_metal"] = surf("shutter_metal", "painted_metal_shutter", grime=0.5, streaks=0.5, grime_color=rust)
        m["paint"] = surf("paint", "rusty_metal_02", grime=0.5, streaks=0.7, macro=0.25, grime_color=rust, metal=0.4, bevel=0.015, edge_wear=0.4)
        m["metal"] = surf("metal", "rusty_metal_sheet", grime=0.5, streaks=0.6, macro=0.3, grime_color=rust, bevel=0.015, edge_wear=0.5)
        m["metal_red"] = surf("metal_red", "rusty_metal_04", grime=0.4, streaks=0.5, macro=0.3, grime_color=rust, bevel=0.015)
        m["hull"] = surf("hull", "metal_plate_02", grime=0.3, streaks=0.7, macro=0.3, grime_color=rust)
        m["tread"] = surf("tread", "metal_plate", grime=0.0, streaks=0.0, macro=0.3, tint=(0.75, 0.78, 0.8))
        m["container"] = surf("container", "container_side", grime=0.4, streaks=0.6, grime_color=rust, bevel=0.02, edge_wear=0.5)
        # Nature.
        m["bark"] = surf("bark", "bark_brown_02", grime=0.3, streaks=0.0, moss=0.5, is_box=False)
        m["chalet"] = surf("chalet", "wood_plank_wall", grime=0.5, streaks=0.4, macro=0.3, tint=(1.35, 1.2, 1.05))
        m["deck"] = surf("deck", "wood_floor_deck", grime=0.0, streaks=0.0, macro=0.3)
        m["rock"] = surf("rock", "rock_face_03", grime=0.2, streaks=0.0, moss=0.0 if self.winter else 0.6, macro=0.4, is_box=False, relief=1.3)
        m["snow"] = surf("snow", "snow_02", grime=0.0, streaks=0.0, macro=0.12, tint=(1.5, 1.52, 1.56))
        m["hedge"] = surf("hedge", "leafy_grass", grime=0.0, streaks=0.0, macro=0.5, relief=1.6, tint=(0.55, 0.8, 0.45))
        m["round"] = surf("round", "dirty_concrete", grime=0.6, streaks=0.8, macro=0.3, is_box=False)
        m["round_paint"] = surf("round_paint", "rusty_metal_02", grime=0.5, streaks=0.8, macro=0.25, grime_color=rust, metal=0.4, is_box=False)
        m["steel"] = s.material("steel", None, color=(0.3, 0.31, 0.33), extra=["roughness = 0.45", "metallic = 0.8"] + vc)
        m["glass"] = s.material("glass", None, color=(0.1, 0.16, 0.2), extra=["roughness = 0.08", "metallic = 0.6"] + vc)
        m["pane"] = s.material("pane", None, color=(0.05, 0.07, 0.09), extra=["roughness = 0.06", "metallic = 0.85", "metallic_specular = 0.8"] + vc)
        m["mark"] = s.material("mark", None, color=(1, 1, 1), extra=["roughness = 0.8"] + vc)
        m["water"] = s.material("water", None, color=(0.05, 0.1, 0.12) if self.night else (0.12, 0.25, 0.27), extra=[
            "roughness = 0.06", "metallic = 0.3", "transparency = 1", "cull_mode = 2", "albedo_color = Color(%s, 0.86)" % (
                "0.03, 0.06, 0.08" if self.night else "0.1, 0.22, 0.24")])
        m["skyline"] = s.material("skyline", None, color=(0.03, 0.035, 0.045), extra=[
            "roughness = 0.9", "emission_enabled = true", f"emission_texture = {s.res('Texture2D', 'res://assets/fx/windows.png')}",
            "emission_energy_multiplier = 1.6", "uv1_triplanar = true", "uv1_world_triplanar = true",
            "uv1_scale = Vector3(0.018, 0.018, 0.018)", "disable_fog = true"])
        m["lamp"] = s.material("lamp", None, color=(1, 0.9, 0.7), extra=[
            "emission_enabled = true", "emission = Color(1, 0.85, 0.6, 1)", "emission_energy_multiplier = 6.0"])
        self.m = m

    # --- Boites visibles (reunies par materiau en MultiMesh) -----------------------
    def box(self, material, cx, cy, cz, sx, sy, sz, tint=(1, 1, 1), top=None):
        """Boite visible, cotes du plan (z BoD). `top` : le haut de l'ouvrage dont elle fait partie (coulures)."""
        if sx <= 0 or sy <= 0 or sz <= 0:
            return
        key = (material, (int(cx // self.chunk), int(cz // self.chunk)) if self.big else (0, 0), "box")
        self.boxes.setdefault(key, []).append((cx, cy, -cz, sx, sy, sz, tint, self.extra(cx, cy, cz, sy, top)))

    def extra(self, cx, cy, cz, sy, top=None):
        """Donnee libre d'une instance pour shaders/surface.gdshader : sol a son pied, haut de l'ouvrage, hasard, 1."""
        foot = self.outer_h(cx, cz)
        if self.water_level is not None and foot < self.water_level - 0.5:
            foot = self.water_level          # sur l'eau (navire, quai) : le pied est la flottaison
        rnd = ((int(cx * 7.31 + cz * 3.17 + cy * 1.93) * 2654435761) & 0xFFFF) / 65535.0
        return (foot, cy + sy / 2 if top is None else top, rnd, 1.0)

    def round(self, material, cx, cy, cz, radius, height, tint=(1, 1, 1), shape="cyl"):
        key = (material, (0, 0), shape)
        self.boxes.setdefault(key, []).append((cx, cy, -cz, radius * 2, height, radius * 2, tint, self.extra(cx, cy, cz, height)))

    def shape(self, material, shape, cx, cy, cz, sx, sy, sz, tint=(1, 1, 1)):
        """Boule ou cone (cotes du plan)."""
        self.boxes.setdefault((material, (0, 0), shape), []).append((cx, cy, -cz, sx, sy, sz, tint, self.extra(cx, cy, cz, sy)))

    def sbox(self, material, b, tint=(1, 1, 1), grow=0.0, top=None):
        self.box(material, (b[0] + b[3]) / 2, (b[1] + b[4]) / 2, (b[2] + b[5]) / 2,
                 b[3] - b[0] + grow, b[4] - b[1] + grow, b[5] - b[2] + grow, tint, top)

    def flush_boxes(self):
        s = self.s
        unit = s.subres("BoxMesh", "unit_box", ["size = Vector3(1, 1, 1)"])
        cyl = s.subres("CylinderMesh", "unit_cyl", ["top_radius = 0.5", "bottom_radius = 0.5", "height = 1.0", "radial_segments = 24", "rings = 1"])
        ball = s.subres("SphereMesh", "unit_ball", ["radius = 0.5", "height = 1.0", "radial_segments = 16", "rings = 8"])
        cone = s.subres("CylinderMesh", "unit_cone", ["top_radius = 0.0", "bottom_radius = 0.5", "height = 1.0", "radial_segments = 4", "rings = 1"])
        s.group("Dress")
        n = 0
        for (material, _chunk, shape), items in sorted(self.boxes.items(), key=lambda kv: str(kv[0])):
            n += 1
            buf = []
            for cx, cy, cz, sx, sy, sz, tint, extra in items:
                buf += [sx, 0, 0, cx, 0, sy, 0, cy, 0, 0, sz, cz, tint[0], tint[1], tint[2], 1, *extra]
            mesh = {"box": unit, "cyl": cyl, "ball": ball, "cone": cone}[shape]
            mm = s.subres("MultiMesh", f"mm{n}", ["transform_format = 1", "use_colors = true", "use_custom_data = true",
                                                  f"instance_count = {len(items)}",
                                                  f"mesh = {mesh}", "buffer = PackedFloat32Array(" + ", ".join(f(v) for v in buf) + ")"])
            props = [f"multimesh = {mm}", f"material_override = {self.m[material]}"]
            if material in ("mark", "water", "skyline"):
                props.append("cast_shadow = 0")
            s.node(f"{material.capitalize()}{n}", "MultiMeshInstance3D", "Dress", props)

    # --- Collisions ----------------------------------------------------------------
    def collisions(self):
        s = self.s
        s.node("Solids", "StaticBody3D", ".", [f"collision_layer = {L_SOLID}", "collision_mask = 0"], groups=["nav_source"])
        s.node("Rails", "StaticBody3D", ".", [f"collision_layer = {L_RAIL}", "collision_mask = 0"])
        for i, b in enumerate(self.plan["solids"]):
            style = b[6]
            sx, sy, sz = b[3] - b[0], b[4] - b[1], b[5] - b[2]
            pos = vec3((b[0] + b[3]) / 2, (b[1] + b[4]) / 2, -(b[2] + b[5]) / 2)
            parent = "Rails" if style == "tower_rail" else "Solids"
            if style in ("fuel_tank", "station_tower"):
                r = min(sx, sz) / 2
                shape = s.subres("CylinderShape3D", f"cyl:{f(r)}:{f(sy)}", [f"height = {f(sy)}", f"radius = {f(r)}"])
            else:
                shape = s.subres("BoxShape3D", f"box:{f(sx)}:{f(sy)}:{f(sz)}", [f"size = {vec3(sx, sy, sz)}"])
            s.node(f"S{i}", "CollisionShape3D", parent, [f"position = {pos}", f"shape = {shape}"])
        # Pans de toit : un volume convexe entre la base et le plan incline.
        for i, sl in enumerate(self.plan["slopes"]):
            x0, z0, x1, z1, base, low, high, rise = sl
            pts = []
            for x, z in ((x0, z0), (x1, z0), (x1, z1), (x0, z1)):
                t = {0: (x - x0) / (x1 - x0), 1: (x1 - x) / (x1 - x0), 2: (z - z0) / (z1 - z0), 3: (z1 - z) / (z1 - z0)}[int(rise)]
                pts += [(x, base, z), (x, low + (high - low) * t, z)]
            pts = [p for k, p in enumerate(pts) if p not in pts[:k]]
            shape = s.subres("ConvexPolygonShape3D", f"slope{i}", [
                "points = PackedVector3Array(" + ", ".join(f"{f(x)}, {f(y)}, {f(-z)}" for x, y, z in pts) + ")"])
            s.node(f"Slope{i}", "CollisionShape3D", "Solids", [f"shape = {shape}"])

    # --- Habillage des pans de toit ----------------------------------------------------
    def slopes(self):
        s = self.s
        s.group("Roofs")
        for sl in self.plan["slopes"]:
            x0, z0, x1, z1, base, low, high, rise = sl
            rise = int(rise)
            cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
            # Materiau selon le batiment que le pan couvre.
            # Les rangs de tuiles et les ondes de tole suivent la pente : la projection du dessus tourne avec elle.
            kind = self.building_kind_at(cx, cz)
            mat = ("tole_roof" if kind in (2, 3, 5) else "tiles") + ("_t" if rise < 2 else "")
            if low > base + 0.01:
                self.box({0: "plaster", 4: "chalet"}.get(kind, "concrete_wall"), cx, (base + low) / 2, cz, x1 - x0, low - base, z1 - z0)
            run, width = (x1 - x0, z1 - z0) if rise < 2 else (z1 - z0, x1 - x0)
            h = high - low
            if h <= 0.005:
                continue
            mesh = s.subres("PrismMesh", f"prism:{f(run)}:{f(h)}:{f(width)}", ["left_to_right = 1.0", f"size = {vec3(run, h, width)}"])
            # Le prisme monte vers +x ; on le tourne vers le bord haut (z du plan inverse).
            angle = {0: 0.0, 1: math.pi, 2: math.pi / 2, 3: -math.pi / 2}[rise]
            props = [f"position = {vec3(cx, low + h / 2, -cz)}", f"mesh = {mesh}", f"surface_material_override/0 = {self.m[mat]}"]
            if angle:
                props.append(f"rotation = {vec3(0, angle, 0)}")
            s.node(s.unique("Pan"), "MeshInstance3D", "Roofs", props)

    def building_kind_at(self, x, z):
        for b in self.buildings:
            bb = b["box"]
            if bb[0] - 0.6 <= x <= bb[3] + 0.6 and bb[2] - 0.6 <= z <= bb[5] + 0.6:
                return b["kind"]
        return -1

    # --- Habillage des blocs ----------------------------------------------------------
    def dress(self):
        s = self.s
        s.group("Props")
        plan = self.plan
        fountain_done = False
        crate = BOD + "crate.glb"
        containers = [PORT + "container_red.glb", PORT + "container_blue.glb", PORT + "container_green.glb"]
        car_tints = [(0.75, 0.1, 0.08), (0.12, 0.2, 0.5), (0.8, 0.8, 0.78), (0.1, 0.1, 0.11), (0.5, 0.52, 0.5), (0.2, 0.35, 0.2)]
        house_tints = [(1.0, 0.93, 0.78), (1.0, 0.84, 0.62), (1.02, 1.0, 0.95), (0.98, 0.8, 0.7), (1.0, 0.9, 0.68), (0.88, 0.9, 0.86),
                       (1.0, 0.86, 0.76), (0.95, 0.88, 0.8)]
        box_tints = [(0.62, 0.2, 0.16), (0.18, 0.32, 0.55), (0.2, 0.45, 0.3), (0.7, 0.55, 0.15), (0.5, 0.5, 0.52)]
        plasters = ["plaster", "plaster_b", "plaster_c"]
        for i, b in enumerate(plan["solids"]):
            style = b[6]
            sx, sy, sz = b[3] - b[0], b[4] - b[1], b[5] - b[2]
            cx, cy, cz = (b[0] + b[3]) / 2, (b[1] + b[4]) / 2, (b[2] + b[5]) / 2
            seed = seed_of(b)
            bi = self.solid_building.get(i, -1)
            kind = self.buildings[bi]["kind"] if bi >= 0 else -1
            btint = house_tints[(bi * 7 + 3) % len(house_tints)] if bi >= 0 else (1, 1, 1)
            if style == "auto":
                if sy < 2.5:
                    style = "crate"
                elif min(sx, sz) <= 2.5 and sy <= 4:
                    self.sbox("concrete", b)
                    continue
                elif sy >= 10 and max(sx, sz) <= 6:
                    self.sbox("concrete_wall", b)
                    self.box("floor", cx, b[4] + 0.06, cz, sx + 0.3, 0.12, sz + 0.3)
                    continue
                else:
                    # Batiment ferme du terrain d'essai : parpaing, brique ou tole, sur un soubassement, sous une dalle.
                    mat, tint = [("blocks", (1, 1, 1)), ("brick", (1, 1, 1)), ("tole_b", (1, 1, 1))][seed % 3]
                    self.sbox(mat, b, tint)
                    self.box("floor", cx, b[4] + 0.08, cz, sx + 0.36, 0.16, sz + 0.36)
                    self.box("concrete", cx, b[1] + 0.22, cz, sx + 0.12, 0.44, sz + 0.12)
                    self.block_details(b, seed)
                    continue
            if style == "crate":
                nx, ny, nz = max(1, round(sx / 1.2)), max(1, round(sy / 1.2)), max(1, round(sz / 1.2))
                for ix in range(nx):
                    for iy in range(ny):
                        for iz in range(nz):
                            turn = 90.0 * ((seed >> ((ix * 7 + iy * 3 + iz * 5) % 24)) & 3)
                            s.model("Props", crate, b[0] + (ix + 0.5) * sx / nx, b[1] + iy * sy / ny, b[2] + (iz + 0.5) * sz / nz, turn,
                                    (sx / nx / 1.2, sy / ny / 1.2, sz / nz / 1.2), "Crate")
            elif style == "container":
                long_x = sx >= sz
                length, width = (sx, sz) if long_x else (sz, sx)
                if 5.0 < length < 7.5 and 1.8 < sy < 3.4:
                    s.model("Props", containers[seed % 3], cx, b[1], cz, 0.0 if long_x else 90.0, (length / 6.06, sy / 2.59, width / 2.44), "Container")
                elif 10.0 < length < 14.0 and 1.8 < sy < 3.4:
                    for k in (-0.25, 0.25):
                        ox, oz = (k * length, 0) if long_x else (0, k * length)
                        s.model("Props", containers[seed % 3], cx + ox, b[1], cz + oz, 0.0 if long_x else 90.0,
                                (length / 2 / 6.06, sy / 2.59, width / 2.44), "Container")
                else:
                    self.sbox("container", b, box_tints[seed % len(box_tints)])
            elif style == "barrier":
                long_x = sx >= sz
                length, width = (sx, sz) if long_x else (sz, sx)
                if sy < 1.3 and width < 1.0:
                    count = max(1, round(length / 2.5))
                    for k in range(count):
                        off = (k + 0.5) * length / count - length / 2
                        s.model("Props", PORT + "jersey_barrier.glb", cx + (off if long_x else 0), b[1], cz + (0 if long_x else off),
                                0.0 if long_x else 90.0, (length / count / 2.5, sy / 0.85, width / 0.64), "Barrier")
                else:
                    self.sbox("concrete", b)
            elif style == "car":
                long_x = sx >= sz
                length, width = (sx, sz) if long_x else (sz, sx)
                yaw = (90.0 if long_x else 0.0) + (180.0 if seed % 2 else 0.0)
                s.model("Props", BOD + "pickup.glb", cx, b[1] - 0.29 * sy / 1.82, cz, yaw, (width / 2.12, sy / 1.82, length / 4.4), "Car")
            elif style == "pallet":
                s.model("Props", PORT + "pallet_stack.glb", cx, b[1], cz, 0.0 if sx >= sz else 90.0,
                        (max(sx, sz) / 1.88, sy / 1.5, min(sx, sz) / 1.42), "Pallet")
            elif style == "fountain":
                if not fountain_done and sy <= 1.0 and abs(sx - sz) < 0.01:
                    fountain_done = True
                    s.model("Props", BOD + "fountain.glb", cx, b[1], cz, 0.0, (5.0 / 3.0, 1.6 / 1.79, 5.0 / 3.0), "Fountain")
            elif style == "stall":
                long_x = sx >= sz
                front_yaw = (180.0 if cz > 0 else 0.0) if long_x else (-90.0 if cx > 0 else 90.0)
                s.model("Props", BOD + ("market_stall_a.glb" if long_x else "market_stall_b.glb"), cx, b[1], cz, front_yaw,
                        (max(sx, sz) / 3.2, sy / 1.1, -min(sx, sz) / 1.4), "Stall")
            elif style == "hay":
                long_x = sx >= sz
                long_side, short_side = max(sx, sz), min(sx, sz)
                for layer in range(2):
                    for k in range(3):
                        off = long_side * (k - 1) / 3.0
                        s.model("Props", BOD + "hay_bale.glb", cx + (off if long_x else 0), b[1] + sy * 0.5 * layer, cz + (0 if long_x else off),
                                90.0 if long_x else 0.0, (short_side / 1.22, sy / (2 * 0.51), long_side / (3 * 0.5)), "Hay")
            elif style == "cart":
                long_x = sx >= sz
                sc = max(sx, sz) / 2.8
                s.model("Props", BOD + "cart.glb", cx, b[1], cz, (90.0 if long_x else 0.0) + (180.0 if seed % 2 else 0.0), (sc, sc, -sc), "Cart")
            elif style == "tree":
                sc = 0.95 + 0.05 * (seed % 5)
                self.trees.append((1 + (seed // 5) % 2, cx, b[1], -cz, (seed % 628) * 0.01, sc))
            elif style == "pine":
                self.round("bark", cx, cy, cz, min(sx, sz) / 2, sy, (0.75, 0.7, 0.65))
                self.trees.append((0, cx, b[1], -cz, (seed % 628) * 0.01, sy))
            elif style == "boulder":
                self.shape("rock", "ball", cx, b[1] + sy * 0.42, cz, sx * 1.25, sy * 1.25, sz * 1.25,
                           (0.95, 1.0, 1.1) if self.winter else (1, 1, 1))
            elif style in ("fuel_tank", "station_tower"):
                r = min(sx, sz) / 2
                if style == "fuel_tank":
                    self.round("round_paint", cx, cy, cz, r, sy, (0.9, 0.91, 0.88))
                    self.round("steel", cx, b[4] + 0.04, cz, r * 1.02, 0.08)
                    self.round("round", cx, b[1] + 0.12, cz, r * 1.06, 0.24)
                else:
                    self.round("round", cx, cy, cz, r, sy, (0.9, 0.92, 0.95))
            elif style == "radome":
                self.shape("round_paint", "ball", cx, cy, cz, sx, sy, sz, (1.0, 1.0, 1.02))
            elif style == "house":
                self.sbox(plasters[seed % 3], b, house_tints[seed % len(house_tints)])
                self.box("stone", cx, b[1] + 0.3, cz, sx + 0.12, 0.6, sz + 0.12, (0.85, 0.83, 0.8), top=b[1] + 0.6)
                self.house_details(b, seed)
            elif style in ("church", "tower", "wall", "bridge", "stone_wall"):
                self.sbox("stone" if style != "stone_wall" else "stone_b", b, (1, 1, 1) if style != "bridge" else (0.85, 0.85, 0.85))
                if style == "wall":                      # chaperon de pierres plates
                    self.box("stone_block", cx, b[4] + 0.05, cz, sx + 0.1, 0.1, sz + 0.1, (0.8, 0.8, 0.78))
            elif style == "pillar":
                self.sbox("stone_block", b)
            elif style == "step":
                self.sbox("wood" if bi >= 0 or self.inside_building(cx, cz) else "stone_block", b, (0.85, 0.8, 0.75) if bi >= 0 else (1, 1, 1))
            elif style == "hall_roof":
                self.sbox("wood", b, (0.7, 0.6, 0.5))
            elif style == "house_wall":
                btop = self.buildings[bi]["box"][4] if bi >= 0 else None
                if kind == 0:
                    self.sbox(plasters[bi % 3], b, btint, top=btop)
                elif kind == 1:
                    self.sbox("concrete_wall", b, (1.05, 1.05, 1.03), top=btop)
                elif kind == 2:
                    self.sbox(["tole_a", "tole_b", "tole_c"][bi % 3], b, top=btop)
                elif kind == 3:
                    self.sbox("paint", b, (0.92, 0.93, 0.9), top=btop)
                elif kind == 4:
                    self.sbox("chalet", b, top=btop)
                else:
                    self.sbox("concrete_wall", b, (0.92, 0.95, 1.0), top=btop)
                self.plinth(b, kind)
            elif style == "floor":
                if kind in (0, 4, -1):
                    self.sbox("planks", b, (1.25, 1.15, 1.05))
                else:
                    self.sbox("tread" if kind == 3 else "hangar_floor", b)
            elif style == "roof":
                if kind == 2:
                    self.sbox("tole_roof", b)
                elif kind == 3:
                    self.sbox("paint", b, (0.85, 0.86, 0.83))
                else:
                    self.sbox("floor", b, (0.9, 0.88, 0.85))
            elif style in ("ladder", "railing", "stair_rail", "tower_rail", "snow_fence", "radar", "lamppost", "mast", "pylon"):
                if style == "lamppost":
                    self.round("steel", cx, cy, cz, 0.09, sy, (0.6, 0.6, 0.6))
                    self.box("steel", cx, b[4] + 0.08, cz, 0.5, 0.14, 0.3, (0.5, 0.5, 0.5))
                elif style in ("mast", "pylon"):
                    self.lattice(b)
                else:
                    self.sbox("steel", b, (0.75, 0.76, 0.78) if style != "ladder" else (0.5, 0.5, 0.5))
            elif style == "radio_mast":
                self.sbox("concrete", b)
            elif style == "deck":
                self.sbox("deck", b)
            elif style in ("desk", "cabin_desk", "woodpile"):
                self.sbox("wood" if style != "woodpile" else "bark", b, (0.9, 0.8, 0.7))
            elif style == "bunk":
                self.sbox("paint", b, (0.38, 0.44, 0.32))
            elif style == "column":
                self.sbox("concrete", b, (1.05, 1.05, 1.03))
            elif style == "control_tower":
                self.sbox("concrete_wall", b, (1.02, 1.02, 1.0))
            elif style == "tower_cab":
                self.sbox("glass", b)
                self.box("concrete", cx, b[4] + 0.15, cz, sx + 0.8, 0.3, sz + 0.8)
                self.box("concrete", cx, b[1] + 0.15, cz, sx + 0.8, 0.3, sz + 0.8)
            elif style == "hedge":
                self.box("stone_b", cx, b[1] + 0.3, cz, sx, 0.6, sz)
                self.box("hedge", cx, (b[1] + 0.6 + b[4]) / 2, cz, sx, sy - 0.6, sz)
            elif style == "fence":
                self.fence(b)
            elif style == "ship_hull":
                # Coque : noire au-dessus de la flottaison, rouge en dessous.
                water = plan["water"][0][4] if plan["water"] else 0.0
                black = (0.42, 0.44, 0.5)
                if b[1] < water < b[4]:
                    self.box("metal_red", cx, (b[1] + water) / 2, cz, sx, water - b[1], sz, (0.9, 0.5, 0.45))
                    self.box("hull", cx, (water + b[4]) / 2, cz, sx, b[4] - water, sz, black)
                else:
                    self.sbox("hull" if b[1] >= water else "metal_red", b, black if b[1] >= water else (0.9, 0.5, 0.45))
            elif style == "ship_bow":
                self.sbox("hull", b, (0.42, 0.44, 0.5))
            elif style == "ship_deck":
                self.sbox("tread", b, (0.55, 0.65, 0.58))
            elif style == "gangway":
                self.sbox("tread", b)
            elif style in ("machinery", "machine"):
                self.sbox("paint" if style == "machinery" else "metal", b, (0.45, 0.6, 0.5) if style == "machinery" else (1, 1, 1))
            elif style == "crane":
                self.sbox("paint", b, (1.0, 0.72, 0.12))
            elif style == "bollard":
                self.round("steel", cx, cy, cz, min(sx, sz) / 2, sy, (0.25, 0.25, 0.25))
            elif style == "quay_edge":
                self.sbox("concrete", b, (0.8, 0.8, 0.8))
            elif style == "wagon":
                self.sbox("metal", b, [(0.75, 0.32, 0.25), (0.42, 0.5, 0.42), (0.62, 0.58, 0.52)][seed % 3])
            elif style == "chalet_house":
                self.sbox("chalet", b)
                self.box("stone_b", cx, b[1] + 0.35, cz, sx + 0.12, 0.7, sz + 0.12, top=b[1] + 0.7)
                self.house_details(b, seed, chalet=True)
            elif style == "aircraft":
                pass        # dessine en entier (aircraft)
            else:
                self.sbox("concrete", b)

    def inside_building(self, x, z):
        return self.building_kind_at(x, z) >= 0

    def lattice(self, b):
        """Mat ou pylone en treillis : quatre montants et des ceintures."""
        sx, sz = b[3] - b[0], b[5] - b[2]
        t = max(0.08, min(sx, sz) * 0.08)
        for x in (b[0] + t / 2, b[3] - t / 2):
            for z in (b[2] + t / 2, b[5] - t / 2):
                self.box("steel", x, (b[1] + b[4]) / 2, z, t, b[4] - b[1], t, (0.8, 0.8, 0.82))
        y = b[1] + 2.0
        while y < b[4]:
            self.box("steel", (b[0] + b[3]) / 2, y, b[2] + t / 2, sx, t * 0.7, t * 0.7, (0.8, 0.8, 0.82))
            self.box("steel", (b[0] + b[3]) / 2, y, b[5] - t / 2, sx, t * 0.7, t * 0.7, (0.8, 0.8, 0.82))
            self.box("steel", b[0] + t / 2, y, (b[2] + b[5]) / 2, t * 0.7, t * 0.7, sz, (0.8, 0.8, 0.82))
            self.box("steel", b[3] - t / 2, y, (b[2] + b[5]) / 2, t * 0.7, t * 0.7, sz, (0.8, 0.8, 0.82))
            y += 3.0

    def fence(self, b):
        """Cloture des limites : mur de beton prefabrique (modele repris), par travees."""
        sx, sz = b[3] - b[0], b[5] - b[2]
        along_x = sx >= sz
        length = sx if along_x else sz
        if length > 700:                 # trop long pour des travees : un simple mur
            self.sbox("concrete", b)
            return
        seg = 4.14
        count = max(1, int(length / seg))
        h = min(b[4] - b[1], 3.2)
        for k in range(count):
            t = (k + 0.5) * length / count
            x = b[0] + t if along_x else (b[0] + b[3]) / 2
            z = (b[2] + b[5]) / 2 if along_x else b[2] + t
            y = self.ground(x, z)
            self.s.model("Props", PORT + "port_wall.glb", x, y, z, 0.0 if along_x else 90.0, (length / count / seg, h / 2.5, 1.0), "Wall")

    def fbox(self, material, b, face, along, y, out, width, height, thick, tint=(1, 1, 1), top=None):
        """Boite posee sur une facade de `b` : face 0 (x min), 1 (x max), 2 (z min), 3 (z max) ; `along` : cote le long
        de la facade (z pour les faces 0 et 1, x sinon) ; `out` : ce dont son milieu depasse du mur."""
        if face == 0:
            self.box(material, b[0] - out, y, along, thick, height, width, tint, top)
        elif face == 1:
            self.box(material, b[3] + out, y, along, thick, height, width, tint, top)
        elif face == 2:
            self.box(material, along, y, b[2] - out, width, height, thick, tint, top)
        else:
            self.box(material, along, y, b[5] + out, width, height, thick, tint, top)

    def window(self, b, face, along, y0, y1, half, paint, stone="stone_block", closed=False, shutters=True, pane=True):
        """Fenetre posee sur une facade : vitre sombre, chassis a petits bois, appui et linteau, volets."""
        top = b[4]
        ym, h, w = (y0 + y1) / 2, y1 - y0, half * 2
        frame = (0.92, 0.9, 0.85)
        if pane:
            if closed:
                self.fbox("shutter", b, face, along, ym, 0.03, w, h, 0.05, paint, top)
            else:
                self.fbox("pane", b, face, along, ym, 0.012, w, h, 0.03)
                for side in (-1, 1):
                    self.fbox("wood", b, face, along + side * (half - 0.03), ym, 0.03, 0.06, h, 0.05, frame, top)
                self.fbox("wood", b, face, along, y1 - 0.03, 0.03, w, 0.06, 0.05, frame, top)
                self.fbox("wood", b, face, along, y0 + 0.03, 0.03, w, 0.06, 0.05, frame, top)
                self.fbox("wood", b, face, along, ym, 0.028, 0.035, h, 0.04, frame, top)
                self.fbox("wood", b, face, along, y0 + h * 0.62, 0.028, w, 0.035, 0.04, frame, top)
        self.fbox(stone, b, face, along, y0 - 0.05, 0.06, w + 0.24, 0.1, 0.14, (0.9, 0.9, 0.88), top)
        self.fbox(stone, b, face, along, y1 + 0.09, 0.03, w + 0.3, 0.18, 0.08, (0.9, 0.9, 0.88), top)
        if shutters and not closed:
            for side in (-1, 1):
                self.fbox("shutter", b, face, along + side * (half * 1.5 + 0.02), ym, 0.035, half, h, 0.045, paint, top)

    def door(self, b, face, along, y0, width, height, paint, stone="stone_block", material="door"):
        """Porte pleine posee sur une facade, son encadrement et son seuil."""
        top = b[4]
        self.fbox(material, b, face, along, y0 + height / 2, 0.025, width, height, 0.06, paint, top)
        for side in (-1, 1):
            self.fbox(stone, b, face, along + side * (width / 2 + 0.09), y0 + height / 2 + 0.05, 0.04, 0.18, height + 0.1, 0.1, (0.9, 0.9, 0.88), top)
        self.fbox(stone, b, face, along, y0 + height + 0.11, 0.04, width + 0.36, 0.22, 0.1, (0.9, 0.9, 0.88), top)
        self.fbox(stone, b, face, along, y0 + 0.04, 0.16, width + 0.3, 0.08, 0.34, (0.85, 0.85, 0.83), top)

    def house_details(self, b, seed, chalet=False):
        """Maison fermee : fenetres, volets et portes poses sur les facades (sans collision)."""
        sx, sz = b[3] - b[0], b[5] - b[2]
        colors = [(0.36, 0.55, 0.4), (0.4, 0.5, 0.72), (0.7, 0.32, 0.25), (0.62, 0.55, 0.42), (0.75, 0.72, 0.62), (0.3, 0.42, 0.45)]
        paint = colors[seed % len(colors)] if not chalet else (0.55, 0.4, 0.3)
        stone = "stone_block" if not chalet else "wood"
        height = b[4] - b[1]
        door_face = (seed >> 3) % 4
        if (sz if door_face < 2 else sx) < 2.4:
            door_face = (door_face + 2) % 4 if (sz if (door_face + 2) % 4 < 2 else sx) >= 2.4 else (door_face + 1) % 4
        for face in range(4):
            length = sz if face < 2 else sx
            start = b[2] if face < 2 else b[0]
            count = max(1, int(length / 3.0))
            if length < 1.8:
                continue
            door_k = (seed >> 5) % count if face == door_face else -1
            for k in range(count):
                a = start + (k + 0.5) * length / count
                for floor, (y0, y1) in enumerate(((0.95, 2.15), (3.75, 4.95), (6.5, 7.6))):
                    if y1 + 0.45 > height:
                        continue
                    if floor == 0 and k == door_k:
                        self.door(b, face, a, b[1] + 0.02, 1.05, 2.12, (0.8 + paint[0] * 0.5, 0.8 + paint[1] * 0.5, 0.8 + paint[2] * 0.5), stone)
                        continue
                    closed = ((seed >> (k + floor * 3 + face * 5) % 20) & 7) == 0
                    self.window(b, face, a, b[1] + y0, b[1] + y1, 0.48, paint, stone, closed)

    def block_details(self, b, seed):
        """Batiment ferme du terrain d'essai : une porte de service en acier et un rideau metallique."""
        sx, sz = b[3] - b[0], b[5] - b[2]
        face = seed % 4
        length = sz if face < 2 else sx
        if length < 3.0 or b[4] - b[1] < 2.6:
            return
        start = b[2] if face < 2 else b[0]
        grey = (0.9, 0.9, 0.9)
        self.fbox("paint", b, face, start + length * 0.25, b[1] + 1.03, 0.02, 0.95, 2.06, 0.05, (0.45, 0.5, 0.55))
        self.fbox("concrete", b, face, start + length * 0.25, b[1] + 2.14, 0.04, 1.2, 0.16, 0.1, grey)
        if length > 6.5 and b[4] - b[1] > 3.4:
            self.fbox("shutter_metal", b, face, start + length * 0.68, b[1] + 1.5, 0.02, 2.8, 3.0, 0.05)
            self.fbox("concrete", b, face, start + length * 0.68, b[1] + 3.1, 0.05, 3.1, 0.2, 0.12, grey)

    def plinth(self, b, kind):
        """Soubassement au pied d'un pan de mur qui touche le sol."""
        sx, sy, sz = b[3] - b[0], b[4] - b[1], b[5] - b[2]
        cx, cz = (b[0] + b[3]) / 2, (b[2] + b[5]) / 2
        if sy < 1.2 or b[1] - self.outer_h(cx, cz) > 0.35 or kind == 3:
            return
        mat, h, tint = {0: ("stone", 0.55, (0.85, 0.83, 0.8)), 4: ("stone_b", 0.6, (1, 1, 1))}.get(kind, ("concrete", 0.4, (0.85, 0.85, 0.85)))
        self.box(mat, cx, b[1] + h / 2, cz, sx + 0.07, h, sz + 0.07, tint, top=b[1] + h)

    def openings(self):
        """Encadrements des portes et des fenetres des batiments ouverts (sans collision)."""
        shutter_colors = [(0.36, 0.55, 0.4), (0.4, 0.5, 0.72), (0.7, 0.32, 0.25), (0.62, 0.55, 0.42)]
        for bi, b in enumerate(self.buildings):
            bb = b["box"]
            kind = b["kind"]
            tint = (0.55, 0.48, 0.42) if kind in (0, 4) else (0.2, 0.22, 0.25)
            mat = "wood" if kind in (0, 4) else "steel"
            for face, along, half, bottom, top, door, _lamp in b["openings"]:
                face = int(face)
                y0 = bottom if kind == 3 else bb[1] + bottom
                y1 = top if kind == 3 else bb[1] + top
                t = 0.07
                for side in (-1, 1):
                    if face < 2:
                        x = bb[0] if face == 0 else bb[3]
                        self.box(mat, x, (y0 + y1) / 2, along + side * (half + t / 2), 0.34, y1 - y0, t, tint)
                    else:
                        z = bb[2] if face == 2 else bb[5]
                        self.box(mat, along + side * (half + t / 2), (y0 + y1) / 2, z, t, y1 - y0, 0.34, tint)
                if face < 2:
                    x = bb[0] if face == 0 else bb[3]
                    self.box(mat, x, y1 + t / 2, along, 0.34, t, 2 * half + 2 * t, tint)
                    if not door:
                        self.box(mat, x, y0 - t / 2, along, 0.4, t, 2 * half + 2 * t, tint)
                else:
                    z = bb[2] if face == 2 else bb[5]
                    self.box(mat, along, y1 + t / 2, z, 2 * half + 2 * t, t, 0.34, tint)
                    if not door:
                        self.box(mat, along, y0 - t / 2, z, 2 * half + 2 * t, t, 0.4, tint)
                # Linteau et appui sur la facade ; volets ouverts aux fenetres des maisons.
                wall = 0.17
                if kind in (0, 4):
                    stone = "stone_block" if kind == 0 else "wood"
                    self.fbox(stone, bb, face, along, y1 + 0.16, wall + 0.03, 2 * half + 0.45, 0.2, 0.08, (0.9, 0.9, 0.88))
                    if not door:
                        self.fbox(stone, bb, face, along, y0 - 0.11, wall + 0.06, 2 * half + 0.35, 0.1, 0.14, (0.9, 0.9, 0.88))
                        if half <= 1.0:
                            paint = shutter_colors[(bi * 3 + 1) % len(shutter_colors)] if kind == 0 else (0.55, 0.4, 0.3)
                            for side in (-1, 1):
                                self.fbox("shutter", bb, face, along + side * (half * 1.5 + 0.1), (y0 + y1) / 2, wall + 0.035, half, y1 - y0, 0.045, paint)
                elif kind in (1, 2, 5):
                    self.fbox("concrete", bb, face, along, y1 + 0.15, wall + 0.03, 2 * half + 0.4, 0.16, 0.08, (0.9, 0.9, 0.9))

    def aircraft(self):
        """Avions gares : fuselage, ailes, moteurs et empennage en volumes simples."""
        s = self.s
        if not self.plan["aircraft"]:
            return
        white = s.material("aircraft", None, color=(0.9, 0.91, 0.92), extra=["roughness = 0.35", "metallic = 0.2"])
        dark = s.material("aircraft_dark", None, color=(0.12, 0.13, 0.15), extra=["roughness = 0.4", "metallic = 0.5"])
        for pos, nose in self.plan["aircraft"]:
            holder = s.unique("Aircraft")
            # Le noeud est tourne pour que son +z local soit la direction du nez (z du plan inverse).
            s.node(holder, "Node3D", ".", [f"position = {gvec(pos)}", f"rotation = {vec3(0, math.atan2(nose[0], -nose[2]), 0)}"])

            def part(mesh_type, key, props, position, rotation=None, material=white, scale=None):
                mesh = s.subres(mesh_type, key, props)
                p = [f"position = {vec3(*position)}", f"mesh = {mesh}", f"surface_material_override/0 = {material}"]
                if rotation:
                    p.append(f"rotation = {vec3(*rotation)}")
                if scale:
                    p.append(f"scale = {vec3(*scale)}")
                s.node(s.unique("Part"), "MeshInstance3D", holder, p)
            # Fuselage : 13 m devant l'emplanture, 14 m derriere.
            part("CapsuleMesh", "fuselage", ["radius = 1.6", "height = 27.0"], (0, 1.35 + 1.6, -0.5), (math.pi / 2, 0, 0))
            part("BoxMesh", "wing", ["size = Vector3(26, 0.3, 3.4)"], (0, 2.4, 0))
            for side in (-1, 1):
                part("CylinderMesh", "engine", ["top_radius = 0.75", "bottom_radius = 0.75", "height = 3.4"], (side * 4.6, 1.75, 0.8), (math.pi / 2, 0, 0), dark)
                part("BoxMesh", "stab", ["size = Vector3(4.6, 0.2, 1.8)"], (side * 2.6, 3.6, -12.6))
                part("CylinderMesh", "gear", ["top_radius = 0.12", "bottom_radius = 0.12", "height = 1.4"], (side * 2.4, 0.7, -0.4), None, dark)
            part("BoxMesh", "fin", ["size = Vector3(0.3, 4.6, 3.2)"], (0, 5.6, -12.0))
            part("CylinderMesh", "gear", ["top_radius = 0.12", "bottom_radius = 0.12", "height = 1.4"], (0, 0.7, 10.5), None, dark)

    # --- Relief -------------------------------------------------------------------------
    def terrain(self):
        t = self.plan["terrain"]
        nx, nz, gx, gz, ox, oz = int(t["nx"]), int(t["nz"]), int(t["gx"]), int(t["gz"]), int(t["ox"]), int(t["oz"])
        raw = self.raw
        heights = self.heights
        ground = raw[nx * nz * 4: nx * nz * 4 + gx * gz]
        outer = struct.unpack_from(f"<{ox * oz}f", raw, nx * nz * 4 + gx * gz)

        def flip(values, w, h):
            out = []
            for row in range(h - 1, -1, -1):
                out += values[row * w:(row + 1) * w]
            return out
        # Fichier du jeu : memes grilles, rangees dans le sens du z de Godot, puis les arbres.
        trees = self.trees + self.scenery_trees()
        far = [(3, x, y, -z, 0.0, size) for x, y, z, size, _v in self.plan["outskirts"]["far_trees"]]
        blob = struct.pack(f"<{nx * nz}f", *flip(heights, nx, nz)) + struct.pack(f"<{ox * oz}f", *flip(outer, ox, oz))
        tree_offset = len(blob)
        for rec in trees + far:
            blob += struct.pack("<6f", *rec)
        with open(os.path.join(OUT, self.name + ".bin"), "wb") as fh:
            fh.write(blob)
        # Revetement : un poids par type de sol present, adouci, dans une ou deux images RGBA.
        used = sorted(set(ground))
        base = max(used, key=lambda g: ground.count(g))
        layers = [base] + [g for g in used if g != base]
        img = Image.frombytes("L", (gx, gz), bytes(ground)).transpose(Image.FLIP_TOP_BOTTOM)
        channels = []
        for g in layers[1:9]:
            mask = img.point(lambda v, g=g: 255 if v == g else 0)
            channels.append(mask.filter(ImageFilter.GaussianBlur(0.8 if t["ground_cell"] < 2 else 0.5)))
        empty = Image.new("L", (gx, gz))
        files = []
        for k in range(0, max(1, len(channels)), 4):
            group = channels[k:k + 4]
            while len(group) < 4:
                group.append(empty)
            name = f"{self.name}_ground{k // 4}.png"
            Image.merge("RGBA", group).save(os.path.join(OUT, name))
            imp = os.path.join(OUT, name + ".import")
            if not os.path.exists(imp):
                with open(imp, "w", encoding="utf-8", newline="\n") as fh:
                    fh.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=0\nmipmaps/generate=false\n')
            files.append("res://scenes/maps/" + name)
        s = self.s
        s.node("Terrain", "StaticBody3D", ".", [f"collision_layer = {L_TERRAIN}", "collision_mask = 0"], groups=["nav_source"])
        s.node("Shape", "CollisionShape3D", "Terrain")
        o = self.plan["outskirts"]

        def layer(g):
            asset, tint, rough, dry, macro = GROUNDS[g]
            base = f"{TEX}{asset}/{asset}"
            return "{" + f'"albedo": {s.res("Texture2D", base + "_diff_2k.jpg")}, "normal": {s.res("Texture2D", base + "_nor_gl_2k.jpg")}, ' \
                f'"scale": {f(1.0 / SIZES[asset])}, "tint": Color({f(tint[0])}, {f(tint[1])}, {f(tint[2])}, 1), "rough": {f(rough)}, ' \
                f'"dry": {f(dry)}, "macro": {f(macro)}, "type": {g}' + "}"
        aerial = "snow_field_aerial" if self.winter else "rocky_terrain_02"
        mean = mean_color(aerial)
        s.meta["terrain"] = "{" + ", ".join([
            f'"file": "res://scenes/maps/{self.name}.bin"', f'"cell": {f(t["cell"])}', f'"nx": {nx}', f'"nz": {nz}',
            f'"outer_cell": {f(t["outer_cell"])}', f'"ox": {ox}', f'"oz": {oz}', f'"margin": {f(t["outer_margin"])}',
            f'"tree_offset": {tree_offset}', f'"tree_count": {len(trees)}', f'"far_count": {len(far)}',
            '"layers": [' + ", ".join(layer(g) for g in layers[:9]) + "]",
            '"control": [' + ", ".join(s.res("Texture2D", p) for p in files) + "]",
            f'"outer": {layer(OUTSKIRTS_GROUND[int(o["ground"])])}',
            f'"rock": {layer(8)}' if int(o["ground"]) == 4 or self.plan["rock_slope"] > 0 else '"rock": null',
            f'"rock_slope": {f(self.plan["rock_slope"])}',
            f'"macro": {s.res("Texture2D", f"{TEX}{aerial}/{aerial}_diff_2k.jpg")}', f'"macro_scale": {f(1.0 / MACRO[aerial])}',
            f'"macro_mean": Color({f(mean[0])}, {f(mean[1])}, {f(mean[2])}, 1)',
            f'"wet": {f(self.plan["wetness"])}']) + "}"
        return len(trees), len(far)

    def ground(self, x, z):
        """Hauteur du relief en (x, z) du plan."""
        nx, nz, cell = self.hn
        fx = min(max((x - self.b[0]) / cell, 0.0), nx - 1.001)
        fz = min(max((z - self.b[2]) / cell, 0.0), nz - 1.001)
        ix, iz = int(fx), int(fz)
        h = self.heights
        a = h[iz * nx + ix] + (h[iz * nx + ix + 1] - h[iz * nx + ix]) * (fx - ix)
        c = h[(iz + 1) * nx + ix] + (h[(iz + 1) * nx + ix + 1] - h[(iz + 1) * nx + ix]) * (fx - ix)
        return a + (c - a) * (fz - iz)

    def outer_h(self, x, z):
        """Hauteur du relief des abords en (x, z) du plan (celle de la carte a l'interieur des limites)."""
        if self.b[0] <= x <= self.b[3] and self.b[2] <= z <= self.b[5]:
            return self.ground(x, z)
        t = self.plan["terrain"]
        ox, oz, cell, margin = int(t["ox"]), int(t["oz"]), t["outer_cell"], t["outer_margin"]
        if self.outer is None:
            nx, nz, gx, gz = int(t["nx"]), int(t["nz"]), int(t["gx"]), int(t["gz"])
            self.outer = struct.unpack_from(f"<{ox * oz}f", self.raw, nx * nz * 4 + gx * gz)
        fx = min(max((x - (self.b[0] - margin)) / cell, 0.0), ox - 1.001)
        fz = min(max((z - (self.b[2] - margin)) / cell, 0.0), oz - 1.001)
        ix, iz = int(fx), int(fz)
        h = self.outer
        a = h[iz * ox + ix] + (h[iz * ox + ix + 1] - h[iz * ox + ix]) * (fx - ix)
        c = h[(iz + 1) * ox + ix] + (h[(iz + 1) * ox + ix + 1] - h[(iz + 1) * ox + ix]) * (fx - ix)
        return a + (c - a) * (fz - iz)

    def gable_roof(self, b, rise, mat, gable_mat, gable_tint):
        """Toit a deux pans sur la boite `b` (faitage dans sa longueur), pignons compris."""
        s = self.s
        sx, sz = b[3] - b[0], b[5] - b[2]
        along_x = sx >= sz
        span, length = (sz, sx) if along_x else (sx, sz)
        cx, cz = (b[0] + b[3]) / 2, (b[2] + b[5]) / 2
        if "RoofsFar" not in self.groups_made:
            s.group("RoofsFar")
            self.groups_made.add("RoofsFar")
        # Un prisme ferme : ses bouts font les pignons. Il deborde a l'egout.
        w, l = span + 0.6, length + 0.5
        h = rise * w / span
        mesh = s.subres("PrismMesh", f"gable:{f(w)}:{f(h)}:{f(l)}", [f"size = {vec3(w, h, l)}"])
        props = [f"position = {vec3(cx, b[4] + h / 2 - 0.1, -cz)}", f"mesh = {mesh}",
                 f"surface_material_override/0 = {self.m[mat + ('' if along_x else '_t')]}"]
        if along_x:
            props.append(f"rotation = {vec3(0, math.pi / 2, 0)}")
        s.node(s.unique("Toit"), "MeshInstance3D", "RoofsFar", props)

    def scenery_trees(self):
        """Decor des abords : les arbres vont au jeu (MultiMesh), le reste est pose ici."""
        out = []
        s = self.s
        for kind, x, y, z, yaw, size in self.plan["outskirts"]["scenery"]:
            kind = int(kind)
            if kind == 0:                           # pin
                out.append((0, x, y, -z, yaw, size))
            elif kind == 1:                         # fruitier
                out.append((1 + int(abs(x * 3 + z)) % 2, x, y, -z, yaw, size / 3.6))
            elif kind == 2:                         # bosquet
                for k in range(5):
                    a = k * 1.2566 + yaw
                    out.append((4, x + math.cos(a) * size * 0.35, y, -(z + math.sin(a) * size * 0.35), a, size * (0.8 + 0.08 * k)))
            elif kind == 3:                         # peuplier
                out.append((5, x, y, -z, yaw, size))
            elif kind == 4:                         # haie de champ : troncons de 8 m qui suivent le relief
                along_x = abs(math.cos(yaw)) > 0.5
                pieces = max(1, round(size / 8.0))
                piece = size / pieces
                seed = seed_of([x, y, z, x, y, z])
                for k in range(pieces):
                    u = (k + 0.5) * piece - size * 0.5
                    cx, cz = (x + u, z) if along_x else (x, z + u)
                    gy = self.outer_h(cx, cz)
                    top = 1.7 + 0.25 * ((seed >> (k % 16)) % 3)
                    shade = 0.95 + 0.04 * (k % 3)
                    self.box("hedge", cx, gy + top * 0.5 - 0.35, cz, piece if along_x else 1.2, top + 0.7, 1.2 if along_x else piece,
                             (shade, shade, shade))
                    if (seed >> (k + 3)) % 4 == 0:      # chene ou frene dans la haie
                        out.append((4, cx, gy, -cz, yaw + k, 8.0))
            elif kind == 5:                         # mirador de bois sur pilotis
                dark, wood = (0.5, 0.42, 0.32), (0.62, 0.52, 0.4)
                for sx in (-1.5, 1.5):
                    for sz in (-1.5, 1.5):
                        self.box("wood", x + sx, y + size * 0.5 + 1.0, z + sz, 0.22, size + 2.6, 0.22, dark)
                self.box("wood", x, y + size, z, 3.7, 0.2, 3.7, wood)
                for side in (-1.8, 1.8):
                    self.box("wood", x, y + size + 0.6, z + side, 3.7, 1.0, 0.1, wood)
                    self.box("wood", x + side, y + size + 0.6, z, 0.1, 1.0, 3.7, wood)
                self.box("tole_roof", x, y + size + 2.65, z, 4.4, 0.16, 4.4, (0.6, 0.66, 0.56))
            elif kind == 6:                         # ferme : logis et grange en equerre
                along_x = math.fmod(abs(yaw), math.pi) < 0.5 * math.pi
                for cx, cz, w, l, wall, mat, tint, rise in (
                        (0, 0, 13.0 if along_x else 8.0, 8.0 if along_x else 13.0, size - 1.0, "plaster", (0.93, 0.89, 0.8), 2.2),
                        (3.0 if along_x else 13.0, 13.0 if along_x else 3.0, 10.0 if along_x else 16.0, 16.0 if along_x else 10.0,
                         size - 1.8, "wood", (0.75, 0.6, 0.45), 2.6)):
                    base = min([y] + [self.outer_h(x + cx + ox * w, z + cz + oz * l) for ox in (-0.5, 0.5) for oz in (-0.5, 0.5)])
                    box = [x + cx - w / 2, base - 0.3, z + cz - l / 2, x + cx + w / 2, y + wall, z + cz + l / 2]
                    self.sbox(mat, box, tint)
                    self.gable_roof(box, rise, "tiles", mat, tint)
            elif kind == 7:                         # eglise d'un village voisin : nef, clocher, fleche, maisons
                stone = (0.93, 0.9, 0.85)
                base = min([y] + [self.outer_h(x + ox, z + oz) for ox in (-4.0, 4.0) for oz in (-2.3, 18.0)])
                nave = [x - 4, base - 0.5, z + 2, x + 4, y + 8, z + 18]
                self.sbox("plaster", nave, stone)
                self.gable_roof(nave, 4.0, "tiles", "plaster", stone)
                self.sbox("plaster", [x - 2.3, base - 0.5, z - 2.3, x + 2.3, y + size * 0.72, z + 2.3], stone)
                self.shape("steel", "cone", x, y + size * 0.92, z, 6.0, size * 0.4, 6.0, (0.75, 0.8, 0.88))
                for hx, hz, turn in ((-14, 6, 0), (12, 10, 1), (-10, 24, 1), (16, 26, 0), (2, 34, 0)):
                    cx, cz = x + hx, z + hz
                    gy = self.outer_h(cx, cz)
                    box = [cx - 3, gy - 1, cz - 5, cx + 3, gy + 5.5, cz + 5] if turn else [cx - 5, gy - 1, cz - 3, cx + 5, gy + 5.5, cz + 3]
                    self.sbox("plaster", box, (0.92, 0.85, 0.74))
                    self.gable_roof(box, 1.8, "tiles", "plaster", (0.92, 0.85, 0.74))
            elif kind == 8:                         # entrepot
                s.model("Props", PORT + "warehouse.glb", x, y, z, math.degrees(yaw), (size / 8.0, size / 8.0, size / 8.0), "Warehouse")
            elif kind == 9:                         # portique de la rampe d'approche : mat, barre, feux blancs
                top = 2.6 + 0.5 * size / 15.0
                self.box("steel", x, y + top * 0.5 - 0.3, z, 0.18, top + 0.6, 0.18, (2.2, 2.2, 2.1))
                self.box("steel", x, y + top, z, 0.12, 0.12, size * 2, (2.2, 2.2, 2.1))
                lamps = 13 if size > 5.0 else 5
                for k in range(lamps):
                    lz = (k / (lamps - 1) - 0.5) * 2.0 * (size - 0.1)
                    self.box("lamp", x, y + top + 0.13, z + lz, 0.22, 0.14, 0.22)
            elif kind == 10:                        # lampadaire de rue : fut, crosse, lanterne
                self.box("steel", x, y + size * 0.5, z, 0.18, size, 0.18, (0.8, 0.85, 0.9))
                self.box("steel", x + 0.7, y + size - 0.05, z, 1.4, 0.1, 0.1, (0.8, 0.85, 0.9))
                self.box("lamp", x + 1.3, y + size - 0.15, z, 0.5, 0.12, 0.28)
        return out

    # --- Sols peints, voies, eau, ville lointaine -------------------------------------------
    def extras(self):
        plan = self.plan
        for cx, cy, cz, hx, hy, hz, edge in plan["ground_marks"]:
            self.box("mark", cx, cy + 0.01, cz, hx * 2, max(hy * 2, 0.02), hz * 2, (0.92, 0.92, 0.88) if edge else (0.85, 0.68, 0.1))
        for x0, x1, z in plan["railways"]:
            self.box("gravel", (x0 + x1) / 2, 0.03, z, x1 - x0, 0.06, 2.6)
            for side in (-1, 1):
                self.box("steel", (x0 + x1) / 2, 0.1, z + side * 0.7175, x1 - x0, 0.1, 0.07, (0.5, 0.48, 0.46))
            x = x0 + 0.3
            while x < x1:
                self.box("wood", x, 0.055, z, 0.24, 0.09, 2.4, (0.45, 0.38, 0.32))
                x += 0.6
        for x0, z0, x1, z1, level, _bed in plan["water"]:
            self.box("water", (x0 + x1) / 2, level - 0.02, (z0 + z1) / 2, x1 - x0, 0.04, z1 - z0)
        if plan["river"]:
            self.river()
        for x, z, hx, hz, height, shape, _facade, seed in plan["outskirts"]["skyline"]:
            self.box("skyline", x, height / 2 - 4, z, hx * 2, height + 8, hz * 2)
            if int(shape) == 1:
                self.box("skyline", x, height * 1.12, z, hx * 1.3, height * 0.25, hz * 1.3)
            elif int(shape) == 2:
                self.box("skyline", x, height * 1.2, z, 1.5, height * 0.4, 1.5)
        bank = plan["outskirts"]["far_bank_z"]
        if bank:
            self.box("skyline", 0, 2, bank + 40, 3000, 8, 80)

    def river(self):
        """Surface de la riviere : un ruban de quadrilateres d'un point de son cours au suivant."""
        s = self.s
        pts = self.plan["river"]
        verts, normals, idx = [], [], []
        for k, (x, z, half, level) in enumerate(pts):
            a, b2 = pts[max(k - 1, 0)], pts[min(k + 1, len(pts) - 1)]
            dx, dz = b2[0] - a[0], b2[1] - a[1]
            n = math.hypot(dx, dz) or 1.0
            px, pz = -dz / n, dx / n
            verts += [(x + px * half, level, -(z + pz * half)), (x - px * half, level, -(z - pz * half))]
            normals += [(0, 1, 0), (0, 1, 0)]
            if k:
                i = 2 * k
                idx += [i - 2, i - 1, i, i - 1, i + 1, i]
        arrays = "[PackedVector3Array(" + ", ".join(f"{f(x)}, {f(y)}, {f(z)}" for x, y, z in verts) + "), PackedVector3Array(" + \
            ", ".join("0, 1, 0" for _ in verts) + "), null, null, null, null, null, null, null, null, null, null, PackedInt32Array(" + \
            ", ".join(str(i) for i in idx) + ")]"
        s.meta["river_mesh"] = arrays
        s.meta["water_material"] = self.m["water"]
        s.meta["river"] = "[" + ", ".join(f"Vector4({f(x)}, {f(-z)}, {f(half)}, {f(level)})" for x, z, half, level in pts) + "]"

    # --- Ciel et lumieres -------------------------------------------------------------------
    def sky(self):
        s = self.s
        plan = self.plan
        view = plan["view_distance"]
        if self.night:
            top, horizon, ground = "0.012, 0.014, 0.02", "0.05, 0.045, 0.04", "0.01, 0.01, 0.012"
            sun_energy, sun_color, ambient, exposure = 0.12, "0.6, 0.7, 1.0", 0.5, 1.0
            fog_color, fog_density = "0.05, 0.05, 0.055", 0.006
        elif self.winter:
            top, horizon, ground = "0.32, 0.45, 0.68", "0.78, 0.82, 0.88", "0.7, 0.72, 0.76"
            sun_energy, sun_color, ambient, exposure = 1.5, "1, 0.97, 0.92", 1.0, 0.9
            fog_color, fog_density = "0.82, 0.86, 0.92", 0.0022 + 0.004 * plan["snowfall"]
        else:
            top, horizon, ground = "0.2, 0.38, 0.68", "0.62, 0.7, 0.8", "0.34, 0.33, 0.29"
            sun_energy, sun_color, ambient, exposure = 1.9, "1, 0.95, 0.86", 1.0, 1.0
            fog_color, fog_density = "0.62, 0.7, 0.8", 0.0012 if view < 1000 else 0.00045
        sky_turn = 0.0
        if self.night:
            sky_mat = s.subres("ProceduralSkyMaterial", "sky", [
                f"sky_top_color = Color({top}, 1)", f"sky_horizon_color = Color({horizon}, 1)", "sky_curve = 0.12",
                f"ground_bottom_color = Color({ground}, 1)", f"ground_horizon_color = Color({horizon}, 1)", "sun_angle_max = 24.0"])
        else:
            # Ciel photographie (Poly Haven, CC0), tourne pour que son soleil soit celui de la carte. Godot place le
            # centre de l'image vers +z et son bord droit vers -x : le soleil de l'image, a SKY_SUN degres a droite
            # du centre, est donc a 180 + SKY_SUN degres de -z vers +x ; celui de la carte est a 142 degres (la
            # lumiere, de lacet 38 degres, eclaire vers -z). Un lacet positif du ciel diminue cet angle.
            sky_mat = s.subres("PanoramaSkyMaterial", "sky", [
                f"panorama = {s.res('Texture2D', 'res://assets/sky/kloofendal_48d_partly_cloudy_puresky_2k.hdr')}",
                f"energy_multiplier = {f(0.9 if self.winter else 1.0)}"])
            sky_turn = math.radians(180.0 + SKY_SUN - 142.0)
        sky = s.subres("Sky", "sky_res", [f"sky_material = {sky_mat}"])
        env = [
            "background_mode = 2", f"sky = {sky}", f"sky_rotation = {vec3(0, sky_turn, 0)}"] + ([
                "ambient_light_source = 2", "ambient_light_color = Color(0.1, 0.11, 0.14, 1)", "ambient_light_energy = 1.4"] if self.night else [
                "ambient_light_source = 3", "ambient_light_sky_contribution = 1.0", f"ambient_light_energy = {f(ambient)}"]) + [
            "reflected_light_source = 2", "tonemap_mode = 3", "tonemap_white = 6.0",
            f"tonemap_exposure = {f(exposure)}", "ssao_enabled = true", "ssao_radius = 1.2", "ssao_intensity = 1.6", "glow_enabled = true",
            f"glow_intensity = {'0.9' if self.night else '0.5'}", "glow_bloom = 0.04", "fog_enabled = true",
            f"fog_light_color = Color({fog_color}, 1)", f"fog_density = {f(fog_density)}", "fog_aerial_perspective = 0.6", "fog_sky_affect = 0.2"]
        s.node("Environment", "WorldEnvironment", ".", [f"environment = {s.subres('Environment', 'env', env)}"])
        far_shadow = 240.0 if view < 1000 else 420.0
        s.node("Sun", "DirectionalLight3D", ".", [
            f"rotation = {vec3(math.radians(-48 if not self.night else -58), math.radians(38), 0)}", f"light_color = Color({sun_color}, 1)",
            f"light_energy = {f(sun_energy)}", "shadow_enabled = true", "shadow_blur = 1.2", f"directional_shadow_max_distance = {f(far_shadow)}",
            "directional_shadow_split_1 = 0.06", "directional_shadow_split_2 = 0.18", "directional_shadow_split_3 = 0.45",
            "directional_shadow_blend_splits = true", "light_angular_distance = 0.6"])
        # Lumieres fixes (cartes de nuit et interieurs) ; celles du reseau du port s'eteignent ensemble.
        if plan["lights"]:
            s.group("Lights")
            s.group("GridLights")
        ranked = sorted(range(len(plan["lights"])), key=lambda k: -plan["lights"][k]["radius"])
        shadowed = set(k for k in ranked[:10] if "zone" not in plan["lights"][k])
        for k, light in enumerate(plan["lights"]):
            if light["broken"]:
                continue
            c = light["color"]
            peak = max(c[0], c[1], c[2], 0.001)
            props = [f"position = {gvec(light['pos'])}", f"light_color = Color({f(c[0] / peak)}, {f(c[1] / peak)}, {f(c[2] / peak)}, 1)",
                     f"light_energy = {f(min(peak * 0.9, 16.0))}", f"omni_range = {f(light['radius'])}", "omni_attenuation = 1.6",
                     "light_specular = 0.4"]
            if k in shadowed:
                props.append("shadow_enabled = true")
            s.node(f"Light{k}", "OmniLight3D", "GridLights" if light["grid"] else "Lights", props)
            if light["fixture"]:
                p = light["pos"]
                self.box("lamp", p[0], p[1] + 0.06, p[2], 0.28, 0.1, 0.28)

    # --- Echelles ------------------------------------------------------------------------------
    def ladders(self):
        metas = []
        for lad in self.plan["ladders"]:
            b, n = lad["box"], lad["normal"]
            lo, hi = gbox(b)
            metas.append("{" + f'"min": {lo}, "max": {hi}, "normal": {vec3(n[0], 0, -n[2])}' + "}")
            cx, cz = (b[0] + b[3]) / 2, (b[2] + b[5]) / 2
            depth = abs(n[0]) * (b[3] - b[0]) / 2 + abs(n[2]) * (b[5] - b[2]) / 2
            wx, wz = cx - n[0] * (depth - 0.09), cz - n[2] * (depth - 0.09)
            side = (n[2], -n[0])
            h = b[4] - b[1]
            for sgn in (-1, 1):
                self.box("steel", wx + side[0] * 0.27 * sgn, b[1] + (h + 0.9) / 2, wz + side[1] * 0.27 * sgn, 0.06, h + 0.9, 0.06, (0.45, 0.45, 0.45))
            y = 0.3
            while y < h + 0.2:
                self.box("steel", wx, b[1] + y, wz, 0.05 + abs(side[0]) * 0.5, 0.04, 0.05 + abs(side[1]) * 0.5, (0.45, 0.45, 0.45))
                y += 0.3
        return "[" + ", ".join(metas) + "]"

    # --- Ce que lit la simulation ------------------------------------------------------------------
    def metadata(self):
        s, plan = self.s, self.plan
        b = self.b
        lo, hi = gbox(b)
        s.meta["map_name"] = json.dumps(plan["name"], ensure_ascii=False)
        s.meta["map_id"] = str(int(plan["id"]))
        s.meta["bounds_min"] = lo
        s.meta["bounds_max"] = hi
        s.meta["spawns"] = "[" + ", ".join("{" + f'"pos": {vec3(x, y, -z)}, "yaw": {f(-yaw)}, "team": {int(team)}' + "}"
                                           for x, y, z, yaw, team in plan["spawns"]) + "]"
        s.meta["vehicle_spawns"] = "[" + ", ".join(
            "{" + f'"type": {int(t)}, "pos": {vec3(x, y, -z)}, "yaw": {f(-yaw)}, "team": {int(team)}' + "}"
            for t, x, y, z, yaw, team in plan["vehicle_spawns"]) + "]"
        s.meta["flag_bases"] = gvecs(plan["flag_bases"])
        s.meta["checkpoints"] = gvecs(plan["checkpoints"])
        s.meta["ladders"] = self.ladders()
        crates = []
        for sb in plan["solids"]:
            if sb[6] == "crate" or (sb[6] == "auto" and sb[4] - sb[1] < 2.5):
                clo, chi = gbox(sb)
                crates.append("{" + f'"min": {clo}, "max": {chi}' + "}")
        s.meta["ammo_crates"] = "[" + ", ".join(crates) + "]"
        s.meta["night"] = "true" if self.night else "false"
        s.meta["winter"] = "true" if self.winter else "false"
        s.meta["snowfall"] = f(plan["snowfall"])
        s.meta["drizzle"] = f(plan["drizzle"])
        s.meta["view_distance"] = f(plan["view_distance"])
        s.meta["flank_north"] = f(-plan["flank_north"])
        s.meta["flank_south"] = f(-plan["flank_south"])
        # Plans d'eau (on s'y noie) : rectangle au sol, niveau.
        s.meta["water"] = "[" + ", ".join("{" + f'"min": Vector2({f(x0)}, {f(-z1)}), "max": Vector2({f(x1)}, {f(-z0)}), "level": {f(level)}' + "}"
                                          for x0, z0, x1, z1, level, _bed in plan["water"]) + "]"
        s.meta["lights"] = "[" + ", ".join(
            "{" + f'"pos": {gvec(l["pos"])}, "color": {vec3(*l["color"])}, "radius": {f(l["radius"])}, "grid": {"true" if l["grid"] else "false"}, '
            f'"on": {"false" if l["broken"] else "true"}' + (f', "zone_min": {gbox(l["zone"])[0]}, "zone_max": {gbox(l["zone"])[1]}' if "zone" in l else "") + "}"
            for l in plan["lights"]) + "]"
        roads = plan["roads"]
        s.meta["road_nodes"] = "PackedVector3Array(" + ", ".join(f"{f(x)}, {f(y)}, {f(-z)}" for x, y, z in roads["nodes"]) + ")"
        s.meta["road_links"] = "PackedInt32Array(" + ", ".join(str(int(v)) for v in roads["links"]) + ")"
        if "cableway" in plan:
            c = plan["cableway"]
            s.meta["cableway"] = "{" + f'"heads": {gvecs(c["heads"])}, "side": {f(c["side"])}, "hang": {f(c["hang"])}, "dock": {f(c["dock"])}' + "}"
        ms = plan["mission"]
        if not ms["empty"]:
            r = ms["raid"]

            def posts(items):
                return "[" + ", ".join("{" + f'"pos": {gvec(p["pos"])}, "watch": {gvec(p["watch"])}' + "}" for p in items) + "]"
            sites = "[" + ", ".join(
                "{" + f'"center": {gvec(st["center"])}, "radius": {f(st["radius"])}, "garrison": {int(st["garrison"])}, "posts": {gvecs(st["posts"])}, '
                f'"lookouts": {gvecs(st["lookouts"])}, "spawns": {gvecs(st["spawns"])}, "watch": {gvec(st["watch"])}' + "}" for st in ms["sites"]) + "]"
            s.meta["mission"] = "{" + ", ".join([
                f'"scenario": {int(ms["scenario"])}', f'"sites": {sites}', f'"fob": {gvec(ms["fob"])}', f'"relay_target": {gvec(ms["relay_target"])}',
                f'"intel_candidates": {gvecs(ms["intel_candidates"])}', f'"intel_drop": {gvec(ms["intel_drop"])}',
                f'"bridge_hold": {gvec(ms["bridge_hold"])}', f'"bridge_radius": {f(ms["bridge_radius"])}',
                f'"counter_spawns": {gvecs(ms["counter_spawns"])}', f'"convoy_spawn": {int(ms["convoy_spawn"])}',
                f'"convoy_end": {gvec(ms["convoy_end"])}', f'"depot_tanks": {gvecs(ms["depot_tanks"])}', f'"lz": {gvec(ms["lz"])}',
                f'"lz_radius": {f(ms["lz_radius"])}', f'"wave_spawns": {gvecs(ms["wave_spawns"])}', f'"rally": {gvecs(ms["rally"])}',
                f'"landing": {gvecs(ms["landing"])}', '"patrols": [' + ", ".join(gvecs(p) for p in ms["patrols"]) + "]",
                '"patrol_vehicles": [' + ", ".join(str(int(v)) for v in ms["patrol_vehicles"]) + "]",
                f'"power_target": {gvec(r["power_target"])}', f'"lookout": {gvec(r["lookout"])}', f'"cargo_doors": {gvecs(r["cargo_doors"])}',
                f'"engine_target": {gvec(r["engine_target"])}', f'"shelter": {gvec(r["shelter"])}', f'"posts": {posts(r["posts"])}',
                f'"reserve": {posts(r["reserve"])}', '"rounds": [' + ", ".join(gvecs(p) for p in r["rounds"]) + "]"]) + "}"

    def build(self):
        self.sky()
        self.collisions()
        self.dress()
        self.slopes()
        self.openings()
        self.aircraft()
        self.metadata()
        counts = self.terrain()          # apres l'habillage : il recense les arbres
        self.extras()
        self.flush_boxes()
        path = os.path.join(OUT, self.name + ".tscn")
        nodes = self.s.write(path)
        print(f"{self.name:8s} {nodes:6d} noeuds, {len(self.plan['solids']):5d} blocs, {counts[0]} arbres, {counts[1]} arbres lointains, "
              f"{os.path.getsize(path) // 1024} ko")


def windows_texture():
    """Fenetres eclairees de la ville lointaine (emission) : une grille ou quelques cases sont allumees."""
    path = os.path.join(HERE, "..", "game", "assets", "fx", "windows.png")
    if os.path.exists(path):
        return
    import random
    rnd = random.Random(11)
    img = Image.new("RGB", (128, 128))
    px = img.load()
    for cy in range(16):
        for cx in range(16):
            lit = rnd.random() < 0.3
            warm = rnd.random()
            color = (int(255 * (0.75 + 0.25 * warm)), int(255 * (0.62 + 0.2 * warm)), int(255 * (0.32 + 0.4 * (1 - warm)))) if lit else (0, 0, 0)
            for y in range(2, 6):
                for x in range(1, 6):
                    px[cx * 8 + x, cy * 8 + y] = color
    img.save(path)
    with open(path + ".import", "w", encoding="utf-8", newline="\n") as fh:
        fh.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=0\nmipmaps/generate=true\n')


def noise_texture():
    """Bruit qui se repete sans raccord, quatre tirages independants dans R, V, B, A : les grandes taches,
    la salissure et les coulures des matieres du decor (shaders/surface.gdshader, terrain.gdshader)."""
    path = os.path.join(HERE, "..", "game", "assets", "fx", "noise.png")
    if os.path.exists(path):
        return
    import numpy as np
    n = 512
    rng = np.random.default_rng(7)
    fx, fy = np.meshgrid(np.fft.fftfreq(n) * n, np.fft.fftfreq(n) * n)
    radius = np.hypot(fx, fy)
    radius[0, 0] = 1.0
    channels = []
    for power in (1.7, 1.7, 1.3, 1.5):
        spectrum = (rng.normal(size=(n, n)) + 1j * rng.normal(size=(n, n))) / radius ** power
        spectrum[0, 0] = 0.0
        field = np.fft.ifft2(spectrum).real
        ranks = field.ravel().argsort().argsort().reshape(n, n)          # valeurs etalees de 0 a 1
        channels.append((ranks * 255.0 / (n * n - 1)).astype("uint8"))
    Image.fromarray(np.dstack(channels), "RGBA").save(path)
    with open(path + ".import", "w", encoding="utf-8", newline="\n") as fh:
        fh.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=0\nmipmaps/generate=true\n'
                 'process/fix_alpha_border=false\n')


if __name__ == "__main__":
    windows_texture()
    noise_texture()
    for n in (sys.argv[1:] or NAMES):
        Builder(n).build()
