class_name PlayerState
extends RefCounted
## Etat d'un joueur (humain ou bot). Sur l'hote, le World le fait vivre ; chez un client, il est
## rempli par les snapshots. L'affichage, le HUD et les bots ne lisent que cet etat.

# Identite (repliquee par la liste des joueurs)
var id := 0
var active := false
var is_bot := false
var serial := 0                 # unique par arrivee : detecte la reutilisation d'une place
var team := 0
var name := ""
var classes: Array = []         # trois classes : {name, primary, vest, skin}
var bot_skill := 1

# Cycle de vie
var alive := false
var ready_to_spawn := false     # un humain choisit d'abord sa classe
var class_index := 0
var pending_class := 0
var respawn_timer := 0.0
var spawn_protection := 0.0
var spawn_hold := 0.0             # hote : la vue reste celle du point d'apparition tant que le joueur ne l'a pas prise

# Physique
var pos := Vector3.ZERO         # les pieds
var vel := Vector3.ZERO
var yaw := 0.0
var pitch := 0.0
var on_ground := false
var crouching := false
var aiming := false
var aim_progress := 0.0
var sprinting := false
var on_ladder := false
var ladder_cooldown := 0.0

# Combat
var health := 100.0
var time_since_damage := 99.0
var last_attacker := -1
var w_id: Array[int] = [0, 5]   # arme principale, pistolet
var w_mag: Array[int] = [0, 0]
var w_res: Array[int] = [0, 0]
var slot := 0
var grenades := 0
var fire_cooldown := 0.0
var reload_timer := 0.0
var equip_timer := 0.0
var melee_cooldown := 0.0
var grenade_cooldown := 0.0
var bloom := 0.0
var crate_cooldown := 0.0
var shot_counter := 0           # +1 a chaque tir (effets cote affichage)
var melee_counter := 0
var hit_counter := 0            # +1 quand ce joueur touche quelqu'un
var damage_counter := 0         # +1 quand il est touche
var damage_dir := 0.0           # lacet de la source du coup
var time_since_shot := 99.0
var quiet_shot := false          # le dernier tir etait celui d'une arme a silencieux
var night_vision := false        # lunettes de vision nocturne baissees (raid des Quais)

# Vehicule
var vehicle := -1
var seat := 0

# Score
var kills := 0
var deaths := 0
var score := 0

# Commande (hote uniquement)
var cmd_forward := 0.0
var cmd_right := 0.0
var cmd_yaw := 0.0
var cmd_pitch := 0.0
var cmd_buttons := 0
var cmd_slot := -1
var last_buttons := 0
var pending_press := 0          # fronts montants accumules entre deux pas

# Affichage : position au pas precedent (hote) ou lissee (client)
var prev_pos := Vector3.ZERO
var view_pos := Vector3.ZERO
var death_pos := Vector3.ZERO
var death_time := -100.0


func reset(slot_id: int) -> void:
	var fresh := PlayerState.new()
	for prop in fresh.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
			set(prop["name"], fresh.get(prop["name"]))
	id = slot_id


func height() -> float:
	return Defs.CROUCH_HEIGHT if crouching else Defs.STAND_HEIGHT


func eye_pos() -> Vector3:
	return pos + Vector3(0.0, height() - Defs.EYE_BELOW_TOP, 0.0)


func chest_pos() -> Vector3:
	return pos + Vector3(0.0, height() * 0.65, 0.0)


func head_center() -> Vector3:
	return pos + Vector3(0.0, height() - Defs.HEAD_TOP_GAP - Defs.HEAD_RADIUS, 0.0)


func loadout() -> Dictionary:
	return classes[mini(class_index, classes.size() - 1)]


func vest() -> int:
	return int(loadout()["vest"])


func in_vehicle() -> bool:
	return vehicle >= 0


func active_weapon() -> int:
	return w_id[slot]


func has(button: int) -> bool:
	return (cmd_buttons & button) != 0
