"""Ecriture d'une carte sous forme de scene Godot (.tscn), a partir d'un plan.

Le plan s'ecrit dans le repere de BattleOfDuty, qui sert de specification : x a droite, y en haut,
z vers l'avant, lacet positif vers la droite. La conversion vers Godot (z inverse, lacet inverse)
se fait ici, a l'ecriture : les cotes du plan restent celles du jeu d'origine.

Une carte = collisions (boites du decor, relief en carte de hauteurs) + habillage (materiaux,
modeles) + metadonnees lues par la simulation (apparitions, vehicules, echelles...).
"""
import math

L_SOLID, L_VEHICLE, L_TERRAIN = 1, 2, 4


def f(v):
    """Nombre au format .tscn (4 decimales au plus)."""
    s = f"{v:.4f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def vec3(x, y, z):
    return f"Vector3({f(x)}, {f(y)}, {f(z)})"


def smoothstep(a, b, x):
    if a == b:
        return 0.0 if x < a else 1.0
    t = min(1.0, max(0.0, (x - a) / (b - a)))
    return t * t * (3.0 - 2.0 * t)


def rect_distance(x, z, cx, cz, hx, hz):
    """Distance du point au rectangle (0 a l'interieur)."""
    return math.hypot(max(abs(x - cx) - hx, 0.0), max(abs(z - cz) - hz, 0.0))


class Scene:
    def __init__(self, name, script):
        self.name = name
        self.ext = []        # (type, chemin, id)
        self.ext_ids = {}
        self.sub = []        # (type, id, [lignes])
        self.sub_ids = {}
        self.nodes = []      # texte
        self.meta = {}
        self.script = self.res("Script", script)
        self._count = {}

    # --- ressources -------------------------------------------------------
    def res(self, rtype, path):
        if path not in self.ext_ids:
            rid = f"{len(self.ext) + 1}"
            self.ext.append((rtype, path, rid))
            self.ext_ids[path] = rid
        return f'ExtResource("{self.ext_ids[path]}")'

    def subres(self, rtype, key, props):
        if key not in self.sub_ids:
            sid = f"{rtype}_{len(self.sub) + 1}"
            self.sub.append((rtype, sid, props))
            self.sub_ids[key] = sid
        return f'SubResource("{self.sub_ids[key]}")'

    def material(self, key, albedo, normal=None, arm=None, scale=0.3, color=None, extra=None):
        """Materiau PBR projete dans le repere du monde (pas d'UV a depliser sur les boites)."""
        props = ["uv1_triplanar = true", "uv1_world_triplanar = true", f"uv1_scale = {vec3(scale, scale, scale)}"]
        if albedo:
            props.append(f"albedo_texture = {self.res('Texture2D', albedo)}")
        if color:
            props.append(f"albedo_color = Color({f(color[0])}, {f(color[1])}, {f(color[2])}, 1)")
        if normal:
            props += ["normal_enabled = true", f"normal_texture = {self.res('Texture2D', normal)}"]
        if arm:
            t = self.res("Texture2D", arm)
            props += ["ao_enabled = true", f"ao_texture = {t}", "ao_texture_channel = 0", f"roughness_texture = {t}",
                      "roughness_texture_channel = 1", "metallic = 1.0", f"metallic_texture = {t}", "metallic_texture_channel = 2"]
        props += extra or []
        return self.subres("StandardMaterial3D", "mat:" + key, props)

    def pbr(self, key, base, scale=0.3, **kw):
        """Materiau a partir d'un jeu Poly Haven `base`_{diff,nor_gl,arm}`suffix`."""
        suffix = kw.pop("suffix", "_1k.png")
        return self.material(key, f"{base}_diff{suffix}", f"{base}_nor_gl{suffix}", f"{base}_arm{suffix}", scale, **kw)

    def surface(self, key, base, size, suffix="_2k.jpg", **params):
        """Matiere d'un volume du decor (shaders/surface.gdshader) : le jeu Poly Haven `base`, dont la photographie
        couvre `size` metres ; `params` : les reglages du shader (teinte, salissure, coulures, neige...)."""
        props = [f"shader = {self.res('Shader', 'res://shaders/surface.gdshader')}",
                 f"shader_parameter/albedo_tex = {self.res('Texture2D', f'{base}_diff{suffix}')}",
                 f"shader_parameter/normal_tex = {self.res('Texture2D', f'{base}_nor_gl{suffix}')}",
                 f"shader_parameter/arm_tex = {self.res('Texture2D', f'{base}_arm{suffix}')}",
                 f"shader_parameter/noise_tex = {self.res('Texture2D', 'res://assets/fx/noise.png')}",
                 f"shader_parameter/tiling = {f(1.0 / size)}"]
        for name, value in params.items():
            if isinstance(value, bool):
                text = "true" if value else "false"
            elif isinstance(value, (tuple, list)):
                text = f"Color({f(value[0])}, {f(value[1])}, {f(value[2])}, 1)"
            elif isinstance(value, str):
                text = self.res("Texture2D", value)
            else:
                text = f(value)
            props.append(f"shader_parameter/{name} = {text}")
        return self.subres("ShaderMaterial", "surf:" + key, props)

    # --- noeuds -----------------------------------------------------------
    def unique(self, base):
        self._count[base] = self._count.get(base, 0) + 1
        return f"{base}{self._count[base]}"

    def node(self, name, ntype, parent, props=(), groups=None, instance=None):
        head = f'[node name="{name}"'
        if ntype:
            head += f' type="{ntype}"'
        if parent is not None:
            head += f' parent="{parent}"'
        if instance:
            head += f" instance={instance}"
        if groups:
            head += " groups=[" + ", ".join(f'"{g}"' for g in groups) + "]"
        self.nodes.append(head + "]\n" + "".join(p + "\n" for p in props))
        return name if parent in (None, ".") else f"{parent}/{name}"

    def group(self, name, nav=False):
        self.node(name, "Node3D", ".", groups=["nav_source"] if nav else None)
        return name

    def solid(self, parent, cx, cy, cz, sx, sy, sz, material=None, name="Box", layer=L_SOLID):
        """Boite de collision (cotes BoD, centre en cx, cy, cz), habillee d'un materiau si donne."""
        n = self.unique(name)
        path = f"{parent}/{n}"
        self.node(n, "StaticBody3D", parent, [f"position = {vec3(cx, cy, -cz)}", f"collision_layer = {layer}", "collision_mask = 0"])
        shape = self.subres("BoxShape3D", f"box:{sx}:{sy}:{sz}", [f"size = {vec3(sx, sy, sz)}"])
        self.node("Shape", "CollisionShape3D", path, [f"shape = {shape}"])
        if material:
            mesh = self.subres("BoxMesh", f"boxmesh:{sx}:{sy}:{sz}", [f"size = {vec3(sx, sy, sz)}"])
            self.node("Mesh", "MeshInstance3D", path, [f"mesh = {mesh}", f"surface_material_override/0 = {material}"])
        return path

    def mesh_box(self, parent, cx, cy, cz, sx, sy, sz, material, name="Part", shadow=True):
        """Boite visible, sans collision."""
        mesh = self.subres("BoxMesh", f"boxmesh:{sx}:{sy}:{sz}", [f"size = {vec3(sx, sy, sz)}"])
        props = [f"position = {vec3(cx, cy, -cz)}", f"mesh = {mesh}", f"surface_material_override/0 = {material}"]
        if not shadow:
            props.append("cast_shadow = 0")
        self.node(self.unique(name), "MeshInstance3D", parent, props)

    def plate(self, parent, x0, z0, x1, z1, y, material, name="Plate"):
        """Plaque de sol horizontale (route, dalle) entre deux coins."""
        sx, sz = abs(x1 - x0), abs(z1 - z0)
        mesh = self.subres("PlaneMesh", f"plane:{sx}:{sz}", [f"size = Vector2({f(sx)}, {f(sz)})"])
        self.node(self.unique(name), "MeshInstance3D", parent, [
            f"position = {vec3((x0 + x1) / 2, y, -(z0 + z1) / 2)}", f"mesh = {mesh}",
            f"surface_material_override/0 = {material}", "cast_shadow = 0"])

    def model(self, parent, path, x, y, z, yaw_deg=0.0, scale=(1, 1, 1), name="Model", local=False):
        """Modele 3D (.glb). `local` : position dans le repere du parent, deja au repere Godot."""
        pos = vec3(x, y, z if local else -z)
        props = [f"position = {pos}"]
        if yaw_deg:
            props.append(f"rotation = {vec3(0, math.radians(-yaw_deg if not local else yaw_deg), 0)}")
        if tuple(scale) != (1, 1, 1):
            props.append(f"scale = {vec3(*scale)}")
        self.node(self.unique(name), None, parent, props, instance=self.res("PackedScene", path))

    # --- metadonnees ------------------------------------------------------
    @staticmethod
    def pos(x, y, z):
        return vec3(x, y, -z)

    @staticmethod
    def yaw(bod_yaw):
        return f(-bod_yaw)

    def write(self, path):
        out = ["[gd_scene format=3]\n"]
        for rtype, rpath, rid in self.ext:
            out.append(f'[ext_resource type="{rtype}" path="{rpath}" id="{rid}"]')
        out.append("")
        for rtype, sid, props in self.sub:
            out.append(f'[sub_resource type="{rtype}" id="{sid}"]')
            out += props
            out.append("")
        root = [f'[node name="{self.name}" type="Node3D"]', f"script = {self.script}"]
        root += [f"metadata/{k} = {v}" for k, v in self.meta.items()]
        out += root
        out.append("")
        out += self.nodes
        with open(path, "w", encoding="utf-8", newline="\n") as fh:
            fh.write("\n".join(out))
        return len(self.nodes)
