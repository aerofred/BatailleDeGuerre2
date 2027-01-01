# Textures photographiques

Ces textures sont issues de **Poly Haven**, sous licence **CC0 1.0** (domaine public).
Elles sont livrées avec le jeu ; aucune connexion n'est nécessaire à l'exécution.

| Préfixe | Source | Utilisation |
|---|---|---|
| `asphalt_02` | [Asphalt 02](https://polyhaven.com/a/asphalt_02) | chaussées |
| `concrete_wall_006` | [Concrete Wall 006](https://polyhaven.com/a/concrete_wall_006) | béton des façades et murs |
| `aerial_grass_rock` | [Aerial Grass Rock](https://polyhaven.com/a/aerial_grass_rock) | terrain naturel |
| `rough_plaster_03` | [Rough Plaster 03](https://polyhaven.com/a/rough_plaster_03) | enduits patinés des maisons du Village |
| `stone_wall_02` | [Stone Wall 02](https://polyhaven.com/a/stone_wall_02) | église, clocher, enceinte, soubassements et fontaine |
| `cobblestone_floor_08` | [Cobblestone Floor 08](https://polyhaven.com/a/cobblestone_floor_08) | place, chaussée et terrasses pavées |
| `brown_mud_02` | [Brown Mud 02](https://polyhaven.com/a/brown_mud_02) | terre et bas-côtés des ruelles |
| `roof_tiles` | [Roof Tiles](https://polyhaven.com/a/roof_tiles) | couvertures en terre cuite |
| `wood_planks_dirt` | [Wood Planks Dirt](https://polyhaven.com/a/wood_planks_dirt) | portes, volets, étals et charrettes |
| `stretch_poplin` | [Stretch Poplin](https://polyhaven.com/a/stretch_poplin) | grain du tissu des tenues et de la toile des étals (matières cuites des modèles, `tools/bake_materials.py`) |
| `leather_white` | [Leather White](https://polyhaven.com/a/leather_white) | grain du cuir des gants (matières cuites des modèles) |
| `bark_brown_02` | [Bark Brown 02](https://polyhaven.com/a/bark_brown_02) | écorce des arbres fruitiers (matières cuites, `tools/model_village_props.py`) |
| `leafy_grass` | [Leafy Grass](https://polyhaven.com/a/leafy_grass) | grain et relief du feuillage des arbres fruitiers (matières cuites) |
| `thatch_roof_angled` | [Thatch Roof Angled](https://polyhaven.com/a/thatch_roof_angled) | fibres de la paille des bottes de foin (matières cuites) |
| `blue_metal_plate` | [Blue Metal Plate](https://polyhaven.com/a/blue_metal_plate) | tôles soudées de la coque du navire (`HullPlate`, albédo neutralisé) |
| `green_metal_rust` | [Green Metal Rust](https://polyhaven.com/a/green_metal_rust) | acier peint piqué de rouille : grue, château, machines, wagons (`PaintedSteel`, albédo neutralisé) |
| `container_side` | [Container Side](https://polyhaven.com/a/container_side) | tôle ondulée des conteneurs (`Corrugated`, albédo neutralisé) |
| `metal_plate` | [Metal Plate](https://polyhaven.com/a/metal_plate) | tôle larmée de la coupée et des passerelles (`TreadPlate`, albédo neutralisé) |
| `snow_02` | [Snow 02](https://polyhaven.com/a/snow_02) | neige poudreuse du Pic Sentinelle (`Snow`, albédo neutralisé) |
| `snow_01` | [Snow 01](https://polyhaven.com/a/snow_01) | neige damée, empreintes : piste, cours, terrasses (`SnowPacked`, albédo neutralisé) |
| `rock_06` | [Rock 06](https://polyhaven.com/a/rock_06) | roche des pentes raides et rochers (`Rock`, albédo neutralisé) |

L'atlas des décalques `bod_decals` (noms, marques de tirant d'eau, marques de compagnies inventées, coulures,
numéros) est produit par `tools/build_decals.py` pour ce projet, avec la fonte Barlow Condensed (SIL OFL, voir
`assets/ui/barlowcondensed-OFL.txt`) ; noms et marques sont fictifs.

Le gravier `bod_gravel` (allées et bas-côtés du Terrain d'essai, matière `Gravel`, 3 m par
répétition) vient du paquet « Battle of Duty — Assets v1 » (30 octobre 2026) : albédo généré, normales et
ARM calculées, dédié au domaine public sous **CC0 1.0**.

Chaque ressource comprend trois PNG 1K : `diff` (albédo sRGB), `nor_gl`
(normales tangentes OpenGL), `arm` (occlusion ambiante, rugosité, métal dans R/G/B).
Le moteur les réduit à 512² au chargement et génère les mipmaps. Les matières
restantes ont un repli procédural déterministe.

- [Licence des ressources Poly Haven](https://polyhaven.com/license)
- [Texte CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)
- Reconstruction : `python tools/fetch_surface_textures.py` (accès Internet nécessaire).
