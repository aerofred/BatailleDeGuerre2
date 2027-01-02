"""Un soldat, de ses modeles bruts au modele du jeu : tout ce qui ne demande pas la carte graphique.

    python tools/soldier_build.py <niveau> [<niveau> ...] [--skip join skins] [--no-pack]
    # niveau : assault, light, heavy

Avant, pour chaque niveau (A = art/soldier_<niveau>, qui contient vue_front, vue_right, vue_back, vue_left et
photo_front.png). Ce qui prend la carte graphique passe par tools/gpulock.py, un travail par verrou :

  python tools/gpulock.py 1 "forme" -- python tools/assetgen.py mesh soldier_<niveau> --pick 0 --gpu 1
  cp A/raw.glb A/raw_pixal.glb                       # la forme de pixal3d, gardee (graine : A/pick.json)
  python tools/reproject.py A/raw_pixal.glb A/raw_photo.glb --view A/photo_front.png:pixal
  python tools/gpulock.py 1 "repeint" -- python tools/repaint.py A/raw_photo.glb A/raw_repaint.glb --what "soldier"
         --preset character --photo A/vue_front.png:0 --photo A/vue_right.png:90 --photo A/vue_back.png:180
         --photo A/vue_left.png:270 --gpu 1
  python tools/reproject.py A/raw_repaint.glb A/raw.glb --view A/photo_front.png:pixal
  # la tete et les mains ("parts" de art/assets.json), une etape et un morceau par verrou :
  python tools/gpulock.py 1 "gros plan" -- python tools/parts.py soldier_<niveau> --only image --gpu 1 --mesh-gpu 1
  python tools/gpulock.py 1 "forme"     -- python tools/parts.py soldier_<niveau> --only mesh  --part head --gpu 1 --mesh-gpu 1
  python tools/gpulock.py 1 "repeint"   -- python tools/parts.py soldier_<niveau> --only paint --part head --gpu 1 --mesh-gpu 1
  (de meme pour hand_r et hand_l ; regarder chaque morceau avec tools/blender/preview.py avant de le greffer)

Ici, par niveau (id = soldier_<niveau>) :
  1. parts.py --only join            le corps et ses morceaux          -> art/<id>/parts/<id>.glb
  2. blender/finalize_prop.py        aplomb ("tilt"), taille            -> art/<id>/body.glb
  3. blender/skin_soldier.py         allegement, poids, brassards       -> art/<id>/skinned.glb
  4. soldier_skin.py                 les cinq tenues de couleur         -> art/<id>/skins/<tenue>.png
puis, une fois pour tous :
  5. soldier_pack.py                 le fichier du jeu et ses images    -> game/assets/models/soldier/
  6. godot --import, soldier_pack.py --godot, godot --import            textures compressees
"""
import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "art"
BLENDER = r"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
TITLES = {"assault": "Assault", "light": "Light", "heavy": "Heavy"}
SHOWN = ("COUTURES", "CALAGE", "ALLEGEMENT", "SEMELLES", "DOIGTS", "TETE", "POIDS", "BRASSARDS", "FINALIZE", "Error", "Traceback")


def run(cmd, only=None):
    """Lance une commande ; n'en montre que les lignes qui comptent (`only` : debuts de ligne)."""
    start = time.time()
    done = subprocess.run([str(c) for c in cmd], cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace")
    for line in (done.stdout + done.stderr).splitlines():
        if only is None or any(key in line for key in only):
            print("    " + line.rstrip(), flush=True)
    if done.returncode:
        sys.exit(f"echec ({done.returncode}) : {' '.join(str(c) for c in cmd)}\n{done.stdout[-2000:]}\n{done.stderr[-2000:]}")
    return time.time() - start


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("levels", nargs="+", choices=list(TITLES))
    ap.add_argument("--skip", nargs="+", default=[], choices=["join", "skins"], help="etapes deja faites")
    ap.add_argument("--no-pack", action="store_true", help="ne range pas le resultat dans le jeu")
    args = ap.parse_args()
    assets = json.loads((ART / "assets.json").read_text(encoding="utf-8"))
    py = sys.executable
    for level in args.levels:
        asset_id = "soldier_" + level
        asset = assets[asset_id]
        folder = ART / asset_id
        joined = folder / "parts" / f"{asset_id}.glb"
        has_parts = bool(asset.get("parts")) and all((folder / "parts" / f"{name}.glb").exists() for name in asset["parts"])
        print(f"{asset_id}" + ("" if has_parts else " (sans tete ni mains a part : morceaux absents)"), flush=True)
        if has_parts and "join" not in args.skip:
            print(f"  morceaux greffes ({run([py, 'tools/parts.py', asset_id, '--only', 'join'], ()):.0f} s)", flush=True)
        source = joined if has_parts and joined.exists() else folder / "raw.glb"
        seconds = run([BLENDER, "--background", "--python", "tools/blender/finalize_prop.py", "--", source, folder / "body.glb",
                       "--height", asset.get("height_m", 1.8), "--tilt", asset.get("tilt", 0), "--info", folder / "body.json"], SHOWN)
        print(f"  mis au propre ({seconds:.0f} s)", flush=True)
        cmd = [BLENDER, "--background", "--python", "tools/blender/skin_soldier.py", "--", folder / "body.glb", folder / "skinned.glb",
               "--level", TITLES[level], "--info", folder / "skinned.json"]
        if source == joined:
            cmd += ["--tiles", folder / "parts" / f"{asset_id}_tiles.json"]
        print(f"  peau et brassards ({run(cmd, SHOWN):.0f} s)", flush=True)
        if "skins" not in args.skip:
            print(f"  tenues ({run([py, 'tools/soldier_skin.py', level], ('silhouette',)):.0f} s)", flush=True)
    if not args.no_pack:
        run([py, "tools/soldier_pack.py"])
        print("a faire maintenant : godot --headless --path game --import ; python tools/soldier_pack.py --godot ; "
              "godot --headless --path game --import")


if __name__ == "__main__":
    main()
