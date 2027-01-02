"""Redonne a un modele TRELLIS les matieres de sa photographie source, sous tous les angles.

    python tools/repaint.py <entree.glb> <sortie.glb> --photo art/<id>/img_s<n>.png --what "the wagon"
    python tools/repaint.py art/<id>/raw.glb <sortie.glb> --what "man" --preset character \
                            --photo art/<id>/vue_front.png:0 --photo art/<id>/vue_back.png:180 \
                            --photo art/<id>/vue_right.png:90 --photo art/<id>/vue_left.png:270
                            [--preset prop|character] [--views az:el[:zoom:visee] ...] [--details "..."]
                            [--strength 0.5] [--gpu 0] [--work dossier]

TRELLIS repeint le modele d'apres une description de l'image : les couleurs derivent, les motifs et les visages se
perdent, et ce que l'image ne montre pas est invente. Ici :

  1. le modele est rendu tout autour (tools/blender/preview.py), plus des gros plans pour un personnage. Le fond
     gris moyen de ces rendus compte : sur un fond clair comme celui de la photographie, FLUX superpose la
     photographie au rendu (un fantome de l'objet dans son cadrage d'origine) ;
  2. chaque rendu est repeint par FLUX en partant du rendu lui-meme (la forme et la place ne bougent pas) avec la
     photographie source en reference (les matieres, les couleurs, le grain reviennent). Avec plusieurs --photo
     (image:azimut, les vues de tools/views.py), chaque rendu prend en reference la photographie la plus proche
     de son angle : le dos du modele est repeint d'apres la vue de dos, tout en gardant sa propre forme ;
  3. tools/reproject.py reporte ces images sur la texture : en chaque point la vue la mieux placee l'emporte.

Seule l'image de couleur change : le maillage et son depliage restent ceux d'origine, donc un modele deja mis au
propre ou deja anime garde tout le reste. Les images intermediaires restent dans --work pour controle.

Blender et FLUX tournent sur la carte --gpu (index CUDA ; 0 = RTX 4070 sur cette machine).
"""
import argparse
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BLENDER = r"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
SD_CLI = Path("C:/ai/bin/sd/cuda/current/sd-cli.exe")
SD_MODELS = Path("C:/ai/models/sd-catalog/image")

# azimut:elevation[:zoom:visee] ; visee = hauteur de 0 (bas) a 1 (haut)
PRESETS = {
    # un objet pose au sol : le tour a hauteur d'homme, puis de plus haut pour le dessus
    "prop": ["0:12:1.15:0.5", "60:12:1.15:0.5", "120:12:1.15:0.5", "180:12:1.15:0.5", "240:12:1.15:0.5", "300:12:1.15:0.5",
             "30:50:1.15:0.5", "150:50:1.15:0.5", "270:50:1.15:0.5"],
    # un personnage en A : le tour, puis la tete de pres (c'est elle qu'on regarde), puis les epaules d'en haut
    "character": ["0:0", "180:0", "90:0", "270:0", "45:5", "315:5", "135:5", "225:5",
                  "0:0:3.4:0.91", "55:0:3.4:0.91", "305:0:3.4:0.91", "180:0:3.4:0.91", "110:0:3.4:0.91", "250:0:3.4:0.91",
                  "0:55:2.0:0.85", "180:55:2.0:0.85"],
}
PROMPT = ("A real studio photograph of this exact {what}, same viewpoint, same outline, same position and size in the "
          "frame: every part stays exactly where it is. It has the real materials, the real colors, the fine details and "
          "the photographic quality of the {what} in the reference image. {details} Soft even studio lighting, no cast "
          "shadow, plain light grey seamless background, photorealistic, highly detailed, sharp focus. No text, no logo.")


def run(cmd, log):
    with open(log, "w", encoding="utf-8", errors="replace") as f:
        return subprocess.call([str(c) for c in cmd], stdout=f, stderr=subprocess.STDOUT)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--photo", required=True, action="append",
                    help="la photographie dont le modele est tire ; plusieurs : image:azimut (0 face, 90, 180 dos, 270)")
    ap.add_argument("--what", required=True, help="ce que c'est, en anglais : \"the wagon\", \"the man\"")
    ap.add_argument("--details", default="", help="phrase en plus dans la consigne (matieres a respecter)")
    ap.add_argument("--preset", choices=sorted(PRESETS), default="prop")
    ap.add_argument("--views", nargs="+", help="angles a la place de ceux du --preset")
    ap.add_argument("--strength", type=float, default=0.42, help="liberte laissee a FLUX : plus haut, plus de matiere mais la forme derive")
    ap.add_argument("--size", type=int, default=1024)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--gpu", type=int, default=0)
    ap.add_argument("--work", help="dossier des images intermediaires (defaut : <sortie>_vues)")
    ap.add_argument("--keep-views", action="store_true", help="reprend les images deja presentes dans --work")
    ap.add_argument("--fill", action="store_true",
                    help="ce qu'aucune vue ne montre prend la couleur de la surface vue la plus proche (toujours pour un personnage)")
    args = ap.parse_args()

    src, dst = Path(args.src).resolve(), Path(args.dst).resolve()
    work = Path(args.work) if args.work else dst.with_name(dst.stem + "_vues")
    work.mkdir(parents=True, exist_ok=True)
    prompt = PROMPT.format(what=args.what, details=args.details)
    dev = f"cuda{args.gpu}"
    photos = []                                     # (azimut, image)
    for item in args.photo:
        path, _, angle = item.rpartition(":") if item.rsplit(":", 1)[-1].replace(".", "").isdigit() else (item, "", "0")
        photos.append((float(angle), path))

    def reference(az):
        return min(photos, key=lambda p: abs((p[0] - float(az) + 180.0) % 360.0 - 180.0))[1]
    specs = []
    for number, view in enumerate(args.views or PRESETS[args.preset]):
        bits = view.split(":")
        az, el = bits[0], bits[1]
        zoom, aim = (bits[2], bits[3]) if len(bits) == 4 else ("1", "0.5")
        render = work / f"v{number:02d}_rendu.png"
        paint = work / f"v{number:02d}_repeint.png"
        start = time.time()
        if not (args.keep_views and render.exists()):
            code = run([BLENDER, "--background", "--python", ROOT / "tools/blender/preview.py", "--", src, render,
                        "--views", az, "--elev", el, "--size", args.size, "--zoom", zoom, "--aim", aim, "--flat"], work / f"v{number:02d}_rendu.log")
            if code != 0 or not render.exists():
                sys.exit(f"rendu en echec, voir {work / f'v{number:02d}_rendu.log'}")
        if not (args.keep_views and paint.exists()):
            code = run([SD_CLI,
                        "--diffusion-model", SD_MODELS / "diffusion_models/flux3-image-klein-Q8_0.gguf",
                        "--llm", SD_MODELS / "text_encoders/Qwen3VL-4B-Instruct-Q8_0.gguf",
                        "--llm_vision", SD_MODELS / "text_encoders/mmproj-Qwen3VL-4B-Instruct-Q8_0.gguf",
                        "--vae", SD_MODELS / "vae/flux2-vae.safetensors",
                        "--cfg-scale", "1.0", "--steps", "16", "--sampling-method", "euler",
                        "--attn-type", "off,diffusion=flash", "--offload-to-cpu", "--max-vram", "-1",
                        "--backend", f"diffusion={dev},te={dev},vae={dev}",
                        "-W", args.size, "-H", args.size, "-s", args.seed, "-p", prompt,
                        "-i", render, "--strength", args.strength, "-r", reference(az), "-o", paint], work / f"v{number:02d}_repeint.log")
            if code != 0 or not paint.exists():
                sys.exit(f"repeint en echec, voir {work / f'v{number:02d}_repeint.log'}")
        print(f"vue {number} ({view}) : {time.time() - start:.0f} s", flush=True)
        specs += ["--view", f"{paint}:{az}:{el}:{zoom}:{aim}"]
    code = subprocess.call([sys.executable, str(ROOT / "tools/reproject.py"), str(src), str(dst), "--equal", "--esrgan", str(args.gpu),
                            "--debug", str(work / "controle"), *(["--fill"] if args.fill or args.preset == "character" else []),
                            *specs])
    sys.exit(code)


if __name__ == "__main__":
    main()
