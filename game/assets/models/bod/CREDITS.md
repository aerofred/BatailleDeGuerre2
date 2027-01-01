# Modèles 3D

Les maillages sont des créations du projet : reconstruits par TRELLIS à partir des planches du
projet (`assets/originals` : planches du 3 novembre 2026 pour les bras de la vue subjective, planches v3
Qwen-Image du 9 novembre 2026 pour les soldats et les six armes principales), générés par
les scripts Python de `tools/` (bibliothèque standard, sans Blender ni téléchargement à la
compilation), convertis depuis le paquet « Soldat FPS reconstruit » livré pour le projet (squelette
et animations du soldat, autres armes principales), ou repris tels quels du paquet « Battle of
Duty — Assets v1 » (30 octobre 2026, dédié au domaine public sous CC0 1.0, générateurs et
traçabilité dans le paquet).

| Fichier | Ressource actuelle |
|---|---|
| `lmg7.glb` | LMG-7 compacte : crosse repliable, silencieux, garde-main à rails sans poignée avant, chargeur translucide, viseur holographique à fenêtre bordée d'un cadre extrudé, déplié dans son propre bloc 1024² de l'image (planche v3 `LMG-7 v3.png` (Qwen-Image 2.1, prompt `prompt - LMG-7 v3.txt`, cinq vues : flancs droit et gauche, dessus, bouche, crosse ; modèle TRELLIS du flanc droit simplifié, texture cuite d'après les cinq vues de la planche agrandie x4 par RealESRGAN, cartes de normales et d'occlusion cuites du maillage détaillé, acier ou polymère par texel : `tools/import_weapons_originals.py --low --upscale-dir --maps`)). La version modélisée par pièces en matières cuites (`tools/model_weapons.py`, ancienne planche) reste disponible |
| `hmg50.glb` | HMG-50 : carabine à garde-main long, poignée avant, viseur holographique à fenêtre bordée d'un cadre extrudé (planche v3 `HMG-50 v3.png` (Qwen-Image 2.1, prompt `prompt - HMG-50 v3.txt`, cinq vues : flancs droit et gauche, dessus, bouche, crosse ; modèle TRELLIS du flanc droit simplifié, texture cuite d'après les cinq vues de la planche agrandie x4 par RealESRGAN, cartes de normales et d'occlusion cuites du maillage détaillé, acier ou polymère par texel : `tools/import_weapons_originals.py --low --upscale-dir --maps`)) |
| `sr338.glb` | fusil de précision SR-338 à lunette, châssis aluminium sombre (planche v3 `SR-338 v3.png` (Qwen-Image 2.1, prompt `prompt - SR-338 v3.txt`, cinq vues : flancs droit et gauche, dessus, bouche, crosse ; modèle TRELLIS du flanc droit simplifié, texture cuite d'après les cinq vues de la planche agrandie x4 par RealESRGAN, cartes de normales et d'occlusion cuites du maillage détaillé, acier ou polymère par texel : `tools/import_weapons_originals.py --low --upscale-dir --maps`) ; le levier de culasse que le modèle dessinait sur le flanc gauche a été effacé de la planche par inpainting FLUX.2 Klein 9B) |
| `m870.glb`, `m870_fp.glb` | fusil à pompe M870, polymère noir, porte-cartouches sur la carcasse ; sans chargeur amovible (planche v3 `M870 v3.png` (Qwen-Image 2.1, prompt `prompt - M870 v3.txt`, cinq vues : flancs droit et gauche, dessus, bouche, crosse ; modèle TRELLIS du flanc droit simplifié, texture cuite d'après les cinq vues de la planche agrandie x4 par RealESRGAN, cartes de normales et d'occlusion cuites du maillage détaillé, acier ou polymère par texel : `tools/import_weapons_originals.py --low --upscale-dir --maps`)) |
| `rpgl.glb`, `rpgl_fp.glb` | lance-roquettes RPG-L, roquette en place, poignée avant, optique sur le dessus refaite en tube à point rouge (planche v3 `RPG-L v3.png` (Qwen-Image 2.1, prompt `prompt - RPG-L v3.txt`, cinq vues : flancs droit et gauche, dessus, bouche, crosse ; modèle TRELLIS du flanc droit simplifié, texture cuite d'après les cinq vues de la planche agrandie x4 par RealESRGAN, cartes de normales et d'occlusion cuites du maillage détaillé, acier ou polymère par texel : `tools/import_weapons_originals.py --low --upscale-dir --maps`)) |
| `pistol.glb` | pistolet de service, polymère noir (planche v3 `Pistol v3.png` (Qwen-Image 2.1, prompt `prompt - Pistol v3.txt`, cinq vues : flancs droit et gauche, dessus, bouche, crosse ; modèle TRELLIS du flanc droit simplifié, texture cuite d'après les cinq vues de la planche agrandie x4 par RealESRGAN, cartes de normales et d'occlusion cuites du maillage détaillé, acier ou polymère par texel : `tools/import_weapons_originals.py --low --upscale-dir --maps`)) |
| `*_magazine.glb` | chargeurs amovibles (LMG-7, HMG-50, SR-338, pistolet), au repère de leur arme ; l'arme les contient aussi comme pièce masquable `Magazine` |
| `lmg7_fp.glb`, `hmg50_fp.glb`, `sr338_fp.glb`, `pistol_fp.glb` | les mêmes armes pour la vue subjective seulement : maillage TRELLIS de référence (30 000 triangles au lieu de 12 000), viseur à point rouge entièrement modélisé (tube tourné, tourelles, embase), texture 2048² (1536 pour le pistolet) plus le bloc du viseur ; même repère et même pièce `Magazine` (`tools/import_weapons_originals.py --fp`). Le jeu les charge s'ils existent, l'arme complète sert au lobby, aux autres joueurs et au sol |
| `arm_<pose>_<niveau>.glb` (`support`, `fist`, `grip`, `pistol`, `pistolsupport`, `runfist` ; niveaux `light`, `assault`, `heavy`, identiques) | bras de la vue subjective : avant-bras et main d'après les planches v3 `Arm Open v3.png` (main ouverte, pose `support`), `Arm Grip v3.png` (poing serré sur une tige noire retirée du modèle, poses `grip` et `pistol` : creux de la prise) et `Arm Fist v3.png` (poing vide, les autres poses), retouches Qwen-Image 2.1 de la planche du soldat standard (prompts `prompt - Arm Open/Grip/Fist v3.txt`). Modèle TRELLIS de la vue du dos de la main simplifié à 40 000 triangles, texture cuite d'après les vues de la planche agrandie x4 par RealESRGAN (dos et paume ; flancs sur l'avant-bras seul), normales et occlusion cuites du maillage détaillé, manchon du haut du bras ; posé sur la prise des anciens bras photo, os `Hand`, `Forearm`, `Elbow` et nœud `Shoulder` (le moteur résout le coude). Bras droits et poses dessinées en miroir écrits en miroir (`tools/fp_arm_from_sheet.py`) |
| `knife.glb` | couteau de combat à garde (Assets v1) |
| `grenade.glb` | grenade avec levier et anneau de goupille |
| `pickup.glb` | véhicule tactique ouvert à arceau, sièges, support de mitrailleuse (nœud `gun_mount`), centres des roues (nœuds `wheel_*`), garde-boues lissés par `tools/smooth_pickup_fenders.py` (Assets v1) |
| `pickup_wheel.glb` | roue de la jeep (pneu, jantes, boulons), axe +X, séparée du modèle livré par `tools/split_pickup_wheels.py` (Assets v1) |
| `helicopter.glb` | hélicoptère utilitaire à portes ouvertes, sans pales ; nœuds `rotor_main` et `rotor_tail` (Assets v1) |
| `rotor_main.glb`, `rotor_tail.glb` | rotors principal (4 pales, axe +Y) et de queue (2 pales, axe +X), animés par le jeu (Assets v1) |
| `crate.glb` | caisse de munitions modélisée par pièces, matières cuites, marquages peints (`tools/model_ammo_crate.py`) |
| `snowmobile.glb` | motoneige militaire biplace modélisée par pièces (capot et carénage en sections superellipses, chenille à crampons, skis, guidon, porte-bagages et jerrican, fourreau de fusil), matières cuites (grain procédural, cuir `leather_white` de la selle et toile `stretch_poplin` de Poly Haven (CC0) en triplanaire, occlusion, usure des arêtes, numéro au pochoir) ; carrosserie `VehiclePaint` / `VehicleLower` en gris clair neutre teinté par le jeu ; nœuds `seat_driver`, `seat_passenger`, `grip_l`, `grip_r`, `headlight`, `exhaust` (`tools/model_snowmobile.py`) |
| `flag.glb`, `flag_base.glb` | drapeau de capture (tissu à 5 os, clip `Wave`) et son socle ; matière `Team` teintée (Assets v1) |
| `checkpoint.glb` | balise d'assaut à fanion `Team` (Assets v1) |
| `rocket.glb` | roquette en vol, ogive selon +Z (Assets v1) |
| `fountain.glb`, `cart.glb` | accessoires du Village : fontaine, charrette (Assets v1) |
| `tree_orchard_a.glb`, `tree_orchard_b.glb`, `hay_bale.glb` | arbres fruitiers (poirier, pommier) et botte de foin modélisés par pièces, matières cuites d'après les textures CC0 `bark_brown_02`, `leafy_grass` et `thatch_roof_angled` (`tools/model_village_props.py`) |
| `market_stall_a.glb`, `market_stall_b.glb` | étals du marché (rayures rouges ou bleues) : comptoir de planches, cagettes de fruits, auvent de toile rayée festonné, modélisés par pièces, matières cuites d'après les textures CC0 `wood_planks_dirt` et `stretch_poplin` (`tools/model_village_props.py`) |
| `soldier_anims.glb` | squelette du soldat seul et 11 clips : assis (volant, passager, porte), accroupi (tir, de côté, à reculons), échelle, trois chutes (Assets v1) |
| `soldier.glb` | trois soldats TRELLIS, un par niveau de gilet (pièces `SoldierLight`, `SoldierAssault`, `SoldierHeavy`, planches v3 `Soldier Light/Standard/Heavy v3.png` (Qwen-Image 2.1 : la standard d'après son prompt, la légère et la lourde retouchées depuis elle, même pose et même cadrage) agrandies x4 par RealESRGAN, texture cuite d'après les vues de face, de profil et de dos, cartes de normales et d'occlusion cuites du maillage détaillé, rugosité et métal par pièce : `tools/import_soldier_levels.py --low --upscale-dir --maps`), brassards d'équipe, sur le squelette et les animations du soldat v0.10.0 |
| `soldier_urban.glb`, `arm_<pose>_assault_urban.glb` | skin « Urban » : mêmes maillages, squelette, pièces et bras que `soldier.glb` et `arm_<pose>_assault.glb`, textures cuites d'après les planches `Soldier Urban Light/Standard/Heavy v3.png` (retouches Qwen-Image des planches standard : couleurs seulement) et `Arm Open/Grip/Fist Urban v3.png` (retouches Qwen-Image des planches de bras : couleurs seulement ; `python tools/build_original_assets.py --skin urban`) ; bras du niveau standard seulement, repris par le jeu aux deux autres niveaux |

Soldat, bras de la vue subjective et les six armes principales viennent des planches de
`assets/originals` (soldat de face, de profil et de dos en pose A pour chaque niveau de gilet ; planches v3 des
armes : flancs droit et gauche, dessus, bouche et crosse ; planches v3 des bras : avant-bras gauche en quatre vues ;
les planches v3, à fond gris uni, reçoivent leur alpha de `tools/sheet_alpha.py` ; les photos `*-Back.png` des armes vues de derrière, détourées par le
pilote, ne sont projetées qu'avec l'option `--back` de l'import, abandonnée : placage imprécis). Une commande refait
tout, chaque étape étant sautée si son résultat existe dans le dossier de travail (`--work`, `build/assets3`
pour les planches v3) :

```sh
python tools/build_original_assets.py        # --force pour tout refaire, --only crops|trellis|decimate|import|model
```

1. GIMP 3 (`tools/gimp_crop_views.py`, python-fu en batch) découpe chaque vue ;
2. trellis.cpp (TRELLIS.2, résolution 1024, graine 42 ou celle de `SEEDS`) la reconstruit en 3D ;
3. Blender 5.2 (`tools/blender_decimate.py`) décime : maillages détaillés de référence, et versions
   simplifiées livrées du soldat et des armes ;
4. `tools/import_soldier_levels.py` (soldat, sur le squelette du soldat v0.10.0 :
   `git show f5e192d:assets/models/soldier.glb`), `tools/import_weapons_originals.py` (armes, repères
   relevés en pixels des planches) et `tools/import_fp_arms.py` (bras) écrivent les modèles du jeu ; soldat
   et armes sont dépliés par xatlas et texturés d'après les planches (texture cuite texel par texel) ;
5. `tools/model_weapons.py` (LMG-7 et son chargeur) remplace le maillage TRELLIS par des pièces modélisées sur
   les silhouettes de sa planche (`tools/model_parts.py` : extrusions chanfreinées, révolutions, sections),
   une couleur de base par pièce (médiane de ses pixels sur la planche) habillée d'une matière réelle cuite
   (`tools/bake_materials.py` : grain, usure des arêtes, occlusion ; albédo, normales, occlusion / rugosité /
   métal) ; la lentille reste une matière métallique. `tools/model_soldier_figurine.py` (niveau standard du
   soldat) le dessine par pièces sur le squelette, en couleurs franches tirées de la planche, et
   `tools/model_fp_arms_figurine.py` (ses bras de la vue subjective) cuit sur les mêmes pièces le tissu de la
   tenue (motif de camouflage, grain de popeline Poly Haven), le cuir des gants et le plastique des coques.

Contrôles : `python tools/trellis_mesh.py <glb> <png>` (planche de vues d'un maillage TRELLIS),
`python tools/preview_weapon_hands.py` (arme et bras hors jeu), `bod_preview <dossier> --soldiers`,
`--hitboxes`, `--vest 0|1|2` (vues `fp_*`).

La grenade et les armes de véhicule se régénèrent avec (le script produit aussi un couteau, des
véhicules, des caisses, un pistolet et des mains, remplacés depuis : ne pas recopier ces fichiers-là) :

```sh
python tools/generate_modern_assets.py
```

Avant le 9 novembre 2026, le fusil de précision, le fusil à pompe et le lance-roquettes étaient convertis des
GLB du paquet « Soldat FPS reconstruit » (`models/weapons/`) : canon selon +X, chargeur en pièce masquable et en
fichier séparé, lentilles des viseurs transparentes ; l'outil reste :

```sh
python tools/import_weapons.py <paquet>/models/weapons assets/models   # ne recopier que sr338, m870, rpgl
```

Le soldat précédent (soldat unique à accessoires, 31 octobre 2026) venait d'un maillage TRELLIS livré
(`job_1a18e23fd00_00000003.glb`) importé par `tools/import_soldier_trellis.py`, avec coiffes, lunettes et
gilets générés par `tools/generate_soldier_props.py` (Flux2-Klein + TRELLIS.2) ; tout passait par
`python tools/regenerate_soldier.py <image.png | soldat.glb>`. Ces outils restent dans `tools/` (le nouvel
import en reprend les fonctions) mais ne produisent plus le soldat du jeu.

Les propriétés glTF de métal et de rugosité sont exploitées par le moteur. Les
couleurs de sommets conservent la patine sous les teintes (brassards, véhicules).
Le jeu n'utilise plus de ressource de Quaternius : le squelette et les animations du
[SWAT](https://poly.pizza/m/Btfn3G5Xv4) (CC0) ne servent qu'à `tools/generate_soldier.py`,
qui génère le soldat d'origine. Les textures du décor sont créditées dans
[assets/textures/CREDITS.md](../textures/CREDITS.md).
