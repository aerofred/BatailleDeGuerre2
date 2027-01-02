"""Vues de dos et de profil d'un personnage, tirees de son image de face (FLUX, l'image en reference).

    python tools/views.py <id> [--seed 1] [--gpu 0] [--only front back right left] [--force]

Ecrit art/<id>/vue_back.png, vue_right.png et vue_left.png : le meme personnage, meme tenue, vu de dos et des
deux profils. Elles servent a tools/reproject.py, qui reporte les points des images sur la texture du modele.

Reglage "views" de l'element dans art/assets.json (facultatif) :
    "front" : une retouche de l'image de face, en anglais ("the headband has no loose end..."). L'image
              retouchee, art/<id>/vue_front.png, remplace alors l'image retenue pour le modele et pour les
              autres vues. A faire quand pixal3d tire une forme fausse d'un detail de l'image : il ne voit que
              la face et invente le reste (un pan de bandeau pres de l'oreille devient un capuchon).
    "back", "right", "left" : une precision ajoutee a la consigne de cette vue.
"""
import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "art"
SD_CLI = Path("C:/ai/bin/sd/cuda/current/sd-cli.exe")
SD_MODELS = Path("C:/ai/models/sd-catalog/image")

END = ("Same size in the frame, whole body from head to feet, centered, soft even studio lighting, no cast shadow, "
       "plain light grey seamless background, photorealistic, sharp focus.")
PROMPTS = {
    "front": "Exactly the same photograph of the same person: same face, same expression, same clothes, same pose, "
             "same framing, same lighting, same light grey background. Only one change: {note}",
    "back": "The exact same person in the exact same outfit and the same A-pose, photographed from directly behind: "
            "back view, we see the back of the head, the back of the clothes, the back of the arms and of the legs. "
            "Arms held 45 degrees away from the body, palms not visible. {note} " + END,
    "right": "The exact same person in the exact same outfit, photographed in strict side profile from their right "
             "side: the camera is on their right, they face the left edge of the picture, we see the right ear, the "
             "right shoulder, the right arm held away from the body toward the camera, the right leg. Orthographic "
             "side view. {note} " + END,
    "left": "The exact same person in the exact same outfit, photographed in strict side profile from their left "
            "side: the camera is on their left, they face the right edge of the picture, we see the left ear, the "
            "left shoulder, the left arm held away from the body toward the camera, the left leg. Orthographic side "
            "view. {note} " + END,
}


def front_image(asset_id):
    """L'image de face du personnage : la retouchee si elle existe, sinon l'image retenue."""
    fixed = ART / asset_id / "vue_front.png"
    if fixed.exists():
        return fixed
    pick = json.loads((ART / asset_id / "pick.json").read_text(encoding="utf-8"))["image_seed"]
    return ART / asset_id / f"img_s{pick}.png"


def generate(reference, out, prompt, seed, gpu):
    dev = f"cuda{gpu}"
    cmd = [SD_CLI,
           "--diffusion-model", SD_MODELS / "diffusion_models/flux3-image-klein-Q8_0.gguf",
           "--llm", SD_MODELS / "text_encoders/Qwen3VL-4B-Instruct-Q8_0.gguf",
           "--llm_vision", SD_MODELS / "text_encoders/mmproj-Qwen3VL-4B-Instruct-Q8_0.gguf",
           "--vae", SD_MODELS / "vae/flux2-vae.safetensors",
           "--cfg-scale", "1.0", "--steps", "16", "--sampling-method", "euler",
           "--attn-type", "off,diffusion=flash", "--offload-to-cpu", "--max-vram", "-1",
           "--backend", f"diffusion={dev},te={dev},vae={dev}",
           "-W", "1024", "-H", "1024", "-s", seed, "-p", prompt, "-r", reference, "-o", out]
    start = time.time()
    with open(out.with_suffix(".log"), "w", encoding="utf-8", errors="replace") as f:
        code = subprocess.call([str(c) for c in cmd], stdout=f, stderr=subprocess.STDOUT)
    if code != 0 or not out.exists():
        sys.exit(f"echec de la vue {out.name} (code {code}), voir {out.with_suffix('.log')}")
    out.with_suffix(".log").unlink()
    print(f"{out}  ({time.time() - start:.0f} s)", flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("id")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--gpu", type=int, default=0)
    ap.add_argument("--only", nargs="+", choices=list(PROMPTS), help="ne faire que ces vues")
    ap.add_argument("--force", action="store_true", help="refaire les vues deja faites")
    args = ap.parse_args()

    assets = json.loads((ART / "assets.json").read_text(encoding="utf-8"))
    if args.id not in assets:
        sys.exit(f"{args.id} n'est pas dans art/assets.json")
    notes = assets[args.id].get("views", {})
    todo = args.only or [name for name in PROMPTS if name != "front" or notes.get("front")]
    for name in todo:                       # la face d'abord : les autres vues partent d'elle
        out = ART / args.id / f"vue_{name}.png"
        if out.exists() and not args.force:
            print("deja fait :", out)
            continue
        if name == "front":
            if not notes.get("front"):
                sys.exit('pas de retouche de face : reglage "views": {"front": "..."} absent')
            pick = json.loads((ART / args.id / "pick.json").read_text(encoding="utf-8"))["image_seed"]
            reference = ART / args.id / f"img_s{pick}.png"
        else:
            reference = front_image(args.id)
        generate(reference, out, PROMPTS[name].format(note=notes.get(name, "")).replace("  ", " "), args.seed, args.gpu)


if __name__ == "__main__":
    main()
