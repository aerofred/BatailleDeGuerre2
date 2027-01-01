"""Versions Windows, Mac et iOS du jeu, fabriquees depuis le PC ou depuis le Mac.

    python tools/export.py windows   -> build/windows/BatailleDeGuerre2.exe (un seul fichier)
    python tools/export.py mac       -> build/mac/BatailleDeGuerre2-mac.zip (application macOS)
    python tools/export.py ios       -> build/ios/xcode/ (projet Xcode a ouvrir sur le Mac)
    ... --check      ne rien fabriquer : verifier Godot, les modeles d'export, les preselections
    ... --prepare    s'arreter apres l'import (pour essayer la variante : godot --path build/<cible>/game)
    ... --clean      refaire tout l'import de la variante
    ... --arch=universal|x86_64|arm64   Mac : processeur vise (x86_64 par defaut : Mac Intel)
    ... --team=XXXXXXXXXX               iOS : identifiant d'equipe Apple (sinon choisi dans Xcode)

Les preselections sont dans game/export_presets.cfg (Windows, macOS, iOS) : on peut aussi exporter depuis
l'editeur Godot (Projet > Exporter). Les plans des cartes (scenes/maps/*.bin) ne sont pas des ressources
Godot : le filtre d'inclusion des preselections les ajoute au paquet.

Windows s'exporte depuis game/ tel quel. Mac et iOS passent par une copie du projet (build/<cible>/game,
hors du jeu), ou quelques lignes de project.godot changent (PROJECT) : l'ecran Retina rendu en points,
le telephone en paysage et ses textures en ASTC. Les reglages d'import d'un projet Godot valent pour
toutes les plates-formes : la copie evite de reimporter les textures du jeu du PC.

Il faut Godot de la version du projet et ses modeles d'export (windows_*.exe, macos.zip, ios.zip, tires de
Godot_v<version>_export_templates.tpz) :
    PC  : %APPDATA%/Godot/export_templates/<version>/
    Mac : ~/Library/Application Support/Godot/export_templates/<version>/   (Godot dans /Applications,
          ou son chemin dans la variable GODOT)
iOS : Godot ecrit le projet Xcode ; seul Xcode, sur un Mac, peut le compiler, le signer et le poser sur
l'appareil.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GAME = ROOT / "game"
BUILD = ROOT / "build"
NAME = "BatailleDeGuerre2"
PRESET = {"windows": "Windows", "mac": "macOS", "ios": "iOS"}
# le lanceur a console (BatailleDeGuerre2.console.exe) a son propre modele
TEMPLATES = {"windows": ["windows_release_x86_64.exe", "windows_release_x86_64_console.exe"], "mac": ["macos.zip"], "ios": ["ios.zip"]}
# lignes de project.godot ajoutees ou remplacees dans la copie, par section
PROJECT = {
    "mac": {
        # l'ecran Retina compte quatre points par point affiche : rendu en points
        "display": {"window/dpi/allow_hidpi": "false"},
    },
    "ios": {
        "display": {"window/handheld/orientation": "4"},      # paysage, dans les deux sens
        "rendering": {"textures/vram_compression/import_etc2_astc": "true"},
    },
}


def find_godot() -> Path:
    if os.environ.get("GODOT"):
        return Path(os.environ["GODOT"])
    if sys.platform == "darwin":
        return Path("/Applications/Godot.app/Contents/MacOS/Godot")
    winget = Path(os.environ.get("LOCALAPPDATA", "")) / ("Microsoft/WinGet/Packages/GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe/"
                                                        "Godot_v4.8-stable_win64_console.exe")
    if winget.exists():
        return winget
    found = shutil.which("godot")
    return Path(found) if found else winget


def templates_dir(version: str) -> Path:
    if sys.platform == "darwin":
        return Path.home() / "Library/Application Support/Godot/export_templates" / version
    if sys.platform == "win32":
        return Path(os.environ.get("APPDATA", "")) / "Godot/export_templates" / version
    return Path.home() / ".local/share/godot/export_templates" / version


def run(cmd, **kw):
    print(">", " ".join(str(c) for c in cmd), flush=True)
    return subprocess.run([str(c) for c in cmd], **kw)


def godot_version(godot: Path) -> str:
    """« 4.8.stable.official.6b1d9928d » -> « 4.8.stable » (le nom du dossier des modeles d'export)."""
    out = subprocess.run([str(godot), "--version"], capture_output=True, text=True).stdout.strip()
    parts = out.split(".")
    keep = []
    for part in parts:
        keep.append(part)
        if not part.isdigit():
            break
    return ".".join(keep)


def mirror(variant: Path):
    """Copie game/ dans la variante, sans son cache d'import (.godot), qui appartient a la variante."""
    variant.mkdir(parents=True, exist_ok=True)
    if sys.platform != "win32":
        done = run(["rsync", "-a", "--delete", "--exclude", ".godot", str(GAME) + "/", str(variant) + "/"])
        if done.returncode != 0:
            sys.exit("rsync : echec (%d)" % done.returncode)
        return
    done = run(["robocopy", GAME, variant, "/MIR", "/XD", ".godot", "/NFL", "/NDL", "/NJH", "/NP", "/MT:16", "/R:1", "/W:1"])
    if done.returncode >= 8:
        sys.exit("robocopy : echec (%d)" % done.returncode)


def patch_project(variant: Path, target: str, arch: str, team: str):
    changes = {section: dict(lines) for section, lines in PROJECT.get(target, {}).items()}
    if target == "mac" and arch != "x86_64":
        # un Mac a puce Apple (ou une application universelle) veut aussi les textures en ASTC
        changes.setdefault("rendering", {})["textures/vram_compression/import_etc2_astc"] = "true"
    path = variant / "project.godot"
    text = path.read_text(encoding="utf-8")
    for section, lines in changes.items():
        head = "[%s]" % section
        if head not in text:
            text = text.rstrip("\n") + "\n\n" + head + "\n"
        before, after = text.split(head, 1)
        body, sep, rest = after.partition("\n[")
        for key, value in lines.items():
            if re.search(r"^%s=" % re.escape(key), body, flags=re.M):
                body = re.sub(r"^%s=.*$" % re.escape(key), lambda _m: "%s=%s" % (key, value), body, flags=re.M)
            else:
                body = body.rstrip("\n") + "\n%s=%s\n" % (key, value)
        text = before + head + body + sep + rest
    path.write_text(text, encoding="utf-8", newline="\n")
    presets = variant / "export_presets.cfg"
    text = presets.read_text(encoding="utf-8")
    if target == "mac":
        text = replace_once(text, 'binary_format/architecture="x86_64"\napplication/bundle_identifier', 'binary_format/architecture="%s"\napplication/bundle_identifier' % arch)
        if arch != "x86_64":
            text = replace_once(text, "notarization/notarization=0\ntexture_format/s3tc_bptc=true\ntexture_format/etc2_astc=false",
                                "notarization/notarization=0\ntexture_format/s3tc_bptc=true\ntexture_format/etc2_astc=true")
    if target == "ios":
        text = replace_once(text, 'application/app_store_team_id="0000000000"', 'application/app_store_team_id="%s"' % team)
    presets.write_text(text, encoding="utf-8", newline="\n")


def replace_once(text: str, old: str, new: str) -> str:
    """Une preselection retouchee a la main ne doit pas faire echouer le remplacement en silence."""
    if text.count(old) != 1:
        sys.exit("export_presets.cfg : ligne attendue introuvable (%s)" % old.splitlines()[0])
    return text.replace(old, new)


def check(godot: Path, target: str) -> bool:
    ok = True
    print("Godot            : %s %s" % (godot, "" if godot.exists() else "(INTROUVABLE : donner son chemin dans la variable GODOT)"))
    if not godot.exists():
        return False
    version = godot_version(godot)
    folder = templates_dir(version)
    print("version          : %s" % version)
    for name in TEMPLATES[target]:
        present = (folder / name).exists()
        ok = ok and present
        print("modele d'export  : %s %s" % (folder / name, "" if present else "(ABSENT)"))
    presets = (GAME / "export_presets.cfg").read_text(encoding="utf-8")
    present = 'name="%s"' % PRESET[target] in presets
    ok = ok and present
    print("preselection     : %s %s" % (PRESET[target], "" if present else "(ABSENTE de game/export_presets.cfg)"))
    plans = sorted(p.name for p in (GAME / "scenes/maps").glob("*.bin"))
    print("plans des cartes : %d (%s)" % (len(plans), ", ".join(plans)))
    if target == "mac" and sys.platform != "darwin":
        print("note             : fabriquee hors du Mac, l'application n'est signee qu'ad hoc ; au premier lancement, macOS demande de l'autoriser (Reglages Systeme, Confidentialite et securite, Ouvrir quand meme).")
    if target == "ios":
        print("note             : le resultat est un projet Xcode ; il se compile et se signe dans Xcode, sur le Mac.")
    return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("target", choices=["windows", "mac", "ios"])
    ap.add_argument("--check", action="store_true", help="verifier l'outillage, sans rien fabriquer")
    ap.add_argument("--prepare", action="store_true", help="copier et importer, sans exporter")
    ap.add_argument("--clean", action="store_true", help="effacer le cache d'import de la variante avant")
    ap.add_argument("--arch", default="x86_64", choices=["universal", "x86_64", "arm64"], help="Mac : processeur vise")
    ap.add_argument("--team", default="0000000000", help="iOS : identifiant d'equipe Apple (dix caracteres)")
    args = ap.parse_args()
    godot = find_godot()
    ready = check(godot, args.target)
    if args.check:
        print("pret" if ready else "il manque quelque chose (voir ci-dessus)")
        sys.exit(0 if ready else 1)
    if not ready:
        sys.exit("il manque quelque chose (voir ci-dessus)")
    started = time.time()
    folder = BUILD / args.target
    folder.mkdir(parents=True, exist_ok=True)
    project = GAME
    if args.target != "windows":
        project = folder / "game"
        if args.clean:
            shutil.rmtree(project / ".godot", ignore_errors=True)
        mirror(project)
        patch_project(project, args.target, args.arch, args.team)
    # l'import : Godot convertit modeles, textures et sons (long la premiere fois), sans carte graphique
    log = folder / "import.log"
    with open(log, "w", encoding="utf-8", errors="replace") as out:
        run([godot, "--headless", "--path", project, "--import"], stdout=out, stderr=subprocess.STDOUT)
    errors = [line for line in log.read_text(encoding="utf-8", errors="replace").splitlines() if "ERROR" in line]
    print("import : %d min, %d erreur(s) (journal : %s)" % ((time.time() - started) / 60, len(errors), log), flush=True)
    for line in errors[:10]:
        print("  ", line)
    if args.prepare:
        return
    if args.target == "windows":
        out = folder / (NAME + ".exe")
    elif args.target == "mac":
        out = folder / (NAME + "-mac.zip")
    else:
        xcode = folder / "xcode"
        shutil.rmtree(xcode, ignore_errors=True)
        xcode.mkdir(parents=True)
        out = xcode / (NAME + ".ipa")
    log = folder / "export.log"
    with open(log, "w", encoding="utf-8", errors="replace") as stream:
        done = run([godot, "--headless", "--path", project, "--export-release", PRESET[args.target], out], stdout=stream, stderr=subprocess.STDOUT)
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines()
    for line in [l for l in lines if "ERROR" in l or "WARNING" in l][:20]:
        print("  ", line)
    print("export : code %d, %d min en tout -> %s (journal : %s)" % (done.returncode, (time.time() - started) / 60, out.parent, log), flush=True)
    # Godot peut rendre 0 sans avoir rien ecrit : le resultat doit etre la
    made = (out.parent / (NAME + ".xcodeproj")) if args.target == "ios" else out
    if done.returncode == 0 and not made.exists():
        sys.exit("export : %s n'a pas ete ecrit (voir le journal)" % made)
    sys.exit(done.returncode)


if __name__ == "__main__":
    main()
