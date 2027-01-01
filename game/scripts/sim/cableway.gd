class_name Cableway
extends RefCounted
## Telepherique (BattleOfDuty, game/Cableway.cpp) : deux cables paralleles, une cabine par cable, en
## va-et-vient. La cabine 0 part de la gare basse sur le cable du cote -side, la cabine 1 de la gare
## haute sur l'autre : elles se croisent a mi-ligne. Leur marche suit une horloge (temps de la
## partie) : arret en gare, depart en douceur, vitesse de croisiere, arrivee. L'hote la calcule a
## chaque pas ; les clients recoivent la position comme pour tout vehicule.
##
## La ligne est un dictionnaire (metadonnee `cableway` de la carte, repere Godot) :
##   heads : tetes de la gare basse, des pylones puis de la gare haute (les cables pendent de l'une a l'autre)
##   side  : demi-ecart des deux cables, de part et d'autre de la ligne des tetes
##   hang  : du cable au dessous de la cabine (suspente et cabine)
##   dock  : arret en gare, distance a la tete de la gare le long de la ligne

const CABIN_SPEED := 9.0       # vitesse de croisiere (m/s)
const CABIN_ACCEL := 0.9       # acceleration au depart et a l'arrivee (m/s2)
const CABIN_DWELL := 12.0      # arret en gare (s)
const CABLE_LIFT := 0.5        # le cable passe au-dessus des tetes, sur les galets
const CABLE_SAG := 0.02        # fleche au milieu d'une portee, en part de sa longueur


static func exists(c: Dictionary) -> bool:
	return (c.get("heads", []) as Array).size() >= 2


## Cote (-1 ou +1) du cable de la cabine `cabin` (0 ou 1).
static func cabin_side(cabin: int) -> float:
	return -1.0 if cabin == 0 else 1.0


## Direction horizontale en travers de la portee de `a` a `b` (le cote +side).
static func across(a: Vector3, b: Vector3) -> Vector3:
	return Vector3(b.z - a.z, 0.0, a.x - b.x).normalized()


## Point d'un cable de la tete `a` a la tete `b`, a la fraction `t`, decale de `side` m en travers.
static func cable_point(a: Vector3, b: Vector3, t: float, side: float) -> Vector3:
	var run := Vector2(b.x - a.x, b.z - a.z).length()
	return a.lerp(b, t) + across(a, b) * side + Vector3(0.0, CABLE_LIFT - CABLE_SAG * run * 4.0 * t * (1.0 - t), 0.0)


## Longueur de la ligne (somme des portees, de tete en tete).
static func length(c: Dictionary) -> float:
	var heads: Array = c["heads"]
	var total := 0.0
	for i in heads.size() - 1:
		total += (heads[i] as Vector3).distance_to(heads[i + 1])
	return total


## Point du cable `side` a l'abscisse `s` (m) le long de la ligne, depuis la gare basse.
static func cable_at(c: Dictionary, s: float, side: float) -> Vector3:
	var heads: Array = c["heads"]
	var before := 0.0
	for i in heads.size() - 1:
		var span := (heads[i] as Vector3).distance_to(heads[i + 1])
		if s <= before + span or i + 2 == heads.size():
			return cable_point(heads[i], heads[i + 1], clampf((s - before) / span, 0.0, 1.0), side)
		before += span
	return heads[heads.size() - 1]


## Pente du cable (dy par metre horizontal, vers la gare haute) au droit du point `p`.
static func slope(c: Dictionary, p: Vector3) -> float:
	var heads: Array = c["heads"]
	for i in heads.size() - 1:
		var a: Vector3 = heads[i]
		var b: Vector3 = heads[i + 1]
		var d := Vector2(b.x - a.x, b.z - a.z)
		var run2 := d.length_squared()
		if run2 < 1e-6:
			continue
		var t := Vector2(p.x - a.x, p.z - a.z).dot(d) / run2
		if t > 1.0 and i + 2 < heads.size():
			continue
		var run := sqrt(run2)
		return ((b.y - a.y) - CABLE_SAG * run * 4.0 * (1.0 - 2.0 * clampf(t, 0.0, 1.0))) / run
	return 0.0


## Marche d'un aller de `distance` m : acceleration, croisiere, freinage.
## Renvoie [duree de l'acceleration, vitesse atteinte, duree totale].
static func _trip(distance: float) -> Array:
	distance = maxf(distance, 0.0)
	var accel_time := CABIN_SPEED / CABIN_ACCEL
	var accel_dist := 0.5 * CABIN_SPEED * accel_time
	if 2.0 * accel_dist > distance:      # trop court pour atteindre la croisiere
		accel_time = sqrt(distance / CABIN_ACCEL)
		return [accel_time, CABIN_ACCEL * accel_time, 2.0 * accel_time]
	return [accel_time, CABIN_SPEED, 2.0 * accel_time + (distance - 2.0 * accel_dist) / CABIN_SPEED]


static func _trip_distance(trip: Array, distance: float, t: float) -> float:
	var accel_time: float = trip[0]
	var peak: float = trip[1]
	var total: float = trip[2]
	t = clampf(t, 0.0, total)
	if t < accel_time:
		return 0.5 * CABIN_ACCEL * t * t
	if t > total - accel_time:
		var r := total - t
		return distance - 0.5 * CABIN_ACCEL * r * r
	return 0.5 * peak * accel_time + peak * (t - accel_time)


static func _trip_speed(trip: Array, t: float) -> float:
	var total: float = trip[2]
	t = clampf(t, 0.0, total)
	return minf(trip[1], minf(CABIN_ACCEL * t, CABIN_ACCEL * (total - t)))


## Duree d'un aller (de quai a quai, sans les arrets).
static func trip_time(c: Dictionary) -> float:
	return _trip(length(c) - 2.0 * float(c["dock"]))[2]


## Duree d'un cycle complet : deux arrets, un aller et un retour.
static func cycle_time(c: Dictionary) -> float:
	return 2.0 * (CABIN_DWELL + trip_time(c))


## Position de la cabine `cabin` a l'instant `time` (s) de l'horloge du telepherique :
##   pos     centre du dessous de la cabine
##   vel     vitesse
##   yaw     cap, le long de la ligne vers la gare haute
##   s       abscisse de la pince sur le cable
##   docked  a l'arret en gare (on monte et on descend a quai)
##   station gare de l'arret (0 : basse, 1 : haute), si docked
static func cabin_pose(c: Dictionary, cabin: int, time: float) -> Dictionary:
	var pose := {"pos": Vector3.ZERO, "vel": Vector3.ZERO, "yaw": 0.0, "s": 0.0, "docked": false, "station": 0}
	if not exists(c):
		return pose
	var heads: Array = c["heads"]
	var dock: float = c["dock"]
	var total := length(c)
	var run := total - 2.0 * dock
	var trip := _trip(run)
	var trip_total: float = trip[2]
	var phase := fmod(maxf(time, 0.0), 2.0 * (CABIN_DWELL + trip_total))

	# Cabine 0 : basse, montee, haute, descente. La cabine 1 fait l'inverse sur l'autre cable.
	var s := dock
	var speed := 0.0
	if phase < CABIN_DWELL:
		pose["docked"] = true
		pose["station"] = 0
	elif phase < CABIN_DWELL + trip_total:
		var t := phase - CABIN_DWELL
		s = dock + _trip_distance(trip, run, t)
		speed = _trip_speed(trip, t)
	elif phase < 2.0 * CABIN_DWELL + trip_total:
		s = total - dock
		pose["docked"] = true
		pose["station"] = 1
	else:
		var t := phase - 2.0 * CABIN_DWELL - trip_total
		s = total - dock - _trip_distance(trip, run, t)
		speed = -_trip_speed(trip, t)
	if cabin == 1:
		s = total - s
		speed = -speed
		pose["station"] = 1 - int(pose["station"])

	var side := cabin_side(cabin) * float(c["side"])
	var h := 0.05
	var ahead := minf(s + h, total)
	var behind := maxf(s - h, 0.0)
	var tangent := (cable_at(c, ahead, side) - cable_at(c, behind, side)) / (ahead - behind)
	var line: Vector3 = (heads[heads.size() - 1] as Vector3) - (heads[0] as Vector3)
	pose["s"] = s
	pose["pos"] = cable_at(c, s, side) - Vector3(0.0, float(c["hang"]), 0.0)
	pose["vel"] = tangent * speed
	pose["yaw"] = atan2(-line.x, -line.z)
	return pose
