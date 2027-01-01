class_name Defs
extends RefCounted
## Les regles chiffrees du jeu : armes, vehicules, classes, niveaux des bots, deplacements.
## Valeurs reprises de BattleOfDuty (src/game/Weapons.cpp, Vehicles.cpp, Entities.h, ai/BotSkill.cpp),
## qui sert de specification. Pour equilibrer, on ne touche qu'a ce fichier.
##
## Reperes : ceux de Godot. Lacet `yaw` autour de Y (positif vers la gauche), avant = -Z a yaw 0 ;
## un repere local a x a droite, y en haut, -z devant.

const TICK_RATE := 60
const TICK_DT := 1.0 / 60.0
const MAX_PLAYERS := 32
const MAX_VEHICLES := 16
const MAX_PROJECTILES := 96
const MAX_AMMO_PACKS := 32
const MAX_SEATS := 4
const NO_PLAYER := -1

const GAME_PORT := 27960
const DISCOVERY_PORT := 27961

## Couches de collision : decor (murs, caisses, batiments), vehicules, relief.
const L_SOLID := 1
const L_VEHICLE := 2
const L_TERRAIN := 4
const L_RAIL := 8                    # garde-corps qui arretent les corps mais pas les balles

enum Team { NONE, RED, BLUE }
const TEAM_NAMES := ["Aucune", "Rouge", "Bleue"]
const TEAM_COLORS := [Color8(230, 200, 60), Color8(210, 60, 50), Color8(50, 110, 220)]

## Boutons d'une commande : clavier, manette, tactile et bots produisent tous la meme commande.
const BTN_FIRE := 1
const BTN_AIM := 2
const BTN_JUMP := 4
const BTN_CROUCH := 8
const BTN_SPRINT := 16
const BTN_RELOAD := 32
const BTN_MELEE := 64
const BTN_GRENADE := 128
const BTN_USE := 256
const BTN_SWITCH_SEAT := 512
const BTN_NEXT_WEAPON := 1024
const BTN_NIGHT_VISION := 2048

# --- Deplacements (metres, secondes) -----------------------------------------
const GRAVITY := 20.0
const JUMP_SPEED := 7.0
const WALK_SPEED := 5.0
const SPRINT_SPEED := 7.5
const CROUCH_SPEED := 2.6
const AIM_SPEED_FACTOR := 0.6
const PLAYER_HALF_WIDTH := 0.35
const STAND_HEIGHT := 1.8
const CROUCH_HEIGHT := 1.2
const EYE_BELOW_TOP := 0.15
const HEAD_RADIUS := 0.13
const HEAD_TOP_GAP := 0.02
const MAX_HEALTH := 100.0
const MAX_PITCH := deg_to_rad(85.0)
const CLIMB_SPEED := 1.2
const MAX_WALK_SLOPE := 0.9          # ~42 degres
const SAFE_FALL_HEIGHT := 4.0
const LETHAL_FALL_HEIGHT := 10.0
const STEP_HEIGHT := 0.55
const REGEN_DELAY := 4.0
const REGEN_RATE := 25.0
const SPAWN_PROTECTION := 2.0
const GROUND_ACCEL := 45.0
const AIR_ACCEL := 8.0
const GRENADES_PER_LIFE := 3
const CLASS_COUNT := 3
const MAX_NAME_LENGTH := 15

const ROCKET_LIFETIME := 6.0
const GRENADE_FUSE := 3.0
const GRENADE_BOUNCE := 0.45
const AMMO_CRATE_COOLDOWN := 20.0
const AMMO_CRATE_REACH := 0.5
const AMMO_PACK_LIFETIME := 20.0
const AMMO_PACK_REACH := 1.0

# --- Vue a la troisieme personne ----------------------------------------------
const SHOULDER_BACK := 2.3
const SHOULDER_RIGHT := 0.5
const SHOULDER_UP := 0.22
const SHOULDER_MIN_BACK := 0.55

# --- Recul --------------------------------------------------------------------
const RECOIL_AIM_FACTOR := 0.75
const RECOIL_CROUCH_FACTOR := 0.8
const RECOIL_RETURN := 0.6
const RECOIL_YAW_RATIO := 0.3

# --- Armes --------------------------------------------------------------------
enum { W_LMG, W_HMG, W_SNIPER, W_ROCKET, W_SHOTGUN, W_SAP9, W_KNIFE, W_GRENADE, W_JEEP_GUN, W_HELI_GUN, W_SAP9SD, W_COUNT }
const W_NONE := 255
enum { CAT_PRIMARY, CAT_SIDEARM, CAT_MELEE, CAT_THROWN, CAT_MOUNTED }
enum { FIRE_HITSCAN, FIRE_ROCKET, FIRE_MELEE, FIRE_THROWN }
const PRIMARY_WEAPONS := [W_LMG, W_HMG, W_SNIPER, W_ROCKET, W_SHOTGUN]

static var WEAPONS: Array[Dictionary] = _weapons()


static func _rpm(rounds: float) -> float:
	return 60.0 / rounds


static func _weapon(name: String, description: String, category: int, fire_mode: int, automatic: bool, v: Dictionary) -> Dictionary:
	var d := {
		"name": name, "description": description, "category": category, "fire_mode": fire_mode, "automatic": automatic,
		"damage": 0.0, "headshot": 1.0, "pellets": 1, "interval": 1.0, "magazine": 0, "reserve": 0,
		"reload": 0.0, "equip": 0.0, "spread_hip": 0.0, "spread_aim": 0.0, "spread_move": 0.0,
		"bloom_shot": 0.0, "bloom_max": 0.0, "bloom_recovery": 0.0, "falloff_start": 0.0, "falloff_end": 1.0,
		"min_damage": 1.0, "range": 0.0, "projectile_speed": 0.0, "splash_radius": 0.0, "splash_damage": 0.0,
		"zoom": 1.0, "move_factor": 1.0, "vehicle_factor": 0.0, "aim_time": 0.14, "sway": 0.0, "recoil": 0.0,
		"suppressed": false,
	}
	d.merge(v, true)
	return d


static func _weapons() -> Array[Dictionary]:
	var w: Array[Dictionary] = []
	w.append(_weapon("LMG-7", "Mitrailleuse légère, précise et polyvalente", CAT_PRIMARY, FIRE_HITSCAN, true, {
		"damage": 24.0, "headshot": 1.6, "interval": _rpm(750), "magazine": 40, "reserve": 200, "reload": 2.6, "equip": 0.6,
		"spread_hip": 3.0, "spread_aim": 0.35, "spread_move": 1.5, "bloom_shot": 0.25, "bloom_max": 2.5, "bloom_recovery": 6.0,
		"falloff_start": 30.0, "falloff_end": 70.0, "min_damage": 0.6, "range": 250.0,
		"zoom": 1.4, "move_factor": 0.92, "vehicle_factor": 0.1, "sway": 0.22, "recoil": 0.45}))
	w.append(_weapon("HMG-50", "Mitrailleuse lourde : puissante mais imprécise", CAT_PRIMARY, FIRE_HITSCAN, true, {
		"damage": 33.0, "headshot": 1.5, "interval": _rpm(600), "magazine": 100, "reserve": 300, "reload": 5.5, "equip": 1.0,
		"spread_hip": 6.0, "spread_aim": 2.0, "spread_move": 3.5, "bloom_shot": 0.45, "bloom_max": 5.0, "bloom_recovery": 5.0,
		"falloff_start": 35.0, "falloff_end": 90.0, "min_damage": 0.65, "range": 250.0,
		"zoom": 1.3, "move_factor": 0.8, "vehicle_factor": 0.2, "sway": 0.4, "recoil": 0.9}))
	w.append(_weapon("SR-338", "Fusil de précision à verrou", CAT_PRIMARY, FIRE_HITSCAN, false, {
		"damage": 95.0, "headshot": 2.5, "interval": _rpm(45), "magazine": 5, "reserve": 25, "reload": 3.2, "equip": 0.9,
		"spread_hip": 8.0, "spread_aim": 0.0, "spread_move": 4.0,
		"falloff_start": 400.0, "falloff_end": 500.0, "min_damage": 1.0, "range": 400.0,
		"zoom": 4.0, "move_factor": 0.9, "vehicle_factor": 0.15, "aim_time": 0.3, "sway": 0.55, "recoil": 3.2}))
	w.append(_weapon("RPG-L", "Lance-roquettes, idéal contre les véhicules", CAT_PRIMARY, FIRE_ROCKET, false, {
		"damage": 120.0, "interval": 1.0, "magazine": 1, "reserve": 5, "reload": 3.5, "equip": 1.0,
		"spread_hip": 2.0, "spread_aim": 0.2, "spread_move": 2.0, "range": 300.0,
		"projectile_speed": 55.0, "splash_radius": 6.0, "splash_damage": 110.0,
		"zoom": 1.5, "move_factor": 0.85, "vehicle_factor": 3.0, "sway": 0.3, "recoil": 3.6}))
	w.append(_weapon("M870", "Fusil à pompe dévastateur à courte portée", CAT_PRIMARY, FIRE_HITSCAN, false, {
		"damage": 14.0, "headshot": 1.3, "pellets": 9, "interval": _rpm(70), "magazine": 6, "reserve": 30, "reload": 3.0, "equip": 0.7,
		"spread_hip": 7.0, "spread_aim": 5.0, "spread_move": 1.0,
		"falloff_start": 8.0, "falloff_end": 25.0, "min_damage": 0.15, "range": 60.0,
		"zoom": 1.2, "move_factor": 0.95, "vehicle_factor": 0.1, "sway": 0.2, "recoil": 4.0}))
	w.append(_weapon("SAP-9", "Pistolet semi-automatique 9 mm", CAT_SIDEARM, FIRE_HITSCAN, false, {
		"damage": 30.0, "headshot": 1.8, "interval": _rpm(400), "magazine": 7, "reserve": 35, "reload": 1.8, "equip": 0.35,
		"spread_hip": 2.0, "spread_aim": 0.6, "spread_move": 1.0, "bloom_shot": 0.5, "bloom_max": 2.0, "bloom_recovery": 8.0,
		"falloff_start": 15.0, "falloff_end": 40.0, "min_damage": 0.5, "range": 120.0,
		"zoom": 1.2, "vehicle_factor": 0.05, "sway": 0.28, "recoil": 0.8}))
	w.append(_weapon("Couteau", "Attaque au corps à corps", CAT_MELEE, FIRE_MELEE, false, {
		"damage": 100.0, "interval": 0.8, "range": 2.2}))
	w.append(_weapon("Grenade", "Grenade à fragmentation (3 s)", CAT_THROWN, FIRE_THROWN, false, {
		"interval": 1.0, "projectile_speed": 18.0, "splash_radius": 7.0, "splash_damage": 130.0, "vehicle_factor": 1.5}))
	w.append(_weapon("Mitrailleuse de jeep", "Mitrailleuse montée", CAT_MOUNTED, FIRE_HITSCAN, true, {
		"damage": 30.0, "headshot": 1.5, "interval": _rpm(650), "magazine": 150, "reserve": -1, "reload": 4.0, "equip": 0.5,
		"spread_hip": 2.0, "spread_aim": 2.0, "spread_move": 1.0, "bloom_shot": 0.1, "bloom_max": 1.5, "bloom_recovery": 4.0,
		"falloff_start": 40.0, "falloff_end": 100.0, "min_damage": 0.7, "range": 250.0,
		"zoom": 1.2, "vehicle_factor": 0.35, "recoil": 0.2}))
	w.append(_weapon("Minigun de porte", "Mitrailleuse d'hélicoptère", CAT_MOUNTED, FIRE_HITSCAN, true, {
		"damage": 26.0, "headshot": 1.5, "interval": _rpm(1000), "magazine": 250, "reserve": -1, "reload": 5.0, "equip": 0.5,
		"spread_hip": 2.5, "spread_aim": 2.5, "spread_move": 1.0, "bloom_shot": 0.05, "bloom_max": 1.5, "bloom_recovery": 4.0,
		"falloff_start": 50.0, "falloff_end": 120.0, "min_damage": 0.7, "range": 300.0,
		"zoom": 1.2, "vehicle_factor": 0.35, "recoil": 0.12}))
	# Munitions subsoniques : une balle dans la tete tue jusqu'a 20 m (34 x 3) ; trois dans le corps.
	w.append(_weapon("SAP-9 SD", "Pistolet 9 mm à silencieux : tir sourd, sans éclair", CAT_SIDEARM, FIRE_HITSCAN, false, {
		"damage": 34.0, "headshot": 3.0, "interval": _rpm(300), "magazine": 7, "reserve": 14, "reload": 1.9, "equip": 0.4,
		"spread_hip": 2.0, "spread_aim": 0.5, "spread_move": 1.0, "bloom_shot": 0.5, "bloom_max": 2.0, "bloom_recovery": 8.0,
		"falloff_start": 20.0, "falloff_end": 45.0, "min_damage": 0.5, "range": 100.0,
		"zoom": 1.2, "vehicle_factor": 0.05, "sway": 0.28, "recoil": 0.6, "suppressed": true}))
	return w


static func weapon(id: int) -> Dictionary:
	return WEAPONS[id if id >= 0 and id < W_COUNT else 0]


## Facteur de degats selon la distance (1 en dessous de falloff_start).
static func damage_falloff(def: Dictionary, distance: float) -> float:
	var start: float = def["falloff_start"]
	var end: float = def["falloff_end"]
	if distance <= start or end <= start:
		return 1.0
	return lerpf(1.0, def["min_damage"], clampf((distance - start) / (end - start), 0.0, 1.0))


static func is_pistol(id: int) -> bool:
	return id == W_SAP9 or id == W_SAP9SD


## Modeles des armes (repere du fichier : canon +X, haut +Y, droite +Z ; poignee a l'origine) et
## leurs points remarquables : bouche, axe du viseur, main droite, main gauche.
const WEAPON_MODELS := {
	W_LMG: {"file": "lmg7", "muzzle": Vector3(0.660, 0.068, 0), "sight": Vector3(0.071, 0.178, 0), "sight_distance": 0.33,
		"grip": Vector3(-0.0087, -0.0285, 0), "support": Vector3(0.341, -0.022, 0), "support_arm": "support", "hip": Vector3(0, -0.05, 0)},
	W_HMG: {"file": "hmg50", "muzzle": Vector3(0.715, 0.071, 0), "sight": Vector3(0.097, 0.190, 0), "sight_distance": 0.33,
		"grip": Vector3(-0.0087, -0.0285, 0), "support": Vector3(0.454, -0.035, 0), "support_arm": "fist", "hip": Vector3(0, -0.13, 0.10)},
	W_SNIPER: {"file": "sr338", "muzzle": Vector3(0.852, 0.058, 0), "sight": Vector3(-0.008, 0.116, 0), "sight_distance": 0.085,
		"grip": Vector3(-0.0087, -0.0285, 0), "support": Vector3(0.413, -0.029, 0), "support_arm": "support", "hip": Vector3.ZERO},
	W_ROCKET: {"file": "rpgl", "muzzle": Vector3(0.874, 0.053, 0), "sight": Vector3(-0.026, 0.142, 0), "sight_distance": 0.33,
		"grip": Vector3(-0.025, -0.055, 0), "support": Vector3(0.212, -0.050, 0), "support_arm": "fist", "hip": Vector3.ZERO},
	W_SHOTGUN: {"file": "m870", "muzzle": Vector3(0.740, 0.079, 0), "sight": Vector3(0.116, 0.109, 0), "sight_distance": 0.2,
		"grip": Vector3(-0.0087, -0.0285, 0), "support": Vector3(0.505, -0.035, 0), "support_arm": "support", "hip": Vector3.ZERO},
	W_SAP9: {"file": "pistol", "muzzle": Vector3(0.149, 0.051, 0), "sight": Vector3(-0.034, 0.079, 0), "sight_distance": 0.45,
		"grip": Vector3(-0.012, -0.002, 0), "support": Vector3.ZERO, "support_arm": "", "hip": Vector3(0, 0, 0.06)},
	# Meme pistolet ; le silencieux (SUPPRESSOR_*) est ajoute a la bouche par les vues.
	W_SAP9SD: {"file": "pistol", "muzzle": Vector3(0.149, 0.051, 0), "sight": Vector3(-0.034, 0.079, 0), "sight_distance": 0.45,
		"grip": Vector3(-0.012, -0.002, 0), "support": Vector3.ZERO, "support_arm": "", "hip": Vector3(0, 0, 0.06)},
}
const SUPPRESSOR_LENGTH := 0.15      # tube d'acier mat, de la bouche du canon a 15 cm devant
const SUPPRESSOR_RADIUS := 0.0165

## Aspect du tir : taille de l'eclair de bouche.
const MUZZLE_FLASH := {W_HMG: 1.2, W_SNIPER: 1.4, W_ROCKET: 1.5, W_SHOTGUN: 1.45, W_SAP9: 0.7, W_JEEP_GUN: 1.5, W_HELI_GUN: 1.1,
	W_SAP9SD: 0.0}      # silencieux : pas d'eclair

# --- Gilets, tenues, classes ---------------------------------------------------
enum { VEST_LIGHT, VEST_ASSAULT, VEST_HEAVY }
const VEST_NAMES := ["Léger", "Assaut", "Lourd"]
const VEST_PARTS := ["Light", "Assault", "Heavy"]
const VEST_DAMAGE := [1.1, 1.0, 0.85]   # degats recus au torse
const VEST_SPEED := [1.06, 1.0, 0.9]    # vitesse a pied
const SKINS := [
	{"name": "Standard", "suffix": ""},
	{"name": "Urbain", "suffix": "_urban"},
	{"name": "Forêt", "suffix": "_forest"},
	{"name": "Arctique", "suffix": "_arctic"},
	{"name": "Nuit", "suffix": "_night"},
	{"name": "Noire", "suffix": "_black"},
]


static func default_profile() -> Dictionary:
	return {"name": "Soldat", "classes": [
		{"name": "Assaut", "primary": W_LMG, "vest": VEST_ASSAULT, "skin": 0},
		{"name": "Appui", "primary": W_HMG, "vest": VEST_HEAVY, "skin": 0},
		{"name": "Éclaireur", "primary": W_SNIPER, "vest": VEST_LIGHT, "skin": 0}]}


## Corrige toute valeur hors bornes (profil charge du disque ou recu du reseau).
static func sanitize_profile(profile: Dictionary) -> Dictionary:
	var base := default_profile()
	var out := {"name": str(profile.get("name", "Soldat")).strip_edges().left(MAX_NAME_LENGTH), "classes": []}
	if out["name"] == "":
		out["name"] = "Soldat"
	var classes: Array = profile.get("classes", []) if profile.get("classes") is Array else []
	for i in CLASS_COUNT:
		var c: Dictionary = base["classes"][i]
		if i < classes.size() and classes[i] is Dictionary:
			var given: Dictionary = classes[i]
			c["name"] = str(given.get("name", c["name"])).left(MAX_NAME_LENGTH)
			var primary := int(given.get("primary", c["primary"]))
			c["primary"] = primary if primary in PRIMARY_WEAPONS else W_LMG
			c["vest"] = clampi(int(given.get("vest", c["vest"])), 0, 2)
			c["skin"] = clampi(int(given.get("skin", 0)), 0, SKINS.size() - 1)
		out["classes"].append(c)
	return out


# --- Vehicules ------------------------------------------------------------------
## La motoneige roule comme la jeep (plus vive, plus courte) ; la cabine du telepherique suit son
## cable, sans conducteur (sim/cableway.gd).
enum { V_JEEP, V_HELICOPTER, V_SNOWMOBILE, V_CABLE_CAR }
enum { SEAT_DRIVER, SEAT_GUNNER, SEAT_PASSENGER }

## `offset` : pieds de l'occupant au repere local du vehicule (x a droite, -z devant) ; `orbit` : la
## place tourne a ce rayon autour de `offset`, derriere l'arme. `half` : demi-tailles de la boite.
const VEHICLES := [
	{"name": "Jeep", "half": Vector3(1.0, 0.5, 2.2), "health": 600.0, "respawn": 30.0, "seats": [
		{"role": SEAT_DRIVER, "offset": Vector3(-0.43, 0.85, 0.28), "weapon": W_NONE, "exposed": true, "own_weapon": false, "orbit": 0.0},
		{"role": SEAT_GUNNER, "offset": Vector3(0.0, 0.87, 1.38), "weapon": W_JEEP_GUN, "exposed": true, "own_weapon": false, "orbit": 0.57},
		{"role": SEAT_PASSENGER, "offset": Vector3(0.43, 0.85, 0.28), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0}]},
	{"name": "Hélicoptère", "half": Vector3(1.6, 1.4, 4.0), "health": 900.0, "respawn": 60.0, "seats": [
		{"role": SEAT_DRIVER, "offset": Vector3(0.45, 0.85, -1.55), "weapon": W_NONE, "exposed": false, "own_weapon": false, "orbit": 0.0},
		{"role": SEAT_GUNNER, "offset": Vector3(0.55, 0.82, 0.0), "weapon": W_HELI_GUN, "exposed": true, "own_weapon": false, "orbit": 0.0},
		{"role": SEAT_PASSENGER, "offset": Vector3(-0.82, 0.7, -0.3), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0},
		{"role": SEAT_PASSENGER, "offset": Vector3(-0.82, 0.7, 0.7), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0}]},
	# Selle biplace de snowmobile.glb : pilote au guidon, passager derriere lui qui tire avec son arme.
	{"name": "Motoneige", "half": Vector3(0.6, 0.6, 1.5), "health": 320.0, "respawn": 25.0, "seats": [
		{"role": SEAT_DRIVER, "offset": Vector3(0.0, 0.6, 0.05), "weapon": W_NONE, "exposed": true, "own_weapon": false, "orbit": 0.0},
		{"role": SEAT_PASSENGER, "offset": Vector3(0.0, 0.64, 0.72), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0}]},
	# Cabine sans conducteur : quatre passagers debout aux coins, qui tirent par les baies ouvertes avec
	# leur arme. La boite est la caisse basse, du dessous a 1,34 m (1,22 m au-dessus du plancher) : elle
	# arrete les balles et la vue des bots. Accroupi, on y est tout entier ; debout, le buste depasse.
	# `cable_car` : lu par les bots (ils l'ignorent) et par le reperage de nuit (pas de moteur).
	{"name": "Cabine du téléphérique", "half": Vector3(1.15, 0.67, 1.4), "health": 520.0, "respawn": 30.0, "cable_car": true, "seats": [
		{"role": SEAT_PASSENGER, "offset": Vector3(-0.5, 0.12, -0.62), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0},
		{"role": SEAT_PASSENGER, "offset": Vector3(0.5, 0.12, -0.62), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0},
		{"role": SEAT_PASSENGER, "offset": Vector3(-0.5, 0.12, 0.62), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0},
		{"role": SEAT_PASSENGER, "offset": Vector3(0.5, 0.12, 0.62), "weapon": W_NONE, "exposed": true, "own_weapon": true, "orbit": 0.0}]},
]

const JEEP := {"accel": 9.0, "brake": 18.0, "max_speed": 24.0, "max_reverse": 8.0, "min_turn_radius": 3.0,
	"max_yaw_rate": 2.3, "steer_speed": 3.3, "steer_return": 5.0, "rear_axle": 1.38, "lean": 0.004, "max_lean": 0.07}
## La motoneige se couche davantage dans les virages ; sa chenille est a 1 m derriere le centre.
const SNOWMOBILE := {"accel": 11.0, "brake": 14.0, "max_speed": 27.0, "max_reverse": 5.0, "min_turn_radius": 3.4,
	"max_yaw_rate": 2.5, "steer_speed": 3.8, "steer_return": 5.5, "rear_axle": 1.0, "lean": 0.011, "max_lean": 0.26}
const RUN_OVER_SPEED := 6.0
const HELI_MAX_SPEED := 28.0
const HELI_ACCEL := 10.0
const HELI_CLIMB_SPEED := 8.0
const HELI_YAW_RATE := 1.6
const HELI_CEILING := 70.0
const VEHICLE_KILL_CREDIT := 10.0

# --- Modes de jeu ---------------------------------------------------------------
enum { MODE_FFA, MODE_TDM, MODE_CTF, MODE_ASSAULT, MODE_SURVIVAL, MODE_MISSION, MODE_COUNT }
const MODE_NAMES := ["Chacun pour soi", "Match à mort par équipe", "Capture du drapeau", "Assaut", "Survie", "Mission"]
const MODE_DESCRIPTIONS := [
	"Tous contre tous : le premier à la limite d'éliminations gagne.",
	"Deux équipes s'affrontent, chaque élimination compte.",
	"Ramenez le drapeau ennemi à votre base.",
	"Les Bleus doivent tenir chaque checkpoint ; les Rouges défendent.",
	"Résistez à des vagues d'ennemis de plus en plus dures.",
	"Coop contre les bots : six objectifs au Val de Corre (2,4 km, véhicules), raid de nuit aux Quais ou assaut de la station du Pic Sentinelle."]
## Camp du joueur : les humains rejoignent les Bleus, qui attaquent en assaut, resistent aux vagues en survie et
## forment l'escouade en mission.
const ASSAULT_ATTACKERS := Team.BLUE
const ASSAULT_DEFENDERS := Team.RED
const SURVIVAL_DEFENDERS := Team.BLUE
const SURVIVAL_WAVES := Team.RED
const MISSION_SQUAD := Team.BLUE
const MISSION_ENEMY := Team.RED
const MISSION_MAX_SQUAD := 8
const SURVIVAL_REINFORCEMENT_DELAY := 10.0
const ASSAULT_DEFENDER_DELAY := 5.0
## Les cartes, dans l'ordre de BattleOfDuty. `versus` : proposee aux modes d'affrontement ; `mission` : scenario
## de la mission qui s'y joue (-1 : aucune).
const MAPS := [
	{"name": "Terrain d'essai", "key": "proving", "scene": "res://scenes/maps/proving.tscn", "versus": true, "mission": -1},
	{"name": "Village", "key": "village", "scene": "res://scenes/maps/village.tscn", "versus": true, "mission": -1},
	{"name": "Aéroport", "key": "airport", "scene": "res://scenes/maps/airport.tscn", "versus": true, "mission": -1},
	{"name": "Quais de Manhattan", "key": "harbor", "scene": "res://scenes/maps/harbor.tscn", "versus": true, "mission": 1},
	{"name": "Pic Sentinelle", "key": "summit", "scene": "res://scenes/maps/summit.tscn", "versus": true, "mission": 2},
	{"name": "Val de Corre", "key": "valley", "scene": "res://scenes/maps/valley.tscn", "versus": false, "mission": 0},
]
const MAP_HARBOR := 3
const MAP_SUMMIT := 4
const MAP_VALLEY := 5


static func is_mission_map(map_id: int) -> bool:
	return map_id >= 0 and map_id < MAPS.size() and int(MAPS[map_id]["mission"]) >= 0


## Cartes proposees pour un mode : celles de mission en mission, celles d'affrontement sinon.
static func maps_for_mode(mode: int) -> Array[int]:
	var out: Array[int] = []
	for i in MAPS.size():
		if (mode == MODE_MISSION and int(MAPS[i]["mission"]) >= 0) or (mode != MODE_MISSION and MAPS[i]["versus"]):
			out.append(i)
	return out


## Deux camps ouverts aux humains (match a mort par equipe, drapeau, assaut). En survie et en mission, tous les
## humains sont dans le meme camp.
static func has_team_choice(mode: int) -> bool:
	return is_team_mode(mode) and mode != MODE_SURVIVAL and mode != MODE_MISSION


## Delai ajoute au temps de reapparition normal selon le mode et l'equipe (regles de l'hote et compte a rebours
## du HUD).
static func extra_respawn_delay(mode: int, team: int, wave_in_progress: bool) -> float:
	if mode == MODE_ASSAULT and team == ASSAULT_DEFENDERS:
		return ASSAULT_DEFENDER_DELAY
	if mode == MODE_SURVIVAL and team == SURVIVAL_DEFENDERS and wave_in_progress:
		return SURVIVAL_REINFORCEMENT_DELAY
	return 0.0

enum { SKILL_RECRUIT, SKILL_REGULAR, SKILL_HARDENED, SKILL_VETERAN, SKILL_ELITE }
const SKILL_NAMES := ["Recrue", "Régulier", "Aguerri", "Vétéran", "Élite"]
## Les bots ne trichent pas : meme commande que les humains, ligne de vue reelle ; ce sont leurs
## reflexes et leur precision qui changent.
const BOT_SKILLS := [
	{"reaction": 0.90, "aim_error": 9.0, "settle": 2.0, "turn": 110.0, "fov": 90.0, "view": 45.0, "lead": 0.0, "strafe": 0.0,
		"grenade": 0.0, "headshot": 0.0, "burst": 0.0, "tolerance": 12.0, "focus": 0.3},
	{"reaction": 0.60, "aim_error": 6.0, "settle": 1.4, "turn": 180.0, "fov": 105.0, "view": 65.0, "lead": 0.3, "strafe": 0.3,
		"grenade": 0.04, "headshot": 0.1, "burst": 0.25, "tolerance": 8.0, "focus": 0.5},
	{"reaction": 0.42, "aim_error": 4.0, "settle": 1.0, "turn": 260.0, "fov": 115.0, "view": 85.0, "lead": 0.6, "strafe": 0.5,
		"grenade": 0.08, "headshot": 0.2, "burst": 0.5, "tolerance": 5.0, "focus": 0.65},
	{"reaction": 0.28, "aim_error": 2.5, "settle": 0.7, "turn": 380.0, "fov": 125.0, "view": 110.0, "lead": 0.85, "strafe": 0.75,
		"grenade": 0.12, "headshot": 0.35, "burst": 0.7, "tolerance": 3.5, "focus": 0.8},
	{"reaction": 0.18, "aim_error": 1.2, "settle": 0.45, "turn": 540.0, "fov": 140.0, "view": 140.0, "lead": 1.0, "strafe": 1.0,
		"grenade": 0.18, "headshot": 0.55, "burst": 0.9, "tolerance": 2.5, "focus": 0.9},
]
const BOT_NAMES := ["Alpha", "Bishop", "Cobra", "Dagger", "Echo", "Falcon", "Ghost", "Hunter", "Iceman", "Jester", "Kilo",
	"Lynx", "Maverick", "Nomad", "Outlaw", "Phantom", "Quartz", "Raven", "Saber", "Talon", "Viper", "Wolf",
	"Xray", "Yankee", "Zulu", "Blaze", "Cipher", "Drake", "Flint", "Gunner", "Havoc", "Reaper"]


## Reglages d'une partie, choisis par l'hote et transmis aux clients.
static func default_settings() -> Dictionary:
	return {"mode": MODE_TDM, "map": 0, "time_limit": 600, "score_limit": 75, "players_per_team": 6, "max_humans": 8,
		"fill_bots": true, "bot_count": 6, "bot_skill": SKILL_REGULAR, "respawn_delay": 4, "friendly_fire": false,
		"vehicles": true, "third_person": true, "assault_hold": 10, "survival_waves": 8}


static func mode_defaults(settings: Dictionary) -> void:
	match int(settings["mode"]):
		MODE_FFA:
			settings["score_limit"] = 30
			settings["time_limit"] = 600
		MODE_TDM:
			settings["score_limit"] = 75
			settings["time_limit"] = 600
		MODE_CTF:
			settings["score_limit"] = 3
			settings["time_limit"] = 900
		MODE_ASSAULT:
			settings["score_limit"] = 0
			settings["time_limit"] = 300
		MODE_SURVIVAL:
			settings["score_limit"] = 0
			settings["time_limit"] = 0
		MODE_MISSION:
			settings["score_limit"] = 0
			settings["time_limit"] = 3600
			settings["players_per_team"] = 6
			if not is_mission_map(int(settings["map"])):
				settings["map"] = MAP_VALLEY


static func sanitize_settings(s: Dictionary) -> Dictionary:
	var out := default_settings()
	for key: String in out:
		if s.has(key) and typeof(s[key]) == typeof(out[key]):
			out[key] = s[key]
	out["mode"] = clampi(out["mode"], 0, MODE_COUNT - 1)
	out["map"] = clampi(out["map"], 0, MAPS.size() - 1)
	# La mission se joue au Val de Corre, aux Quais ou au Pic Sentinelle ; le Val ne sert qu'a la mission.
	if out["mode"] == MODE_MISSION:
		if not is_mission_map(out["map"]):
			out["map"] = MAP_VALLEY
	elif not MAPS[out["map"]]["versus"]:
		out["map"] = 0
	var cap := MAX_PLAYERS / 2 if is_team_mode(out["mode"]) and out["mode"] != MODE_SURVIVAL else MAX_PLAYERS
	if out["mode"] == MODE_SURVIVAL:
		cap = 8
	elif out["mode"] == MODE_MISSION:
		cap = MISSION_MAX_SQUAD
	out["assault_hold"] = clampi(out["assault_hold"], 3, 120)
	out["survival_waves"] = clampi(out["survival_waves"], 1, 50)
	out["players_per_team"] = clampi(out["players_per_team"], 1, cap)
	out["max_humans"] = clampi(out["max_humans"], 1, MAX_PLAYERS)
	out["bot_count"] = clampi(out["bot_count"], 0, MAX_PLAYERS - 1)
	out["bot_skill"] = clampi(out["bot_skill"], 0, BOT_SKILLS.size() - 1)
	out["respawn_delay"] = clampi(out["respawn_delay"], 0, 30)
	out["time_limit"] = clampi(out["time_limit"], 0, 7200)
	out["score_limit"] = clampi(out["score_limit"], 0, 999)
	return out


static func is_team_mode(mode: int) -> bool:
	return mode != MODE_FFA


static func max_players(settings: Dictionary) -> int:
	# En survie et en mission, les places restantes sont reservees aux bots ennemis.
	return mini(MAX_PLAYERS, int(settings["players_per_team"]) * (2 if has_team_choice(settings["mode"]) else 1))


# --- Zones de tir du corps -------------------------------------------------------
enum { ZONE_NONE, ZONE_HEAD, ZONE_TORSO, ZONE_LIMB }
enum { POSE_STANDING, POSE_CROUCHING, POSE_SEATED }
const LIMB_DAMAGE := 0.75
## Volumes au repere du soldat (x a droite, y depuis les pieds, -z devant) : [zone, centre, demi-tailles, rayon].
const HIT_SHAPES := [
	[[ZONE_HEAD, Vector3(0, 1.65, 0), Vector3.ZERO, 0.13],
		[ZONE_TORSO, Vector3(0, 1.22, 0.035), Vector3(0.24, 0.30, 0.17), 0.0],
		[ZONE_LIMB, Vector3(0, 1.25, -0.30), Vector3(0.20, 0.12, 0.15), 0.0],
		[ZONE_LIMB, Vector3(0, 0.46, 0), Vector3(0.18, 0.46, 0.20), 0.0]],
	[[ZONE_HEAD, Vector3(0, 1.05, 0), Vector3.ZERO, 0.13],
		[ZONE_TORSO, Vector3(-0.07, 0.76, 0.15), Vector3(0.22, 0.24, 0.19), 0.0],
		[ZONE_LIMB, Vector3(0, 0.80, -0.30), Vector3(0.20, 0.10, 0.15), 0.0],
		[ZONE_LIMB, Vector3(-0.16, 0.27, 0.30), Vector3(0.19, 0.27, 0.62), 0.0]],
	[[ZONE_HEAD, Vector3(0, 1.05, 0), Vector3.ZERO, 0.13],
		[ZONE_TORSO, Vector3(0, 0.62, 0), Vector3(0.21, 0.30, 0.21), 0.0]],
]

enum { KILL_WEAPON, KILL_FALL, KILL_CRASH, KILL_VEHICLE, KILL_DROWN }
enum { EV_KILL, EV_MATCH_ENDED, EV_JOINED, EV_LEFT, EV_VEHICLE_DESTROYED, EV_EXPLOSION, EV_RESUPPLY, EV_TEAM_CHANGED,
	EV_MATCH_STARTED,
	EV_FLAG_TAKEN, EV_FLAG_DROPPED, EV_FLAG_RETURNED, EV_FLAG_CAPTURED, EV_CHECKPOINT_CAPTURED, EV_WAVE_STARTED, EV_WAVE_CLEARED,
	# Mission (value : objectif, sauf mention)
	EV_OBJECTIVE_ACTIVATED, EV_OBJECTIVE_COMPLETED, EV_INTEL_TAKEN, EV_INTEL_DROPPED, EV_CHARGE_PLANTED, EV_CONVOY_LOST,
	EV_REINFORCEMENTS, EV_ALARM, EV_CARGO_EMPTY, EV_SQUAD_ORDER, EV_SQUAD_TARGET_DOWN }

# --- Nuit ------------------------------------------------------------------------
## La nuit, un ennemi a moins de NIGHT_SPOT_DISTANCE se voit toujours ; plus loin, il doit recevoir des lumieres
## fixes une luminance d'au moins NIGHT_SPOT_LIGHT x (1 + d / 25 m). Mission des Quais (discretion) :
## STEALTH_SPOT_LIGHT, on ne se detache de la nuit que dans les flaques de lumiere.
const NIGHT_SPOT_DISTANCE := 7.0
const NIGHT_SPOT_LIGHT := 0.08
const STEALTH_SPOT_LIGHT := 0.3


# --- Angles ----------------------------------------------------------------------
static func flat_forward(yaw: float) -> Vector3:
	return Vector3(-sin(yaw), 0.0, -cos(yaw))


static func flat_right(yaw: float) -> Vector3:
	return Vector3(cos(yaw), 0.0, -sin(yaw))


static func forward(yaw: float, pitch: float) -> Vector3:
	var cp := cos(pitch)
	return Vector3(-sin(yaw) * cp, sin(pitch), -cos(yaw) * cp)


static func yaw_of(dir: Vector3) -> float:
	return atan2(-dir.x, -dir.z)


static func pitch_of(dir: Vector3) -> float:
	return atan2(dir.y, sqrt(dir.x * dir.x + dir.z * dir.z))


## Repere local (x a droite, y en haut, -z devant) vers le monde.
static func rotate_y(local: Vector3, yaw: float) -> Vector3:
	return flat_right(yaw) * local.x + Vector3(0.0, local.y, 0.0) - flat_forward(yaw) * local.z


static func inverse_rotate_y(world: Vector3, yaw: float) -> Vector3:
	return Vector3(world.dot(flat_right(yaw)), world.y, -world.dot(flat_forward(yaw)))


static func approach(v: float, target: float, max_step: float) -> float:
	return minf(v + max_step, target) if v < target else maxf(v - max_step, target)


static func approach_angle(a: float, target: float, max_step: float) -> float:
	var d := wrapf(target - a, -PI, PI)
	return wrapf(a + clampf(d, -max_step, max_step), -PI, PI)


static func dist_xz(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Degats d'une chute qui touche le sol a `impact_speed` (m/s, vers le bas).
static func fall_damage(impact_speed: float) -> float:
	var height := impact_speed * impact_speed / (2.0 * GRAVITY)
	return maxf(0.0, (height - SAFE_FALL_HEIGHT) / (LETHAL_FALL_HEIGHT - SAFE_FALL_HEIGHT) * MAX_HEALTH)


## Rayon contre une boite alignee sur les axes ; renvoie [t, normale] ou [] sans impact avant `max_t`.
static func ray_aabb(origin: Vector3, dir: Vector3, bmin: Vector3, bmax: Vector3, max_t: float) -> Array:
	var t0 := 0.0
	var t1 := max_t
	var normal := Vector3.ZERO
	for axis in 3:
		var o: float = origin[axis]
		var d: float = dir[axis]
		if absf(d) < 1e-8:
			if o < bmin[axis] or o > bmax[axis]:
				return []
			continue
		var ta := (bmin[axis] - o) / d
		var tb := (bmax[axis] - o) / d
		var sign := -1.0
		if ta > tb:
			var swap := ta
			ta = tb
			tb = swap
			sign = 1.0
		if ta > t0:
			t0 = ta
			normal = Vector3.ZERO
			normal[axis] = sign
		t1 = minf(t1, tb)
		if t0 > t1:
			return []
	return [t0, normal]


static func ray_sphere(origin: Vector3, dir: Vector3, center: Vector3, radius: float, max_t: float) -> float:
	var oc := origin - center
	var b := oc.dot(dir)
	var c := oc.dot(oc) - radius * radius
	var disc := b * b - c
	if disc < 0.0:
		return -1.0
	var t := -b - sqrt(disc)
	if t < 0.0:
		t = 0.0 if c <= 0.0 else -1.0
	return t if t >= 0.0 and t <= max_t else -1.0
