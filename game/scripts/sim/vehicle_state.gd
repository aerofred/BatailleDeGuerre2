class_name VehicleState
extends RefCounted
## Etat d'un vehicule (jeep, helicoptere, motoneige, cabine du telepherique). `pos` : centre de la face inferieure.

var active := false
var type := 0
var team := 0                    # equipe proprietaire (affichage) ; tout le monde peut l'utiliser
var spawn_index := -1
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var yaw := 0.0
var tilt_pitch := 0.0            # > 0 : nez en bas
var tilt_roll := 0.0
var health := 0.0
var respawn_timer := 0.0
var rotor := 0.0                 # regime du rotor [0, 1]
var steer := 0.0                 # braquage de la jeep [-1, 1] (hote)
var occupants: Array[int] = [-1, -1, -1, -1]
var last_attacker := -1
var time_since_attack := 0.0
# Arme montee (poste de tireur)
var gun_magazine := 0
var gun_reload := 0.0
var gun_cooldown := 0.0
var gun_bloom := 0.0
# Affichage
var prev_pos := Vector3.ZERO
var prev_yaw := 0.0
var view_pos := Vector3.ZERO
var view_yaw := 0.0


func def() -> Dictionary:
	return Defs.VEHICLES[type]


func half() -> Vector3:
	return Defs.VEHICLES[type]["half"]


## Pieds de l'occupant de la place `seat`, dont la visee fait l'angle `aim_yaw` avec le monde.
func seat_pos(seat: int, aim_yaw: float) -> Vector3:
	return seat_pos_at(pos, yaw, seat, aim_yaw)


## Idem, pour un vehicule place en `base_pos` au cap `base_yaw` (position affichee).
func seat_pos_at(base_pos: Vector3, base_yaw: float, seat: int, aim_yaw: float) -> Vector3:
	var s: Dictionary = Defs.VEHICLES[type]["seats"][mini(seat, Defs.VEHICLES[type]["seats"].size() - 1)]
	var local: Vector3 = s["offset"]
	if s["orbit"] > 0.0:
		local -= Defs.rotate_y(Vector3(0, 0, -1), aim_yaw - base_yaw) * float(s["orbit"])
	return base_pos + Defs.rotate_y(local, base_yaw)


func free_seat() -> int:
	var count: int = Defs.VEHICLES[type]["seats"].size()
	for s in count:
		if occupants[s] < 0:
			return s
	return -1
