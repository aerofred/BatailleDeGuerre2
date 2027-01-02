#!/usr/bin/env python3
"""Ciel photographie des cartes de jour : telecharge le panorama HDR de Poly Haven (CC0) et plafonne son soleil.

  python tools/fetch_sky.py

Le panorama sert de fond et de lumiere ambiante. Son soleil vaut des dizaines de milliers de fois le bleu du
ciel : laisse tel quel, il eclairerait la scene une seconde fois, sans ombres, en plus de la lumiere du
soleil de la carte (sol delave, ombres bouchees). On le plafonne donc a PLAFOND : il reste un disque blanc,
que l'eblouissement du rendu fait rayonner, et la lumiere ambiante redevient celle du ciel seul.

La position du soleil dans l'image (SKY_SUN de tools/build_map.py) est affichee pour controle.
"""
import pathlib
import sys
import urllib.request

import cv2
import numpy as np

NOM = "kloofendal_48d_partly_cloudy_puresky"
PLAFOND = 5.0
CIEL = pathlib.Path(__file__).resolve().parent.parent / "game" / "assets" / "sky"


def main():
    dst = CIEL / f"{NOM}_2k.hdr"
    CIEL.mkdir(parents=True, exist_ok=True)
    if not dst.exists() or "--force" in sys.argv:
        url = f"https://dl.polyhaven.org/file/ph-assets/HDRIs/hdr/2k/{NOM}_2k.hdr"
        req = urllib.request.Request(url, headers={"User-Agent": "asset-fetch"})
        with urllib.request.urlopen(req, timeout=300) as response:
            data = response.read()
        if not data.startswith(b"#?RADIANCE"):
            sys.exit(f"contenu inattendu : {url}")
        dst.write_bytes(data)
    image = cv2.imdecode(np.frombuffer(dst.read_bytes(), np.uint8), cv2.IMREAD_ANYDEPTH | cv2.IMREAD_COLOR)
    light = image.sum(axis=2)
    ys, xs = np.nonzero(light > light.max() * 0.5)
    h, w = light.shape
    print(f"soleil : {(xs.mean() / w - 0.5) * 360:.1f} degres a droite du centre, {90 - ys.mean() / h * 180:.1f} degres de hauteur")
    if image.max() > PLAFOND * 1.01:
        # On garde la teinte : chaque pixel trop fort est ramene au plafond par sa composante la plus forte.
        peak = image.max(axis=2, keepdims=True)
        image = image * np.minimum(1.0, PLAFOND / np.maximum(peak, 1e-6))
        ok, data = cv2.imencode(".hdr", image.astype(np.float32))
        if not ok:
            sys.exit("ecriture du panorama impossible")
        dst.write_bytes(data.tobytes())
        print(f"soleil plafonne a {PLAFOND} : moyenne du ciel {image.mean():.2f}")
    else:
        print(f"deja plafonne : moyenne du ciel {image.mean():.2f}")


if __name__ == "__main__":
    main()
