"""Rendu de controle d'un modele : une planche de vues (face, trois quarts, dos, dessus).

    blender --background --python tools/blender/preview.py -- <modele.glb> <sortie.png> [--views 0 45 180 270]
            [--elev 15] [--size 640] [--frame N] [--action Nom] [--strip N] [--zoom 2 --aim 0.1]

Sert a juger un modele avant de le mettre dans le jeu. Lumiere neutre, fond gris.
"""
import argparse
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector


def parse():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--views", type=float, nargs="+", default=[0, 45, 180, 270])
    ap.add_argument("--elev", type=float, default=15.0)
    ap.add_argument("--size", type=int, default=640)
    ap.add_argument("--frame", type=int)
    ap.add_argument("--action")
    ap.add_argument("--strip", type=int, help="avec --action : N images du clip, reparties sur sa duree, vues depuis --views[0]")
    ap.add_argument("--shape", nargs="+", default=[], help="formes du maillage a regler : Nom=valeur")
    ap.add_argument("--focus", help="os vise par la camera, au lieu du modele entier (avec --radius)")
    ap.add_argument("--radius", type=float, default=0.2, help="avec --focus : rayon cadre autour de l'os, en metres")
    ap.add_argument("--zoom", type=float, default=1.0, help="grossissement (2 = deux fois plus pres)")
    ap.add_argument("--aim", type=float, default=0.5, help="hauteur visee, de 0 (pieds) a 1 (tete)")
    ap.add_argument("--flat", action="store_true",
                    help="rendu a repeindre : le soleil tourne avec la camera (chaque vue eclairee comme celle de face) "
                         "et les matieres sont mates (aucun reflet)")
    return ap.parse_args(argv)


def bounds():
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    deps = bpy.context.evaluated_depsgraph_get()
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or not obj.visible_get():   # l'import glTF ajoute une sphere cachee (forme des os)
            continue
        ev = obj.evaluated_get(deps)
        for corner in ev.bound_box:
            p = ev.matrix_world @ Vector(corner)
            lo = Vector(map(min, lo, p))
            hi = Vector(map(max, hi, p))
    return lo, hi


def main():
    args = parse()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=args.src)
    scene = bpy.context.scene
    if args.flat:
        # pixal3d voit du metal partout : ses reflets, repeints par FLUX, resteraient dans la texture
        for material in bpy.data.materials:
            for node in (material.node_tree.nodes if material.use_nodes else []):
                if node.type != "BSDF_PRINCIPLED":
                    continue
                for name, value in (("Metallic", 0.0), ("Roughness", 1.0), ("Specular IOR Level", 0.0)):
                    socket = node.inputs.get(name)
                    if socket is not None:
                        for link in list(socket.links):
                            material.node_tree.links.remove(link)
                        socket.default_value = value
    action = None
    if args.action:
        action = bpy.data.actions[args.action]
        for obj in scene.objects:
            if obj.type == "ARMATURE":
                data = obj.animation_data or obj.animation_data_create()
                for track in data.nla_tracks:
                    track.mute = True
                data.action = action
                if getattr(action, "slots", None):
                    data.action_slot = action.slots[0]
    if args.frame is not None:
        scene.frame_set(args.frame)
    for setting in args.shape:
        name, value = setting.split("=")
        for obj in scene.objects:
            keys = obj.data.shape_keys if obj.type == "MESH" else None
            if keys and name in keys.key_blocks:
                keys.key_blocks[name].value = float(value)

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.35, 0.35, 0.37, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 1.0
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.data.energy = 3.0
    sun.rotation_euler = (math.radians(50), 0, math.radians(35))
    scene.collection.objects.link(sun)

    lo, hi = bounds()
    center = (lo + hi) / 2
    center.z = lo.z + (hi.z - lo.z) * args.aim
    radius = (hi - lo).length / 2 / args.zoom
    if args.focus:
        bpy.context.view_layer.update()
        for obj in scene.objects:
            if obj.type == "ARMATURE" and args.focus in obj.pose.bones:
                bone = obj.pose.bones[args.focus]
                center = obj.matrix_world @ ((bone.head + bone.tail) / 2)
                radius = args.radius
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    cam.data.lens = 60
    scene.collection.objects.link(cam)
    scene.camera = cam
    dist = radius / math.tan(math.atan(18 / 60)) * 1.08

    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = scene.render.resolution_y = args.size
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "Standard"
    tiles = []
    out = Path(args.dst).resolve()
    shots = [(az, None) for az in args.views]
    if action and args.strip:
        first, last = action.frame_range
        shots = [(args.views[0], first + (last - first) * i / args.strip) for i in range(args.strip)]
    for number, (az, frame) in enumerate(shots):
        if frame is not None:
            scene.frame_set(int(frame), subframe=frame - int(frame))
        a, e = math.radians(az), math.radians(args.elev)
        # az 0 = camera devant l'objet (cote -Y de Blender, la face avant d'un modele glTF importe)
        cam.location = center + Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e))) * dist
        cam.rotation_euler = (center - cam.location).to_track_quat("-Z", "Y").to_euler()
        if args.flat:
            # sans cela le dos est a l'ombre, et une image repeinte d'apres ce rendu garde cette ombre dans la texture
            sun.rotation_euler = (math.radians(50), 0, math.radians(35) + a)
        tile = out.with_name(f"{out.stem}_{number}.png")
        scene.render.filepath = str(tile)
        bpy.ops.render.render(write_still=True)
        tiles.append(tile)

    # planche : les vues cote a cote
    images = [bpy.data.images.load(str(t)) for t in tiles]
    size = args.size
    sheet = bpy.data.images.new("sheet", size * len(images), size)
    import numpy as np
    canvas = np.zeros((size, size * len(images), 4), dtype=np.float32)
    for i, img in enumerate(images):
        px = np.empty(size * size * 4, dtype=np.float32)
        img.pixels.foreach_get(px)
        canvas[:, i * size:(i + 1) * size, :] = px.reshape(size, size, 4)
    sheet.pixels.foreach_set(canvas.ravel())
    sheet.filepath_raw = str(out)
    sheet.file_format = "PNG"
    sheet.save()
    for t in tiles:
        t.unlink()
    print("PREVIEW", out)


main()
