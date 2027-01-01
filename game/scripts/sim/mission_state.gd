class_name MissionState
extends RefCounted
## Etat de la mission, tenu par le mode de jeu sur l'hote et replique aux clients (World.mode_state).
## Six objectifs : le 0 est facultatif, les cinq autres s'enchainent. Les cibles sont les points ou
## l'on maintient Utiliser (charge a poser, documents a prendre, conteneur a fouiller).

enum { LOCKED, ACTIVE, DONE }
enum { INTEL_IN_PLACE, INTEL_CARRIED, INTEL_DROPPED, INTEL_DELIVERED }
enum { ORDER_FOLLOW, ORDER_HOLD, ORDER_MOVE, ORDER_OBJECTIVE, ORDER_ELIMINATE, ORDER_COUNT }
enum { SCENARIO_VALLEY, SCENARIO_HARBOR, SCENARIO_SUMMIT }

const OBJECTIVE_COUNT := 6
const INTERACT_RANGE := 1.8       # portee d'une charge, des documents, d'une porte a inspecter
const FIRE_RULE_EVENT := 255      # evenement d'ordre : la regle de tir seule
const ORDER_NAMES := ["SUIVEZ-MOI", "TENEZ LA POSITION", "ALLEZ LÀ", "OBJECTIF", "ÉLIMINEZ LA CIBLE"]

# Val de Corre
enum { RELAY, INTEL, BRIDGE, CONVOY, DEPOT, EXTRACTION }
# Raids (Quais, Pic Sentinelle)
enum { POWER, LOOKOUT, CARGO, SABOTAGE, MANIFEST, RAID_EXTRACTION }

const VALLEY_NAMES := ["Relais radio", "Renseignements", "Pont de Corre", "Convoi du génie", "Dépôt de carburant", "Extraction"]
const VALLEY_HINTS := [
	"Facultatif : faire sauter le relais coupe les renforts ennemis.",
	"Prendre les documents dans une maison de Corre et les rapporter au ralliement.",
	"Tenir la tête de pont, rive est, sans ennemi dans la zone.",
	"Escorter la jeep du génie jusqu'au dépôt : elle s'arrête sous le feu.",
	"Poser une charge sur chacune des trois cuves marquées, puis s'éloigner.",
	"Rejoindre la zone d'extraction de l'aérodrome et repousser deux vagues."]
const HARBOR_NAMES := ["Courant du port", "Guetteur de la grue", "Cargaison", "Sabotage", "Manifeste", "Extraction"]
const HARBOR_HINTS := [
	"Facultatif : couper le courant au transformateur du hangar ouest éteint les lumières du port.",
	"Abattre le tireur posté sur la passerelle du grutier, au-dessus du quai.",
	"Inspecter les conteneurs marqués au fond de la cale : un seul porte les armes.",
	"Poser une charge sur le conteneur d'armes et une sur le moteur principal, puis s'éloigner.",
	"Prendre le manifeste dans le château et le descendre sur le quai.",
	"Tenir le bout est du quai jusqu'à l'arrivée de la vedette."]
const SUMMIT_NAMES := ["Relais radio", "Tireur de la tour", "Terminaux", "Sabotage", "Codes", "Extraction"]
const SUMMIT_HINTS := [
	"Facultatif : saboter le relais radio de l'éperon nord-est : la station appellera moins de renforts.",
	"Abattre le tireur posté sur le toit de la tour radar.",
	"Fouiller les terminaux marqués de la station : un seul garde les codes.",
	"Poser une charge sur le terminal des codes et une sur les groupes de l'annexe, puis s'éloigner.",
	"Prendre le disque des codes dans la salle de contrôle et le descendre au refuge.",
	"Redescendre au chalet et tenir sa terrasse jusqu'à l'hélicoptère."]
const SITE_NAMES := ["Base avancée", "Relais radio", "Corre", "Pont", "Dépôt", "Aérodrome"]

var scenario := SCENARIO_VALLEY
var objectives: Array[Dictionary] = []      # {status, progress [0, 1], pos (marqueur)}
var targets: Array[Dictionary] = []         # {pos, progress [0, 1], done, objective}
var intel := INTEL_IN_PLACE
var intel_pos := Vector3.ZERO
var intel_carrier := -1
var convoy := -1                 # vehicule du convoi
var detonation := 0.0            # compte a rebours avant l'explosion des charges (s)
var wave := 0                    # extraction : vague en cours (0 : aucune)
var wave_count := 0
var wave_timer := 0.0            # avant la prochaine vague (s)
var alarm := false               # raid : la garnison est en alerte
# Raid, avant l'alerte : soupcon de chaque garde (0 a 1 : a 1, il donne l'alerte) et le Bleu qu'il a remarque.
var suspicion := PackedFloat32Array()
var suspect := PackedInt32Array()
# Commandement de l'escouade : chef (-1 : les bots remplissent la mission seuls), ordre, regle de tir.
var leader := -1
var order := ORDER_OBJECTIVE
var hold_fire := false           # « ne tirez pas » : seulement si le chef tire, si on les touche, ou a l'alerte
var order_pos := Vector3.ZERO
var order_target := -1


func _init() -> void:
	reset()


func reset() -> void:
	objectives.clear()
	for i in OBJECTIVE_COUNT:
		objectives.append({"status": LOCKED, "progress": 0.0, "pos": Vector3.ZERO})
	targets.clear()
	intel = INTEL_IN_PLACE
	intel_pos = Vector3.ZERO
	intel_carrier = -1
	convoy = -1
	detonation = 0.0
	wave = 0
	wave_count = 0
	wave_timer = 0.0
	alarm = false
	suspicion.resize(Defs.MAX_PLAYERS)
	suspicion.fill(0.0)
	suspect.resize(Defs.MAX_PLAYERS)
	suspect.fill(-1)
	leader = -1
	order = ORDER_OBJECTIVE
	hold_fire = false
	order_pos = Vector3.ZERO
	order_target = -1


func active() -> bool:
	return not targets.is_empty()


func is_raid() -> bool:
	return scenario != SCENARIO_VALLEY


func status(o: int) -> int:
	return objectives[o]["status"]


## Objectif principal en cours (OBJECTIVE_COUNT : mission terminee).
func current() -> int:
	for i in range(1, OBJECTIVE_COUNT):
		if int(objectives[i]["status"]) == ACTIVE:
			return i
	return OBJECTIVE_COUNT


func completed() -> int:
	var n := 0
	for o in objectives:
		if int(o["status"]) == DONE:
			n += 1
	return n


## Objectif des documents qu'on porte (Val : renseignements ; raids : manifeste, codes).
func carry_objective() -> int:
	return MANIFEST if is_raid() else INTEL


func objective_name(o: int) -> String:
	if o < 0 or o >= OBJECTIVE_COUNT:
		return "?"
	return [VALLEY_NAMES, HARBOR_NAMES, SUMMIT_NAMES][scenario][o]


func objective_hint(o: int) -> String:
	if o < 0 or o >= OBJECTIVE_COUNT:
		return ""
	return [VALLEY_HINTS, HARBOR_HINTS, SUMMIT_HINTS][scenario][o]


## Point a montrer pour l'objectif en cours (documents portes : la ou les rapporter).
func marker(o: int, layout: Dictionary) -> Vector3:
	if o == carry_objective() and intel == INTEL_CARRIED:
		return layout.get("intel_drop", intel_pos)
	return objectives[o]["pos"]


# --- Replication ------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {"sc": scenario, "ob": objectives, "tg": targets, "in": intel, "ip": intel_pos, "ic": intel_carrier, "cv": convoy,
		"dt": snappedf(detonation, 0.1), "wv": wave, "wc": wave_count, "wt": snappedf(wave_timer, 0.5), "al": alarm, "su": _suspicion_bytes(),
		"sp": suspect, "ld": leader, "or": order, "hf": hold_fire, "op": order_pos, "ot": order_target}


func _suspicion_bytes() -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(suspicion.size())
	for i in suspicion.size():
		out[i] = clampi(roundi(suspicion[i] * 20.0), 0, 255)
	return out


func from_dict(d: Dictionary) -> void:
	scenario = int(d.get("sc", scenario))
	var ob: Array = d.get("ob", [])
	if ob.size() == OBJECTIVE_COUNT:
		objectives.clear()
		for o: Dictionary in ob:
			objectives.append(o)
	targets.clear()
	for t: Dictionary in d.get("tg", []):
		targets.append(t)
	intel = int(d.get("in", 0))
	intel_pos = d.get("ip", Vector3.ZERO)
	intel_carrier = int(d.get("ic", -1))
	convoy = int(d.get("cv", -1))
	detonation = float(d.get("dt", 0.0))
	wave = int(d.get("wv", 0))
	wave_count = int(d.get("wc", 0))
	wave_timer = float(d.get("wt", 0.0))
	alarm = bool(d.get("al", false))
	var su: PackedByteArray = d.get("su", PackedByteArray())
	for i in mini(su.size(), suspicion.size()):
		suspicion[i] = su[i] / 20.0
	var sp: PackedInt32Array = d.get("sp", PackedInt32Array())
	for i in mini(sp.size(), suspect.size()):
		suspect[i] = sp[i]
	leader = int(d.get("ld", -1))
	order = int(d.get("or", ORDER_OBJECTIVE))
	hold_fire = bool(d.get("hf", false))
	order_pos = d.get("op", Vector3.ZERO)
	order_target = int(d.get("ot", -1))
