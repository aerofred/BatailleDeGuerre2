"""Verrou des cartes graphiques, partage avec les autres sessions de la machine (GuerreDeLOmbre).

    python tools/gpulock.py <carte> "<ce qu'on fait>" -- commande arguments...

Prend le verrou de la carte, lance la commande, rend le verrou. <carte> : index CUDA, 0 = RTX 4070 SUPER
(celle de l'ecran : un seul travail a la fois, leger ; les captures Godot et les rendus Blender le prennent
aussi), 1 = RTX 5080 (TRELLIS / pixal3d seulement sur celle-ci). "0,1" prend les deux, dans l'ordre.

Le protocole, commun aux sessions : un fichier par carte, C:/Worldspaces/gpu-locks/cuda<N>.lock, cree en
exclusivite ; quatre lignes (session, PID Windows du detenteur, commande, heure) ; efface a la fin du travail.
Un verrou dont le PID n'existe plus est perime : on relit 2 s plus tard, et si c'est toujours le meme PID mort
on l'efface. Un verrou par travail (une forme, un repeint), rendu entre deux travaux.

File d'attente (premier arrive, premier servi) : en arrivant on pose un billet
C:/Worldspaces/gpu-locks/cuda<N>.queue/<millisecondes epoch sur 13 chiffres>-<PID>.ticket (deux lignes : session,
commande). Seul le plus ancien billet (tri par nom) dont le PID vit peut creer le verrou ; le billet est ote en
prenant le verrou ; un billet dont le PID est mort est ote par n'importe qui. Sans cela, celui qui enchaine ses
travaux reprend le verrou a chaque fois et l'autre session n'a jamais la main.
"""
import ctypes
import os
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

LOCKS = Path("C:/Worldspaces/gpu-locks")
SESSION = "BattleOfDuty en Godot"
POLL = 0.02


def alive(pid):
    """Le processus Windows `pid` existe-t-il encore ?"""
    if os.name != "nt":
        try:
            os.kill(pid, 0)
            return True
        except OSError:
            return False
    handle = ctypes.windll.kernel32.OpenProcess(0x1000, False, int(pid))    # PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        return False
    code = ctypes.c_ulong()
    ok = ctypes.windll.kernel32.GetExitCodeProcess(handle, ctypes.byref(code))
    ctypes.windll.kernel32.CloseHandle(handle)
    return bool(ok) and code.value == 259                                    # STILL_ACTIVE


def holder(path):
    """(session, pid) du verrou, ou None s'il n'existe pas ou n'est pas lisible."""
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        return lines[0].strip(), int(lines[1].strip())
    except (OSError, IndexError, ValueError):
        return None


def acquire(gpu, what):
    LOCKS.mkdir(parents=True, exist_ok=True)
    path = LOCKS / f"cuda{gpu}.lock"
    queue = LOCKS / f"cuda{gpu}.queue"
    queue.mkdir(parents=True, exist_ok=True)
    me = os.getpid()
    ticket = queue / f"{int(time.time() * 1000):013d}-{me}.ticket"
    ticket.write_text(f"{SESSION}\n{what}\n", encoding="utf-8")
    told = False
    checked = 0.0
    try:
        while True:
            try:
                older = sorted(p.name for p in queue.glob("*.ticket") if p.name < ticket.name)
            except OSError:
                older = []
            if not older:
                try:
                    fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
                except OSError:                      # pris, ou en cours d'effacement par l'autre
                    pass
                else:
                    with os.fdopen(fd, "w", encoding="utf-8") as fh:
                        fh.write(f"{SESSION}\n{me}\n{what}\n{time.strftime('%Y-%m-%d %H:%M:%S')}\n")
                    return path
            if time.time() - checked > 2.0:          # les morts : billets plus anciens, detenteur du verrou
                checked = time.time()
                for name in older:
                    try:
                        pid = int(name.split("-")[1].split(".")[0])
                    except (IndexError, ValueError):
                        continue
                    if not alive(pid):
                        try:
                            (queue / name).unlink()
                        except OSError:
                            pass
                who = holder(path)
                if who and not alive(who[1]):
                    time.sleep(2.0)
                    again = holder(path)
                    if again and again[1] == who[1] and not alive(again[1]):
                        print(f"[gpulock] verrou perime de cuda{gpu} ({who[0]}, PID {who[1]}) : efface", flush=True)
                        try:
                            path.unlink()
                        except OSError:
                            pass
                    continue
                if not told and (who or older):
                    print(f"[gpulock] cuda{gpu} : attente ({who[0] if who else 'file'}, "
                          f"{len(older)} billet(s) devant)", flush=True)
                    told = True
            time.sleep(POLL)
    finally:
        try:
            ticket.unlink()
        except OSError:
            pass


def release(path):
    who = holder(path)
    if who and who[1] == os.getpid():
        try:
            path.unlink()
        except OSError:
            pass


@contextmanager
def hold(gpus, what):
    """`with hold(1, "forme pixal3d")` : le verrou de la carte (ou des cartes, liste triee) le temps du bloc."""
    if isinstance(gpus, int):
        gpus = [gpus]
    taken = []
    try:
        for gpu in sorted(set(gpus)):
            taken.append(acquire(gpu, what))
        yield
    finally:
        for path in reversed(taken):
            release(path)


def main():
    if len(sys.argv) < 5 or sys.argv[3] != "--":
        sys.exit(__doc__)
    gpus = [int(g) for g in sys.argv[1].split(",")]
    start = time.time()
    with hold(gpus, sys.argv[2]):
        waited = time.time() - start
        if waited > 1:
            print(f"[gpulock] verrou obtenu apres {waited:.0f} s", flush=True)
        code = subprocess.call(sys.argv[4:])
    sys.exit(code)


if __name__ == "__main__":
    main()
