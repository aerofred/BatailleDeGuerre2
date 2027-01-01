# Bataille de Guerre 2

Refonte de BattleOfDuty (`..\BattleOfDuty`, C++/SDL3) sous Godot 4.8, écrite en fichiers texte
(GDScript, scènes `.tscn`) comme GuerreDeLOmbre. BattleOfDuty sert de spécification : mêmes armes,
mêmes vitesses, mêmes règles ; ses modèles et ses sons sont repris tels quels.

## Lancer

`Jouer.bat` (Godot 4.8 installé par winget) ; sur le Mac, `sh jouer.sh` (Godot dans `/Applications`, ou son
chemin dans la variable `GODOT`). Options utiles, après le nom :

    Jouer.bat --solo --mode=tdm --bots=11              partie solo sans passer par le menu
    Jouer.bat --solo --mode=mission --map=harbor --bots=3   le raid des Quais avec trois coéquipiers
    Jouer.bat --host --bots=8                          héberger sur le réseau local (port UDP 27960)
    Jouer.bat --join=192.168.1.20                      rejoindre par adresse

Modes : `ffa`, `tdm`, `ctf`, `assault`, `survival`, `mission`. Cartes : `proving`, `village`, `airport`,
`harbor`, `summit`, `valley`. F1 en jeu rappelle les touches. Profil et réglages :
`%APPDATA%\Godot\app_userdata\Bataille de Guerre 2` (un lancement avec des options de mise au point n'y
écrit rien).

## Ce qui est fait

- Socle : menus, réglages, classes, manette, son, commandes tactiles (non essayées sur appareil).
- Le soldat à pied : déplacement, échelles, chutes, noyade, six armes, pistolet à silencieux des raids,
  grenades, couteau, vue subjective et par-dessus l'épaule.
- Six cartes, écrites à partir des plans de BattleOfDuty (`tools/dump_maps.cpp` puis `tools/build_map.py`) :
  Terrain d'essai, Village, Aéroport, Quais de Manhattan (nuit), Pic Sentinelle (hiver, téléphérique),
  Val de Corre (mission seulement). La navigation des bots est cuite à l'avance (`--bake-nav`).
- Six modes : chacun pour soi, match à mort par équipe, capture du drapeau, assaut (points de passage),
  survie (vagues), mission.
- Trois missions à six objectifs : Val de Corre (relais, documents, pont, convoi, dépôt, extraction),
  raid des Quais et raid du Pic Sentinelle (discrétion, soupçon des gardes, alerte, sabotage, extraction).
  L'hôte commande l'escouade : T ouvre les ordres (suivez-moi, en position, allez là, objectif, éliminez,
  ne tirez pas / tir libre) ; Tab ouvre la carte tactique ; N baisse les lunettes de vision nocturne
  (raid de nuit).
- Bots (cinq niveaux) : ils suivent la consigne du mode (drapeau, zone, garde, ronde, convoi, ordres).
- Réseau local : héberger, annonce sur le réseau, rejoindre, 32 joueurs, les bots cèdent la place ; l'état
  des modes (drapeaux, points, vagues, mission) est répliqué.
- Véhicules : jeep, hélicoptère, motoneige (Pic Sentinelle), cabines du téléphérique.
- Son (`scripts/core/sound.gd`, `scripts/view/game_audio.gd`) : le mixeur et les règles de BattleOfDuty
  (atténuation et retard selon la distance, versions lointaines des tirs, sifflement des balles, moteurs,
  limiteur en sortie).
- Météo (`scripts/view/weather.gd`) : neige qui tombe sur le Pic Sentinelle, bruine sur les Quais, rien
  sous les toits.

Restent à faire : l'écran partagé ; les ordres à l'escouade et la vision nocturne sur écran tactile ; les
lunettes visibles sur le casque des autres soldats.

## Organisation

    game/scripts/sim/     la simulation (World, armes, véhicules, bots, modes) : sans affichage, 60 pas/s
    game/scripts/net/     hôte et clients (ENet), instantanés, annonce sur le réseau local
    game/scripts/view/    affichage : soldats, véhicules, effets, caméra et arme du joueur
    game/scripts/ui/      menus, HUD, pause
    game/scripts/dev/     options de mise au point et essais automatiques
    tools/                dump_maps.cpp (plans de BattleOfDuty -> tools/plans/*.json), build_map.py (plans -> scènes
                          game/scenes/maps/*.tscn et leurs *.bin), export.py (versions Windows, Mac, iOS)

Le solo passe par le même chemin que le réseau : le monde fait autorité, les joueurs (humains, bots,
clients) ne lui envoient que des commandes.

Repères : BattleOfDuty est main gauche (z vers l'avant, lacet positif à droite) ; ici
(x, y, z) devient (x, y, −z) et le lacet change de signe. La conversion est faite à l'écriture de la carte.

## Essais

    godot --headless --path game -- --selftest            simulation, véhicules, réseau (225 vérifications)
    godot --headless --path game -- --maptest             les six cartes : relief, apparitions, chemins (79)
    godot --headless --path game -- --modetest            drapeau, assaut, survie, règles et missions jouées par les bots
    godot --headless --path game -- --bake-nav[=carte]    recuit la navigation après un changement de carte
    godot --path game -- --inputtest --windowed           souris, clavier, pause
    godot --path game -- --uitest=DOSSIER                 une capture de chaque écran
    godot --path game -- --solo --bots=11 --autoplay --windowed --record=son.wav --quit-after=25
                                                          enregistre la sortie son (vérification sans haut-parleur)

Les autres options (`--autoplay`, `--shot`, `--cam`, `--look`, `--board`, `--nvg`, `--squadmenu`, `--netlog`…)
sont décrites en tête de `game/scripts/dev/dev.gd`.

## Les versions Windows, Mac et iOS

Les présélections d'export sont dans `game/export_presets.cfg` (Windows, macOS, iOS) : on peut exporter
depuis l'éditeur Godot (Projet > Exporter) ou avec l'outil, sur le PC comme sur le Mac :

    python tools/export.py windows --check     vérifie Godot, les modèles d'export et les présélections, sans rien fabriquer
    python tools/export.py windows             -> build/windows/BatailleDeGuerre2.exe (un seul fichier)
    python3 tools/export.py mac                -> build/mac/BatailleDeGuerre2-mac.zip (application macOS)
    python3 tools/export.py ios                -> build/ios/xcode/ (projet Xcode)

- Il faut Godot 4.8 et ses modèles d'export (`windows_release_x86_64.exe`, `macos.zip`, `ios.zip`, tirés de
  `Godot_v4.8-stable_export_templates.tpz`) dans `%APPDATA%/Godot/export_templates/4.8.stable/` sur le PC,
  `~/Library/Application Support/Godot/export_templates/4.8.stable/` sur le Mac (Godot dans `/Applications`,
  ou son chemin dans la variable `GODOT`).
- Les plans des cartes (`scenes/maps/*.bin`) ne sont pas des ressources Godot : le filtre d'inclusion des
  présélections les met dans le paquet. Sans eux, une carte n'a ni relief ni décor.
- Windows s'exporte depuis `game/` tel quel. Mac et iOS passent par une copie du projet
  (`build/<cible>/game`) où quelques lignes de `project.godot` changent : écran Retina rendu en points,
  téléphone en paysage, textures en ASTC pour iOS. `--prepare` s'arrête après l'import, pour essayer la
  copie (`godot --path build/mac/game`) ; `--clean` refait l'import.
- Mac : x86_64 par défaut (Mac Intel) ; `--arch=universal` ou `--arch=arm64` pour une puce Apple (les
  textures sont alors aussi importées en ASTC). Fabriquée hors du Mac, l'application n'est signée que
  « ad hoc » : au premier lancement, clic droit puis Ouvrir.
- iOS : Godot écrit le projet Xcode ; il se compile, se signe et s'installe depuis Xcode, sur le Mac
  (`--team=` donne l'identifiant d'équipe Apple, sinon on le choisit dans Signing & Capabilities).
- Au premier lancement, la qualité d'image part en Moyenne sur le Mac et en Basse sur un téléphone.

### Sur GitHub

`.github/workflows/exports.yml` fabrique les trois versions sur les machines de GitHub (Linux), avec le même
`tools/export.py` :

- **À la main** : onglet Actions, « Versions Windows, Mac et iOS », Run workflow (on y choisit le processeur
  visé pour le Mac : universel par défaut). Les fichiers sont au bas de la page de l'exécution (Artifacts),
  gardés 30 jours : `BatailleDeGuerre2-windows.zip` (l'exécutable et son lanceur à console),
  `BatailleDeGuerre2-mac.zip` (l'application), `BatailleDeGuerre2-ios-xcode.tar.gz` (le projet Xcode). GitHub
  enveloppe chaque dépôt dans un zip de plus.
- **Par une étiquette** : `git tag v0.1 && git push origin v0.1` fabrique les mêmes fichiers et les attache à
  une publication (Releases) du même nom.
- **Mac** : l'application n'est signée qu'« ad hoc » ; téléchargée, macOS la met en quarantaine. Au premier
  lancement : Réglages Système, Confidentialité et sécurité, Ouvrir quand même (ou
  `xattr -dr com.apple.quarantine "Bataille de Guerre 2.app"`).
- **iOS** : GitHub ne fait qu'écrire le projet Xcode. Sur le Mac : `tar -xzf BatailleDeGuerre2-ios-xcode.tar.gz`,
  ouvrir `xcode/BatailleDeGuerre2.xcodeproj`, choisir son équipe dans Signing & Capabilities, brancher
  l'appareil, Run. La variable de dépôt `APPLE_TEAM_ID` (Settings, Secrets and variables, Actions, Variables)
  inscrit l'équipe d'avance.
- Godot et ses modèles d'export sont téléchargés depuis les sorties officielles (sommes SHA-512 vérifiées)
  puis gardés en cache, ainsi que l'import du jeu : la première exécution est longue, les suivantes non.

Aucune de ces versions n'a encore été fabriquée, ni ici ni sur GitHub : seul `--check` a été lancé (sur le
PC, les modèles Mac et iOS sont présents, ceux de Windows manquent). Un clone neuf du dépôt s'importe sans
erreur et passe `--selftest`.
