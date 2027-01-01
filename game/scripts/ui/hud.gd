class_name Hud
extends CanvasLayer
## Affichage en jeu : vie, munitions, reticule, scores, fil des eliminations, indicateurs de coups,
## tableau des scores. Tout est dessine dans un seul Control, a partir de l'etat du World.

const FEED_TIME := 6.0
const WEAPON_TAGS := {Defs.W_LMG: "LMG-7", Defs.W_HMG: "HMG-50", Defs.W_SNIPER: "SR-338", Defs.W_ROCKET: "RPG-L", Defs.W_SHOTGUN: "M870",
	Defs.W_SAP9: "SAP-9", Defs.W_KNIFE: "Couteau", Defs.W_GRENADE: "Grenade", Defs.W_JEEP_GUN: "Mitrailleuse", Defs.W_HELI_GUN: "Minigun",
	Defs.W_SAP9SD: "SAP-9 SD"}

var game: Match
var show_perf := false
var show_help := false
var hidden := false                 # un ecran (pause, classes) recouvre le jeu

var _canvas: Control
var _font: Font
var _heavy: Font
var _feed: Array = []               # {parts: [[texte, couleur]...], time}
var _hit_time := -10.0
var _hit_kill := false
var _damage: Array = []             # {dir, time}
var _last_hit := -1
var _last_damage := -1
var _notice := ""
var _notice_time := -10.0
var _now := 0.0
var _modes: HudModes                # modes a objectifs : ligne d'objectif, reperes, boussole, carte
var _banner := ""
var _banner_color := Color.WHITE
var _banner_until := -10.0


func setup(p_game: Match) -> void:
	game = p_game


func _ready() -> void:
	layer = 5
	_font = ThemeDB.fallback_font
	_heavy = UiKit.heavy()
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_hud)
	add_child(_canvas)
	_modes = HudModes.new(self)
	game.world.event_pushed.connect(_on_event)
	show_perf = Dev.args.has("perf")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("perf"):
		show_perf = not show_perf
	elif event.is_action_pressed("help"):
		show_help = not show_help


func _name(id: int) -> Array:
	if id < 0 or id >= Defs.MAX_PLAYERS or not game.world.players[id].active:
		return ["?", UiKit.DIM]
	var p := game.world.players[id]
	var color := Color.WHITE if p.team == Defs.Team.NONE else (UiKit.RED if p.team == Defs.Team.RED else UiKit.BLUE)
	if id == game.local_id:
		color = UiKit.ACCENT
	return [p.name, color]


func notice(text: String) -> void:
	_notice = text
	_notice_time = _now


## Annonce en grand, au tiers haut de l'ecran (objectif rempli, vague, alerte).
func banner(text: String, color := UiKit.ACCENT, duration := 2.5) -> void:
	_banner = text
	_banner_color = color
	_banner_until = _now + duration


## Ligne du fil, a droite.
func feed(text: String, color := Color.WHITE) -> void:
	_feed.append({"parts": [[text, color]], "time": _now})


# Dessin, pour HudModes.
func canvas_size() -> Vector2:
	return _canvas.size


func text(pos: Vector2, line: String, size: int, color: Color, align := HORIZONTAL_ALIGNMENT_LEFT, heavy := false) -> void:
	_text(pos, line, size, color, align, heavy)


func text_width(line: String, size: int) -> float:
	return _font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


func rect(r: Rect2, color: Color) -> void:
	_canvas.draw_rect(r, color)


func frame(r: Rect2, color: Color) -> void:
	_canvas.draw_rect(r, color, false, 1.0)


func line(a: Vector2, b: Vector2, color: Color, width := 1.0) -> void:
	_canvas.draw_line(a, b, color, width)


func arc(center: Vector2, radius: float, from: float, to: float, color: Color, width: float) -> void:
	_canvas.draw_arc(center, radius, from, to, 16, color, width, true)


func texture(tex: Texture2D, r: Rect2) -> void:
	_canvas.draw_texture_rect(tex, r, false)


func _on_event(e: Dictionary) -> void:
	var w := game.world
	match int(e["type"]):
		Defs.EV_KILL:
			var killer := int(e["a"])
			var victim := int(e["b"])
			var parts := []
			var cause := int(e["value"])
			if cause == Defs.KILL_FALL:
				parts = [_name(victim), [" a fait une chute mortelle", UiKit.DIM]]
			elif cause == Defs.KILL_DROWN:
				parts = [_name(victim), [" s'est noyé", UiKit.DIM]]
			elif killer < 0 or killer == victim:
				parts = [_name(victim), [" s'est écrasé" if cause == Defs.KILL_CRASH else " s'est tué", UiKit.DIM]]
			else:
				var how := "  [écrasé]  " if cause == Defs.KILL_VEHICLE else "  [%s%s]  " % [WEAPON_TAGS.get(int(e["weapon"]), "explosion"), " · tête" if e["headshot"] else ""]
				parts = [_name(killer), [how, UiKit.DIM], _name(victim)]
			_feed.append({"parts": parts, "time": _now})
			if killer == game.local_id and victim != game.local_id and killer >= 0:
				_hit_kill = true
				_hit_time = _now
				notice("Éliminé : %s" % w.players[victim].name)
		Defs.EV_JOINED:
			if _now > 2.0 and not w.players[int(e["a"])].is_bot:
				_feed.append({"parts": [_name(int(e["a"])), [" rejoint la partie", UiKit.DIM]], "time": _now})
		Defs.EV_LEFT:
			if not String(e.get("name", "")).is_empty() and _now > 2.0:
				_feed.append({"parts": [[e["name"], Color.WHITE], [" quitte la partie", UiKit.DIM]], "time": _now})
		Defs.EV_VEHICLE_DESTROYED:
			_feed.append({"parts": [[Defs.VEHICLES[int(e["value"])]["name"], Color.WHITE], [" détruit", UiKit.DIM]], "time": _now})
		Defs.EV_RESUPPLY:
			if int(e["a"]) == game.local_id:
				notice("Munitions récupérées")
		Defs.EV_MATCH_STARTED:
			_feed.clear()
			notice("Nouvelle manche")
	_modes.on_event(e)
	while _feed.size() > 6:
		_feed.pop_front()


func _process(dt: float) -> void:
	_now += dt
	var me := game.me()
	if me and me.active:
		if _last_hit >= 0 and me.hit_counter != _last_hit:
			_hit_time = _now
			_hit_kill = false
		_last_hit = me.hit_counter
		if _last_damage >= 0 and me.damage_counter != _last_damage:
			_damage.append({"dir": me.damage_dir, "time": _now})
		_last_damage = me.damage_counter
	while not _damage.is_empty() and _now - float(_damage[0]["time"]) > 1.6:
		_damage.pop_front()
	_canvas.queue_redraw()


# ---------------------------------------------------------------------------
# Dessin
# ---------------------------------------------------------------------------

func _text(pos: Vector2, text: String, size: int, color: Color, align := HORIZONTAL_ALIGNMENT_LEFT, heavy := false, width := -1.0) -> void:
	var font := _heavy if heavy else _font
	var at := pos
	if align == HORIZONTAL_ALIGNMENT_CENTER and width < 0.0:
		at.x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x * 0.5
	elif align == HORIZONTAL_ALIGNMENT_RIGHT and width < 0.0:
		at.x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var a := align if width >= 0.0 else HORIZONTAL_ALIGNMENT_LEFT
	_canvas.draw_string_outline(font, at, text, a, width, size, 5, Color(0, 0, 0, 0.55 * color.a))
	_canvas.draw_string(font, at, text, a, width, size, color)


func _bar(rect: Rect2, fraction: float, color: Color) -> void:
	_canvas.draw_rect(rect, Color(0, 0, 0, 0.45))
	_canvas.draw_rect(Rect2(rect.position, Vector2(rect.size.x * clampf(fraction, 0.0, 1.0), rect.size.y)), color)


func _draw_hud() -> void:
	if hidden:
		return
	var w := game.world
	var me := game.me()
	var s := _canvas.size
	var center := s * 0.5
	# Mission : la touche des scores ouvre la carte tactique.
	if not w.ended and Input.is_action_pressed("scores") and w.mission.active() and me and me.active:
		_modes.draw_map(w, me)
		return
	_modes.draw_markers(w, me)
	_draw_header(w, me, s)
	_modes.draw_panels(w, me, game.local.yaw if game.local else 0.0)
	_draw_feed(s)
	if _now < _banner_until:
		var fade := clampf(_banner_until - _now, 0.0, 1.0)
		_text(Vector2(center.x, s.y * 0.28), _banner, 34, Color(_banner_color.r, _banner_color.g, _banner_color.b, fade), HORIZONTAL_ALIGNMENT_CENTER, true)
	if game.overlay and game.overlay.state == Overlay.SQUAD and me and me.active:
		_modes.draw_squad_header(w, me, game.overlay)
	if me == null or not me.active:
		_text(Vector2(center.x, s.y - 80.0), "Spectateur", 26, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)
	elif me.alive:
		_draw_alive(w, me, s, center)
	else:
		_draw_dead(w, me, center)
	for d: Dictionary in _damage:
		_draw_damage(center, float(d["dir"]), 1.0 - (_now - float(d["time"])) / 1.6)
	if _now - _notice_time < 2.5:
		_text(Vector2(center.x, center.y + 150.0), _notice, 26, Color(1, 1, 1, clampf(2.5 - (_now - _notice_time), 0.0, 1.0)), HORIZONTAL_ALIGNMENT_CENTER)
	if w.ended:
		_draw_end(w, me, s, center)
	if w.ended or Input.is_action_pressed("scores"):
		_draw_scores(w, s)
	if show_help:
		_draw_help(s)
	if show_perf:
		var line := "%d i/s" % Engine.get_frames_per_second()
		if Net.is_host():
			line += " · hôte · instantané %d octets" % Net.snapshot_bytes()
		elif Net.is_client():
			line += " · client · instantanés toutes les %d ms" % roundi(w.snapshot_interval * 1000.0)
		_text(Vector2(16.0, s.y - 14.0), line, 16, UiKit.DIM)


func _draw_header(w: World, me: PlayerState, s: Vector2) -> void:
	var x := s.x * 0.5
	var h := _modes.header(w, me)
	var solo: bool = h["solo"]
	_canvas.draw_rect(Rect2(x - 215.0, 14.0, 430.0, 58.0), Color(0, 0, 0, 0.35))
	# En equipe : le score de l'equipe du joueur est surligne.
	if not solo and me and me.team != Defs.Team.NONE:
		var mine_left := me.team == Defs.Team.RED
		var tint := UiKit.RED if mine_left else UiKit.BLUE
		var bx := x - 215.0 if mine_left else x + 87.0
		_canvas.draw_rect(Rect2(bx, 14.0, 128.0, 58.0), Color(tint.r, tint.g, tint.b, 0.18))
		_canvas.draw_rect(Rect2(bx, 69.0, 128.0, 3.0), tint)
	_text(Vector2(x - 70.0, 58.0), h["left"], 40, UiKit.ACCENT if solo else UiKit.RED, HORIZONTAL_ALIGNMENT_RIGHT, true)
	_text(Vector2(x + 70.0, 58.0), h["right"], 40, Color.WHITE if solo else UiKit.BLUE, HORIZONTAL_ALIGNMENT_LEFT, true)
	_text(Vector2(x - 200.0, 34.0), h["left_tag"], 13, UiKit.ACCENT if solo else UiKit.RED)
	_text(Vector2(x + 200.0, 34.0), h["right_tag"], 13, UiKit.DIM if solo else UiKit.BLUE, HORIZONTAL_ALIGNMENT_RIGHT)
	var clock := UiKit.clock(w.time_remaining) if w.time_remaining >= 0.0 else "∞"
	_text(Vector2(x, 52.0), clock, 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, true)
	# Ligne d'objectif.
	var rail := _modes.rail(w, me)
	if rail != "":
		var width := text_width(rail, 14) + 28.0
		_canvas.draw_rect(Rect2(x - width * 0.5, 77.0, width, 26.0), Color(0, 0, 0, 0.35))
		_text(Vector2(x, 95.0), rail, 14, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_feed(s: Vector2) -> void:
	var y := 132.0
	for entry: Dictionary in _feed:
		var age := _now - float(entry["time"])
		if age > FEED_TIME:
			continue
		var alpha := clampf(FEED_TIME - age, 0.0, 1.0)
		var width := 0.0
		for part: Array in entry["parts"]:
			width += _font.get_string_size(part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 19).x
		var x := s.x - 24.0 - width
		_canvas.draw_rect(Rect2(x - 10.0, y - 21.0, width + 20.0, 28.0), Color(0, 0, 0, 0.3 * alpha))
		for part: Array in entry["parts"]:
			var color: Color = part[1]
			color.a *= alpha
			_text(Vector2(x, y), part[0], 19, color)
			x += _font.get_string_size(part[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 19).x
		y += 32.0


func _draw_alive(w: World, me: PlayerState, s: Vector2, center: Vector2) -> void:
	# Vie
	var health := clampf(me.health / Defs.MAX_HEALTH, 0.0, 1.0)
	var health_color := Color(0.9, 0.25, 0.2) if health < 0.35 else Color(0.92, 0.92, 0.88)
	_bar(Rect2(40.0, s.y - 62.0, 260.0, 12.0), health, health_color)
	_text(Vector2(40.0, s.y - 74.0), "%d" % int(ceil(me.health)), 44, health_color, HORIZONTAL_ALIGNMENT_LEFT, true)
	var cls := me.loadout()
	_text(Vector2(130.0, s.y - 76.0), "%s · gilet %s" % [cls["name"], String(Defs.VEST_NAMES[me.vest()]).to_lower()], 17, UiKit.DIM)
	if me.spawn_protection > 0.0:
		_text(Vector2(40.0, s.y - 130.0), "Protection d'apparition", 17, UiKit.ACCENT)
	if health < 0.5:
		_canvas.draw_rect(Rect2(Vector2.ZERO, s), Color(0.6, 0.0, 0.0, 0.16 * (1.0 - health * 2.0)), true)

	# Arme et munitions
	var weapon := w.equipped_weapon(me)
	var def := Defs.weapon(weapon)
	var right := s.x - 40.0
	var mounted := int(def["category"]) == Defs.CAT_MOUNTED
	var on_own_weapon := not me.in_vehicle() or mounted or bool(w.vehicles[me.vehicle].def()["seats"][me.seat]["own_weapon"])
	if on_own_weapon:
		var magazine := w.vehicles[me.vehicle].gun_magazine if mounted else me.w_mag[me.slot]
		var reserve := -1 if mounted else me.w_res[me.slot]
		var reloading := (w.vehicles[me.vehicle].gun_reload if mounted else me.reload_timer) > 0.0
		var low := magazine <= int(def["magazine"]) / 4
		_text(Vector2(right - 96.0, s.y - 48.0), str(magazine), 58, Color(0.95, 0.35, 0.25) if low else Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, true)
		_text(Vector2(right - 84.0, s.y - 48.0), "/ %s" % ("∞" if reserve < 0 else str(reserve)), 26, UiKit.DIM)
		_text(Vector2(right, s.y - 112.0), def["name"], 20, UiKit.TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
		if reloading:
			_text(Vector2(center.x, center.y + 96.0), "Rechargement…", 20, UiKit.ACCENT, HORIZONTAL_ALIGNMENT_CENTER)
		elif magazine == 0 and reserve == 0:
			_text(Vector2(center.x, center.y + 96.0), "Plus de munitions", 20, Color(0.95, 0.35, 0.25), HORIZONTAL_ALIGNMENT_CENTER)
		elif low and reserve != 0:
			_text(Vector2(center.x, center.y + 96.0), "%s : recharger" % Controls.key("reload"), 18, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)
	if not me.in_vehicle():
		for i in Defs.GRENADES_PER_LIFE:
			_canvas.draw_circle(Vector2(right - 12.0 - i * 26.0, s.y - 26.0), 8.0, Color.WHITE if i < me.grenades else Color(1, 1, 1, 0.18))
		var other := Defs.weapon(me.w_id[1 - me.slot])
		_text(Vector2(right - 100.0, s.y - 20.0), "%s  %d" % [other["name"], me.w_mag[1 - me.slot]], 16, UiKit.DIM, HORIZONTAL_ALIGNMENT_RIGHT)

	# Vehicule
	if me.in_vehicle():
		var v := w.vehicles[me.vehicle]
		var vdef := v.def()
		var role := int(vdef["seats"][me.seat]["role"])
		var seat_name: String = ["Conducteur", "Tireur", "Passager"][role]
		if v.type == Defs.V_HELICOPTER and role == Defs.SEAT_DRIVER:
			seat_name = "Pilote"
		var cabin: bool = vdef.get("cable_car", false)
		if cabin:      # cabine du telepherique : on y tient debout, elle roule seule
			seat_name = "À bord"
		_text(Vector2(40.0, s.y - 196.0), "%s · %s" % [vdef["name"], seat_name], 20, UiKit.TEXT)
		_bar(Rect2(40.0, s.y - 186.0, 260.0, 8.0), v.health / float(vdef["health"]), UiKit.ACCENT)
		if cabin:
			_text(Vector2(40.0, s.y - 156.0), "%s : descendre · %s : s'accroupir sous les vitres" % [Controls.key("use"), Controls.key("crouch")], 15, UiKit.DIM)
		else:
			_text(Vector2(40.0, s.y - 156.0), "%s : descendre · %s : changer de place%s" % [Controls.key("use"), Controls.key("switch_seat"), (" · %s : vue" % Controls.key("next_weapon")) if role == Defs.SEAT_DRIVER else ""], 15, UiKit.DIM)
		if v.type == Defs.V_HELICOPTER:
			_text(Vector2(310.0, s.y - 178.0), "%d m" % roundi(v.pos.y - w.ground_height(v.pos.x, v.pos.z)), 18, UiKit.DIM)
		elif not cabin:
			_text(Vector2(310.0, s.y - 178.0), "%d km/h" % roundi(v.vel.length() * 3.6), 18, UiKit.DIM)
	elif w.usable_vehicle_near(me) >= 0:
		var v := w.vehicles[w.usable_vehicle_near(me)]
		_text(Vector2(center.x, center.y + 124.0), "%s : monter (%s)" % [Controls.key("use"), String(v.def()["name"]).to_lower()], 20, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	var mission_prompt := _modes.prompt(w, me)
	if mission_prompt != "":      # charge ou documents a portee : le temps compte tant qu'on maintient la touche
		_text(Vector2(center.x, center.y + 152.0), mission_prompt, 20, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	if me.on_ladder:
		_text(Vector2(center.x, center.y + 124.0), "Échelle — %s : lâcher" % Controls.key("jump"), 17, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)

	# Reticule : l'ecart des traits suit la dispersion du tir.
	var scoped := weapon == Defs.W_SNIPER and me.aim_progress > 0.9 and (game.local == null or game.local.first_person)
	if scoped:
		_draw_scope(s, center)
	elif on_own_weapon and Game.options["crosshair"]:
		var cam := get_viewport().get_camera_3d()
		var fov := deg_to_rad(cam.fov if cam else 58.0)
		var gap := tan(deg_to_rad(w.current_spread(me) * 0.5)) / tan(fov * 0.5) * s.y * 0.5 + 4.0
		var alpha := 1.0 - me.aim_progress * (0.0 if weapon == Defs.W_SHOTGUN or mounted else 0.75)
		if game.local and not game.local.first_person:
			alpha = 1.0
		var c := Color(1, 1, 1, 0.9 * alpha)
		for dir: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			_canvas.draw_line(center + dir * gap, center + dir * (gap + 11.0), Color(0, 0, 0, 0.5 * alpha), 4.0)
			_canvas.draw_line(center + dir * gap, center + dir * (gap + 11.0), c, 2.0)
		_canvas.draw_circle(center, 1.6, c)
	# Touche : croix en diagonale, rouge pour une elimination.
	var hit_age := _now - _hit_time
	if hit_age < 0.28:
		var hc := (Color(1.0, 0.3, 0.25) if _hit_kill else Color.WHITE)
		hc.a = 1.0 - hit_age / 0.28
		var size := 15.0 if _hit_kill else 11.0
		for dir: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			_canvas.draw_line(center + dir * 6.0, center + dir * (6.0 + size), hc, 2.5)


func _draw_scope(s: Vector2, center: Vector2) -> void:
	var radius := s.y * 0.46
	var black := Color(0, 0, 0, 1)
	_canvas.draw_rect(Rect2(0.0, 0.0, center.x - radius, s.y), black)
	_canvas.draw_rect(Rect2(center.x + radius, 0.0, s.x - center.x - radius, s.y), black)
	# Couronne noire autour de la lunette
	var points := PackedVector2Array()
	for i in 65:
		var a := TAU * i / 64.0
		points.append(center + Vector2(cos(a), sin(a)) * radius)
	for i in 64:
		var a := points[i]
		var b := points[i + 1]
		var edge_y := 0.0 if a.y < center.y else s.y
		_canvas.draw_colored_polygon(PackedVector2Array([a, b, Vector2(b.x, edge_y), Vector2(a.x, edge_y)]), black)
	_canvas.draw_arc(center, radius, 0.0, TAU, 96, Color(0, 0, 0, 1), 6.0, true)
	_canvas.draw_line(Vector2(center.x - radius, center.y), Vector2(center.x - 14.0, center.y), black, 2.0)
	_canvas.draw_line(Vector2(center.x + 14.0, center.y), Vector2(center.x + radius, center.y), black, 2.0)
	_canvas.draw_line(Vector2(center.x, center.y + 14.0), Vector2(center.x, center.y + radius), black, 2.0)
	_canvas.draw_line(Vector2(center.x, center.y - radius), Vector2(center.x, center.y - 14.0), black, 1.0)
	_canvas.draw_circle(center, 1.5, Color(0.9, 0.1, 0.1))


func _draw_damage(center: Vector2, world_yaw: float, alpha: float) -> void:
	# Arc rouge du cote d'ou vient le coup, par rapport a la vue.
	var view_yaw := game.local.yaw if game.local else 0.0
	var rel := wrapf(world_yaw - view_yaw, -PI, PI)      # > 0 : a gauche
	var angle := -PI * 0.5 - rel
	_canvas.draw_arc(center, 130.0, angle - 0.32, angle + 0.32, 14, Color(0.95, 0.15, 0.1, 0.8 * clampf(alpha, 0.0, 1.0)), 9.0, true)


func _draw_dead(w: World, me: PlayerState, center: Vector2) -> void:
	_canvas.draw_rect(Rect2(Vector2.ZERO, _canvas.size), Color(0.1, 0.0, 0.0, 0.25))
	if not me.ready_to_spawn:
		_text(Vector2(center.x, center.y + 210.0), "Choisissez votre classe", 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
		return
	if w.ended:
		return
	if me.deaths > 0:
		var killer := me.last_attacker
		var who := "Vous êtes tombé au combat"
		if killer >= 0 and killer != me.id and w.players[killer].active:
			who = "Éliminé par %s" % w.players[killer].name
		_text(Vector2(center.x, center.y - 40.0), who, 34, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, true)
	if me.respawn_timer > 0.05:
		_text(Vector2(center.x, center.y + 20.0), "Réapparition dans %d s" % int(ceil(me.respawn_timer)), 24, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)
	_text(Vector2(center.x, center.y + 56.0), "%s : changer de classe" % Controls.key("class_menu"), 17, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_end(w: World, me: PlayerState, s: Vector2, center: Vector2) -> void:
	var text := "Égalité"
	var color := Color.WHITE
	var mode := int(w.settings["mode"])
	if mode == Defs.MODE_MISSION and w.mission.active():
		var won := w.winner_team == Defs.MISSION_SQUAD
		text = "Mission accomplie" if won else "Mission échouée"
		color = HudModes.GREEN if won else HudModes.ALERT
	elif mode == Defs.MODE_SURVIVAL:
		var won := w.winner_team == Defs.SURVIVAL_DEFENDERS
		text = "Victoire — toutes les vagues repoussées" if won else "Défaite — position submergée à la vague %d" % w.wave
		color = HudModes.GREEN if won else HudModes.ALERT
	elif Defs.is_team_mode(w.settings["mode"]):
		if w.winner_team != Defs.Team.NONE:
			text = "Victoire des %s" % ("Rouges" if w.winner_team == Defs.Team.RED else "Bleus")
			color = UiKit.RED if w.winner_team == Defs.Team.RED else UiKit.BLUE
			if me and me.active:
				text = ("Victoire" if me.team == w.winner_team else "Défaite") + " — " + text.to_lower()
	elif w.winner_player >= 0 and w.players[w.winner_player].active:
		text = "Vainqueur : %s" % w.players[w.winner_player].name
		color = UiKit.ACCENT
	_canvas.draw_rect(Rect2(0.0, 96.0, s.x, 78.0), Color(0, 0, 0, 0.55))
	_text(Vector2(center.x, 150.0), text, 46, color, HORIZONTAL_ALIGNMENT_CENTER, true)
	if not game.is_client:
		_text(Vector2(center.x, 196.0), "Nouvelle manche dans %d s" % int(ceil(game.restart_in())), 18, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_scores(w: World, s: Vector2) -> void:
	var team_mode := Defs.is_team_mode(w.settings["mode"])
	var teams: Array = [Defs.Team.RED, Defs.Team.BLUE] if team_mode else [Defs.Team.NONE]
	var width := 520.0
	var total := width * teams.size() + 24.0 * (teams.size() - 1)
	var x0 := (s.x - total) * 0.5
	var y0 := 230.0
	for t in teams.size():
		var team: int = teams[t]
		var rows: Array[PlayerState] = []
		for p in w.players:
			if p.active and p.team == team:
				rows.append(p)
		rows.sort_custom(func(a: PlayerState, b: PlayerState) -> bool: return a.score > b.score or (a.score == b.score and a.id < b.id))
		var x := x0 + t * (width + 24.0)
		var height := 58.0 + rows.size() * 28.0 + 12.0
		_canvas.draw_rect(Rect2(x, y0, width, height), Color(0.02, 0.03, 0.04, 0.82))
		var color := Color.WHITE if team == Defs.Team.NONE else (UiKit.RED if team == Defs.Team.RED else UiKit.BLUE)
		var head := "Chacun pour soi" if team == Defs.Team.NONE else ("Rouges — %d" % w.team_scores[team] if team == Defs.Team.RED else "Bleus — %d" % w.team_scores[team])
		_text(Vector2(x + 18.0, y0 + 30.0), head, 24, color, HORIZONTAL_ALIGNMENT_LEFT, true)
		for column: Array in [["Élim.", 330.0], ["Morts", 400.0], ["Score", 490.0]]:
			_text(Vector2(x + float(column[1]), y0 + 30.0), column[0], 14, UiKit.DIM, HORIZONTAL_ALIGNMENT_RIGHT)
		var y := y0 + 64.0
		for p in rows:
			var mine := p.id == game.local_id
			if mine:
				_canvas.draw_rect(Rect2(x + 6.0, y - 20.0, width - 12.0, 26.0), Color(1, 1, 1, 0.08))
			var name_color := UiKit.ACCENT if mine else (UiKit.TEXT if p.alive else UiKit.DIM)
			_text(Vector2(x + 18.0, y), p.name + ("  (bot)" if p.is_bot else ""), 18, name_color)
			_text(Vector2(x + 330.0, y), str(p.kills), 18, UiKit.TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
			_text(Vector2(x + 400.0, y), str(p.deaths), 18, UiKit.TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
			_text(Vector2(x + 490.0, y), str(p.score), 18, UiKit.TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
			y += 28.0


func _draw_help(s: Vector2) -> void:
	var rows: Array = Controls.help_rows()
	var height := rows.size() * 26.0 + 30.0
	var rect := Rect2(40.0, 110.0, 760.0, height)
	_canvas.draw_rect(rect, Color(0.02, 0.03, 0.04, 0.85))
	var y := rect.position.y + 32.0
	for row: Array in rows:
		_text(Vector2(rect.position.x + 18.0, y), row[0], 17, UiKit.TEXT)
		_text(Vector2(rect.position.x + 300.0, y), row[1], 17, UiKit.DIM)
		y += 26.0
