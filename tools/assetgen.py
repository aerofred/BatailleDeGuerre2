"""Chaine de generation des modeles : texte -> image (FLUX.3) -> modele 3D (TRELLIS.2).

    python tools/assetgen.py image <id> [--seeds 1 2 3] [--gpu 0]
    python tools/assetgen.py mesh  <id> --pick <seed> [--gpu 1] [--seed 42]

Les consignes et reglages de chaque modele sont dans art/assets.json. Les sorties vont dans
art/<id>/ : img_s<graine>.png, puis raw.glb (le raw.ply et les raw_*.png que TRELLIS ecrit a cote sont
supprimes aussitot : rien ne s'en sert). La mise au propre (echelle, origine, export vers le jeu)
est faite ensuite par Blender (tools/blender/).

Index CUDA de cette machine avec l'eGPU branche : 0 = RTX 4070 SUPER, 1 = RTX 5080.
"""
import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "art"
MANIFEST = ART / "assets.json"

SD_CLI = Path("C:/ai/bin/sd/cuda/current/sd-cli.exe")
SD_MODELS = Path("C:/ai/models/sd-catalog/image")
TRELLIS_CLI = Path("C:/ai/bin/trellis/current/trellis-cli.exe")
TRELLIS_MODELS = Path("C:/ai/models/3d/TRELLIS.2")

# Ajoute a toutes les consignes : ce qui fait une bonne image pour la 3D.
STUDIO = ("Single isolated object, whole object visible and centered, nothing cropped, "
          "soft even studio lighting, no cast shadow, plain light grey seamless background, "
          "photorealistic, highly detailed, sharp focus. No text, no logo.")


def load(asset_id):
    assets = json.loads(MANIFEST.read_text(encoding="utf-8"))
    if asset_id not in assets:
        sys.exit(f"modele inconnu : {asset_id} (connus : {', '.join(sorted(assets))})")
    return assets[asset_id]


def run(cmd, log):
    start = time.time()
    with open(log, "w", encoding="utf-8", errors="replace") as f:
        code = subprocess.call([str(c) for c in cmd], stdout=f, stderr=subprocess.STDOUT)
    return code, time.time() - start


def cmd_image(args):
    asset = load(args.id)
    out_dir = ART / args.id
    out_dir.mkdir(parents=True, exist_ok=True)
    width, height = asset.get("size", [1024, 1024])
    # "background" : la couleur du fond, pour un objet clair et ajoure que le detourage confondrait avec le fond gris
    prompt = asset["prompt"] + " " + STUDIO.replace("light grey", asset.get("background", "light grey"))
    dev = f"cuda{args.gpu}"
    for seed in args.seeds or asset.get("seeds", [1, 2, 3]):
        out = out_dir / f"img_s{seed}.png"
        if out.exists() and not args.force:
            print("deja fait :", out)
            continue
        cmd = [SD_CLI,
               "--diffusion-model", SD_MODELS / "diffusion_models/flux3-image-klein-Q8_0.gguf",
               "--llm", SD_MODELS / "text_encoders/Qwen3VL-4B-Instruct-Q8_0.gguf",
               "--llm_vision", SD_MODELS / "text_encoders/mmproj-Qwen3VL-4B-Instruct-Q8_0.gguf",
               "--vae", SD_MODELS / "vae/flux2-vae.safetensors",
               "--cfg-scale", "1.0", "--steps", "16", "--sampling-method", "euler",
               "--attn-type", "off,diffusion=flash", "--offload-to-cpu", "--max-vram", "-1",
               "--backend", f"diffusion={dev},te={dev},vae={dev}",
               "-W", width, "-H", height, "-s", seed, "-p", prompt, "-o", out]
        for ref in asset.get("refs", []):
            cmd += ["-r", ROOT / ref]
        code, secs = run(cmd, out.with_suffix(".log"))
        if code != 0 or not out.exists():
            sys.exit(f"echec image {args.id} graine {seed} (code {code}), voir {out.with_suffix('.log')}")
        print(f"{out}  ({secs:.0f} s)", flush=True)


def cmd_mesh(args):
    asset = load(args.id)
    out_dir = ART / args.id
    image = out_dir / f"img_s{args.pick}.png"
    if (out_dir / "vue_front.png").exists():       # l'image de face retouchee (tools/views.py) passe devant
        image = out_dir / "vue_front.png"
    if not image.exists():
        sys.exit(f"image absente : {image}")
    opts = asset.get("trellis", {})
    out = out_dir / "raw.glb"
    cmd = [TRELLIS_CLI, image, out, "--models", TRELLIS_MODELS, "--gpu", args.gpu, "--require-gpu",
           "--res", opts.get("res", 1024), "--faces", opts.get("faces", 60000),
           "--atlas", opts.get("atlas", 2048), "--seed", args.seed or opts.get("seed", 42),
           "--normal-map", "on", "--webp", "off", "--dump-bg", "--verbose"]
    if opts.get("cull", True):          # "cull": false garde les faces cachees (un tri qui troue le modele)
        cmd.append("--cull-hidden")
    if opts.get("model"):
        cmd += ["--model", opts["model"]]
    code, secs = run(cmd, out_dir / "raw.log")
    if code != 0 or not out.exists():
        sys.exit(f"echec modele {args.id} (code {code}), voir {out_dir / 'raw.log'}")
    # TRELLIS ecrit aussi raw.ply (le maillage dense sans texture, une centaine de Mo) et des images de
    # controle (la decoupe du fond, les textures deja rangees dans raw.glb) : rien ne les lit
    for extra in ("raw.ply", "raw_base.png", "raw_cutout.png", "raw_normal.png", "raw_orm.png"):
        (out_dir / extra).unlink(missing_ok=True)
    (out_dir / "pick.json").write_text(json.dumps(
        {"image_seed": args.pick, "trellis_seed": args.seed or opts.get("seed", 42)}), encoding="utf-8")
    print(f"{out}  {out.stat().st_size / 1e6:.1f} Mo  ({secs:.0f} s)", flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("image", help="genere les images candidates")
    p.add_argument("id")
    p.add_argument("--seeds", type=int, nargs="+")
    p.add_argument("--gpu", type=int, default=0)
    p.add_argument("--force", action="store_true")
    p.set_defaults(func=cmd_image)
    p = sub.add_parser("mesh", help="transforme l'image retenue en modele 3D")
    p.add_argument("id")
    p.add_argument("--pick", type=int, required=True, help="graine de l'image retenue")
    p.add_argument("--seed", type=int, help="graine TRELLIS")
    p.add_argument("--gpu", type=int, default=1)
    p.set_defaults(func=cmd_mesh)
    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
