"""Portrait d'un arbre pour sa silhouette lointaine : vue de face orthographique, couleur seule, fond transparent.

    blender --background --python tools/blender/tree_card.py -- <arbre.glb> <sortie.png> [--px 1024]

L'image va du pied (y = 0 du modele) a la cime, centree sur l'axe du tronc ; sa largeur suit l'envergure.
La derniere ligne imprimee donne la hauteur et l'envergure du modele : CARTE <hauteur> <largeur>.
Lance par tools/tree_cards.py, qui fait aussi les variantes enneigees et regle l'import.
"""
import argparse
import math
import sys

import bpy
from mathutils import Vector


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--px", type=int, default=1024, help="pixels du plus grand cote")
    args = ap.parse_args(argv)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=args.src)
    scene = bpy.context.scene
    half, top = 0.0, 0.0
    for obj in scene.objects:
        if obj.type != "MESH":
            continue
        for v in obj.data.vertices:
            p = obj.matrix_world @ v.co
            half = max(half, abs(p.x))
            top = max(top, p.z)
    width = half * 2.0 * 1.04
    ppm = args.px / max(width, top)
    w_px = max(2, int(math.ceil(width * ppm / 2.0)) * 2)
    h_px = max(2, int(math.ceil(top * ppm)))

    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = max(w_px, h_px) / ppm
    cam_data.clip_start, cam_data.clip_end = 0.1, 1000.0
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    cam.location = Vector((0.0, -200.0, h_px / ppm / 2.0))
    cam.rotation_euler = (math.radians(90.0), 0.0, 0.0)
    scene.camera = cam

    scene.render.engine = "BLENDER_WORKBENCH"
    shading = scene.display.shading
    shading.light = "FLAT"
    shading.color_type = "TEXTURE"
    shading.show_cavity = True
    shading.cavity_type = "BOTH"
    shading.cavity_ridge_factor = 0.6
    shading.cavity_valley_factor = 1.6
    scene.display.render_aa = "16"
    scene.render.film_transparent = True
    scene.view_settings.view_transform = "Standard"
    scene.render.resolution_x, scene.render.resolution_y = w_px, h_px
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.filepath = args.dst
    bpy.ops.render.render(write_still=True)
    print(f"CARTE {top:.3f} {half * 2.0:.3f}")


if __name__ == "__main__":
    main()
