class_name Snapshot
extends RefCounted
## Instantane de l'etat du monde, envoye 30 fois par seconde par l'hote a chaque client.
## Format binaire compact ; ce qui change rarement (noms, equipes, classes) voyage a part, dans
## la liste des joueurs (Net.s_roster). Positions et vitesses au centimetre, sur 16 bits.
## Un paquet non fiable doit tenir dans 1392 octets : au-dela de 14 joueurs, l'instantane part en
## deux paquets (le monde et la moitie des joueurs, puis l'autre moitie).

const ANGLE := 32767.0 / PI
const SPLIT_ABOVE := 14


static func _put_vec(b: StreamPeerBuffer, v: Vector3) -> void:
	b.put_16(clampi(roundi(v.x * 100.0), -32768, 32767))
	b.put_16(clampi(roundi(v.y * 100.0), -32768, 32767))
	b.put_16(clampi(roundi(v.z * 100.0), -32768, 32767))


static func _get_vec(b: StreamPeerBuffer) -> Vector3:
	var x := b.get_16()
	var y := b.get_16()
	var z := b.get_16()
	return Vector3(x, y, z) * 0.01


static func _put_angle(b: StreamPeerBuffer, a: float) -> void:
	b.put_16(int(round(wrapf(a, -PI, PI) * ANGLE)))


static func _get_angle(b: StreamPeerBuffer) -> float:
	return b.get_16() / ANGLE


static func _timer(t: float, scale: float) -> int:
	return clampi(int(ceil(t * scale)), 0, 255)


## Les paquets d'un instantane (un ou deux).
static func encode(w: World) -> Array[PackedByteArray]:
	var mask := 0
	var ids: Array[int] = []
	for p in w.players:
		if p.active:
			mask |= 1 << p.id
			ids.append(p.id)
	var first := ids.size() if ids.size() <= SPLIT_ABOVE else ids.size() / 2
	var parts: Array[PackedByteArray] = [_encode_part(w, 0, mask, ids.slice(0, first))]
	if first < ids.size():
		parts.append(_encode_part(w, 1, mask, ids.slice(first)))
	return parts


static func _encode_part(w: World, part: int, mask: int, ids: Array[int]) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u32(w.tick)
	b.put_u8(part)
	b.put_u32(mask)
	var included := 0
	for id in ids:
		included |= 1 << id
	b.put_u32(included)
	for id in ids:
		var p := w.players[id]
		b.put_u16(p.serial & 0xFFFF)
		var flags := (1 if p.alive else 0) | (2 if p.on_ground else 0) | (4 if p.crouching else 0) | (8 if p.aiming else 0) \
			| (16 if p.sprinting else 0) | (32 if p.on_ladder else 0) | (64 if p.ready_to_spawn else 0) | (128 if p.night_vision else 0)
		b.put_u8(flags)
		_put_vec(b, p.pos)
		_put_vec(b, p.vel)
		_put_angle(b, p.yaw)
		_put_angle(b, p.pitch)
		b.put_u8(clampi(int(ceil(p.health)), 0, 255))
		b.put_u8(p.class_index | (p.slot << 4))
		b.put_u8(p.w_id[0])
		b.put_u16(p.w_mag[0])
		b.put_16(p.w_res[0])
		b.put_u8(p.w_id[1])
		b.put_u8(p.w_mag[1])
		b.put_16(p.w_res[1])
		b.put_u8(p.grenades)
		b.put_u8(p.shot_counter)
		b.put_u8(p.melee_counter)
		b.put_u8(p.hit_counter)
		b.put_u8(p.damage_counter)
		_put_angle(b, p.damage_dir)
		b.put_8(p.vehicle)
		b.put_u8(p.seat)
		b.put_u16(p.kills)
		b.put_u16(p.deaths)
		b.put_16(clampi(p.score / 10, -32768, 32767))
		b.put_u8(_timer(p.respawn_timer, 10.0))
		b.put_u8(_timer(p.reload_timer, 20.0))
		b.put_u8(_timer(p.equip_timer, 50.0))
		b.put_u8(_timer(p.spawn_protection, 20.0))
		b.put_u8(_timer(p.aim_progress, 255.0))
		b.put_u8(_timer(p.bloom, 20.0))
		b.put_u8(_timer(p.crate_cooldown, 10.0))
	if part != 0:
		return b.data_array
	b.put_float(w.time_remaining)
	b.put_u8((1 if w.ended else 0))
	b.put_u8(w.winner_team)
	b.put_8(w.winner_player)
	b.put_u16(w.team_scores[1])
	b.put_u16(w.team_scores[2])
	var vmask := 0
	for i in Defs.MAX_VEHICLES:
		if w.vehicles[i].active:
			vmask |= 1 << i
	b.put_u16(vmask)
	for v in w.vehicles:
		if not v.active:
			continue
		b.put_u8(v.type | (v.team << 4))
		_put_vec(b, v.pos)
		_put_vec(b, v.vel)
		_put_angle(b, v.yaw)
		_put_angle(b, v.tilt_pitch)
		_put_angle(b, v.tilt_roll)
		b.put_u16(clampi(int(ceil(v.health)), 0, 65535))
		b.put_u8(_timer(v.rotor, 255.0))
		b.put_8(int(round(v.steer * 127.0)))
		for s in Defs.MAX_SEATS:
			b.put_8(v.occupants[s])
		b.put_u16(v.gun_magazine)
		b.put_u8(_timer(v.gun_reload, 20.0))
		b.put_u8(_timer(v.gun_bloom, 20.0))
	var count := 0
	for pr in w.projectiles:
		if pr["active"]:
			count += 1
	b.put_u8(count)
	for pr in w.projectiles:
		if pr["active"]:
			b.put_u8(pr["type"])
			b.put_8(pr["owner"])
			_put_vec(b, pr["pos"])
			_put_vec(b, pr["vel"])
	count = 0
	for a in w.ammo_packs:
		if a["active"]:
			count += 1
	b.put_u8(count)
	for a in w.ammo_packs:
		if a["active"]:
			_put_vec(b, a["pos"])
	return b.data_array


## Applique un instantane a la replique d'un client. Les positions affichees sont lissees entre
## les deux derniers instantanes (voir World.update_view).
static func decode(w: World, bytes: PackedByteArray, now: float) -> void:
	var b := StreamPeerBuffer.new()
	b.data_array = bytes
	var tick := b.get_u32()
	var part := b.get_u8()
	var last := w.tick if part == 0 else w.snapshot_tick_extra
	if tick <= last and last - tick < 100000:
		return      # paquet en retard : deja depasse
	if part == 0:
		w.tick = tick
		w.snapshot_interval = clampf(now - w.snapshot_time, 1.0 / 60.0, 0.1) if w.snapshot_time > 0.0 else 1.0 / 30.0
		w.snapshot_time = now
	else:
		w.snapshot_tick_extra = tick
	var mask := b.get_u32()
	var included := b.get_u32()
	for p in w.players:
		var active := (mask & (1 << p.id)) != 0
		if not active:
			if p.active:
				p.reset(p.id)
			continue
		if (included & (1 << p.id)) == 0:
			continue      # ce joueur voyage dans l'autre paquet
		var serial := b.get_u16()
		var fresh := not p.active or (p.serial & 0xFFFF) != serial
		if fresh:
			# Nouveau venu : ses nom, equipe et classes arrivent par la liste des joueurs.
			var roster: Dictionary = w.roster.get(p.id, {})
			p.reset(p.id)
			p.active = true
			p.serial = serial
			w.apply_roster_entry(p, roster)
		var flags := b.get_u8()
		var was_alive := p.alive
		p.alive = (flags & 1) != 0
		p.on_ground = (flags & 2) != 0
		p.crouching = (flags & 4) != 0
		p.aiming = (flags & 8) != 0
		p.sprinting = (flags & 16) != 0
		p.on_ladder = (flags & 32) != 0
		p.ready_to_spawn = (flags & 64) != 0
		p.night_vision = (flags & 128) != 0
		var pos := _get_vec(b)
		p.vel = _get_vec(b)
		p.yaw = _get_angle(b)
		p.pitch = _get_angle(b)
		p.health = b.get_u8()
		var packed := b.get_u8()
		p.class_index = packed & 0xF
		p.slot = packed >> 4
		p.w_id[0] = b.get_u8()
		p.w_mag[0] = b.get_u16()
		p.w_res[0] = b.get_16()
		p.w_id[1] = b.get_u8()
		p.w_mag[1] = b.get_u8()
		p.w_res[1] = b.get_16()
		p.grenades = b.get_u8()
		p.shot_counter = b.get_u8()
		p.melee_counter = b.get_u8()
		p.hit_counter = b.get_u8()
		p.damage_counter = b.get_u8()
		p.damage_dir = _get_angle(b)
		var vehicle := b.get_8()
		p.seat = b.get_u8()
		p.kills = b.get_u16()
		p.deaths = b.get_u16()
		p.score = b.get_16() * 10
		p.respawn_timer = b.get_u8() / 10.0
		p.reload_timer = b.get_u8() / 20.0
		p.equip_timer = b.get_u8() / 50.0
		p.spawn_protection = b.get_u8() / 20.0
		p.aim_progress = b.get_u8() / 255.0
		p.bloom = b.get_u8() / 20.0
		p.crate_cooldown = b.get_u8() / 10.0
		# Apparition, montee ou descente de vehicule : pas de glissade entre deux positions sans rapport.
		var teleported := fresh or (p.alive and not was_alive) or vehicle != p.vehicle or pos.distance_squared_to(p.pos) > 64.0
		p.vehicle = vehicle
		p.prev_pos = pos if teleported else p.view_pos
		p.pos = pos
		if teleported:
			p.view_pos = pos
	if part != 0:
		return
	w.time_remaining = b.get_float()
	w.ended = b.get_u8() != 0
	w.winner_team = b.get_u8()
	w.winner_player = b.get_8()
	w.team_scores[1] = b.get_u16()
	w.team_scores[2] = b.get_u16()
	var vmask := b.get_u16()
	for i in Defs.MAX_VEHICLES:
		var v := w.vehicles[i]
		if (vmask & (1 << i)) == 0:
			v.active = false
			continue
		var fresh := not v.active
		v.active = true
		var packed := b.get_u8()
		v.type = packed & 0xF
		v.team = packed >> 4
		var pos := _get_vec(b)
		v.vel = _get_vec(b)
		var yaw := _get_angle(b)
		v.tilt_pitch = _get_angle(b)
		v.tilt_roll = _get_angle(b)
		v.health = b.get_u16()
		v.rotor = b.get_u8() / 255.0
		v.steer = b.get_8() / 127.0
		for s in Defs.MAX_SEATS:
			v.occupants[s] = b.get_8()
		v.gun_magazine = b.get_u16()
		v.gun_reload = b.get_u8() / 20.0
		v.gun_bloom = b.get_u8() / 20.0
		fresh = fresh or pos.distance_squared_to(v.pos) > 400.0
		v.prev_pos = pos if fresh else v.view_pos
		v.prev_yaw = yaw if fresh else v.view_yaw
		v.pos = pos
		v.yaw = yaw
		if fresh:
			v.view_pos = pos
			v.view_yaw = yaw
	var count := b.get_u8()
	for i in Defs.MAX_PROJECTILES:
		var pr := w.projectiles[i]
		pr["active"] = i < count
		if i < count:
			pr["type"] = b.get_u8()
			pr["owner"] = b.get_8()
			pr["pos"] = _get_vec(b)
			pr["vel"] = _get_vec(b)
	count = b.get_u8()
	for i in Defs.MAX_AMMO_PACKS:
		var a := w.ammo_packs[i]
		a["active"] = i < count
		if i < count:
			a["pos"] = _get_vec(b)
