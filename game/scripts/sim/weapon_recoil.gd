class_name WeaponRecoil
extends RefCounted
## Recul : chaque tir releve la vue. Une part du releve reste acquise (le tireur doit ramener sa
## visee), l'autre revient d'elle-meme. Les angles envoyes a l'hote incluent le tout : les tirs
## suivants partent plus haut, sans message reseau. Joueurs et bots subissent le meme.

const RISE_TIME := 0.03      # le releve se fait en quelques centiemes
const RETURN_RATE := 5.0     # retour de la part passagere (par seconde)

var _rng := RandomNumberGenerator.new()
var _pending_yaw := 0.0      # releve pas encore applique (degres)
var _pending_pitch := 0.0
var _yaw := 0.0              # part qui revient (degres)
var _pitch := 0.0


func _init(rng_seed := 0x5EC011) -> void:
	_rng.seed = rng_seed


func reset() -> void:
	_pending_yaw = 0.0
	_pending_pitch = 0.0
	_yaw = 0.0
	_pitch = 0.0


static func kick_deg(weapon: int, aiming: bool, crouching: bool) -> float:
	var k: float = Defs.weapon(weapon)["recoil"]
	if aiming:
		k *= Defs.RECOIL_AIM_FACTOR
	if crouching:
		k *= Defs.RECOIL_CROUCH_FACTOR
	return k


func kick(weapon: int, aiming: bool, crouching: bool, shots := 1) -> void:
	var k := kick_deg(weapon, aiming, crouching)
	if k <= 0.0:
		return
	for i in shots:
		_pending_pitch += k
		_pending_yaw += k * Defs.RECOIL_YAW_RATIO * _rng.randf_range(-1.0, 1.0)


## Avance d'un pas ; renvoie la part acquise a ajouter a la vue (radians) : Vector2(lacet, tangage).
func update(dt: float) -> Vector2:
	if dt <= 0.0:
		return Vector2.ZERO
	var rise := 1.0 - exp(-dt / RISE_TIME)
	var dp := _pending_pitch * rise
	var dy := _pending_yaw * rise
	_pending_pitch -= dp
	_pending_yaw -= dy
	var back := exp(-dt * RETURN_RATE)
	_pitch = (_pitch + dp * Defs.RECOIL_RETURN) * back
	_yaw = (_yaw + dy * Defs.RECOIL_RETURN) * back
	return Vector2(deg_to_rad(dy * (1.0 - Defs.RECOIL_RETURN)), deg_to_rad(dp * (1.0 - Defs.RECOIL_RETURN)))


## Decalage passager de la vue (radians).
func yaw() -> float:
	return deg_to_rad(_yaw)


func pitch() -> float:
	return deg_to_rad(_pitch)
