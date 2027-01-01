class_name HudModes
extends RefCounted
## Partie du HUD propre aux modes a objectifs : capture du drapeau, assaut, survie, missions.
## Ligne d'objectif sous les scores, reperes dans le monde avec leur distance, boussole, encart
## d'ombre et soupcon des gardes (raid de nuit), ordre de l'escouade, carte tactique, annonces.
## (Port de Hud::drawTopBar, drawMarkers, drawCompass, drawStealth, drawSquad, drawMissionMap.)

const YELLOW := Color(0.90, 0.78, 0.24)
const GREEN := Color(0.47, 0.86, 0.47)
const ALERT := Color(0.90, 0.35, 0.27)
const GREY := Color(0.67, 0.70, 0.71)
const SQUAD_BLUE := Color(0.5, 0.71, 0.82)
const PANEL := Color(0.03, 0.075, 0.1, 0.78)
const COMPASS_Y := 112.0
const COMPASS_SPAN := 140.0      # degres visibles

var hud: Hud
var _map_texture: ImageTexture
var _map_of := ""


func _init(p_hud: Hud) -> void:
	hud = p_hud


func _world() -> World:
	return hud.game.world


func _name(id: int) -> String:
	var w := _world()
	if id < 0 or id >= Defs.MAX_PLAYERS:
		return "?"
	return w.players[id].name if w.players[id].name != "" else "Joueur %d" % id


func _team_name(team: int) -> String:
	return "rouge" if team == Defs.Team.RED else "bleu"


func _team_color(team: int) -> Color:
	return UiKit.RED if team == Defs.Team.RED else UiKit.BLUE


# --- Annonces ---------------------------------------------------------------------------

func on_event(e: Dictionary) -> void:
	var w := _world()
	var ms := w.mission
	var harbor := ms.scenario == MissionState.SCENARIO_HARBOR
	var summit := ms.scenario == MissionState.SCENARIO_SUMMIT
	var a := int(e.get("a", -1))
	var b := int(e.get("b", -1))
	var value := int(e.get("value", 0))
	var team := int(e.get("team", 0))
	match int(e["type"]):
		Defs.EV_FLAG_TAKEN:
			hud.feed("%s a pris le drapeau %s" % [_name(a), _team_name(team)], _team_color(team))
		Defs.EV_FLAG_DROPPED:
			hud.feed("Drapeau %s lâché" % _team_name(team), _team_color(team))
		Defs.EV_FLAG_RETURNED:
			hud.feed("Drapeau %s ramené à la base" % _team_name(team), _team_color(team))
		Defs.EV_FLAG_CAPTURED:
			hud.banner("DRAPEAU CAPTURÉ PAR %s" % _name(a).to_upper(), _team_color(Defs.Team.BLUE if team == Defs.Team.RED else Defs.Team.RED))
		Defs.EV_CHECKPOINT_CAPTURED:
			hud.banner("POINT %d PRIS PAR LES ATTAQUANTS" % (value + 1), _team_color(team))
		Defs.EV_WAVE_STARTED:
			hud.banner("VAGUE %d" % value, ALERT)
		Defs.EV_WAVE_CLEARED:
			hud.banner("VAGUE %d REPOUSSÉE" % value, GREEN)
		Defs.EV_OBJECTIVE_ACTIVATED:
			if value < MissionState.OBJECTIVE_COUNT:
				hud.banner("NOUVEL OBJECTIF : %s" % ms.objective_name(value).to_upper(), YELLOW, 3.5)
		Defs.EV_OBJECTIVE_COMPLETED:
			if value < MissionState.OBJECTIVE_COUNT:
				hud.banner("OBJECTIF REMPLI : %s" % ms.objective_name(value).to_upper(), GREEN, 3.5)
				if value == 0:
					hud.feed("Courant coupé : le port est dans le noir, les renforts seront moins nombreux" if harbor
						else ("Relais saboté : la station appellera moins de renforts" if summit
						else "Relais détruit : les renforts ennemis sont coupés"), GREEN)
				if ms.is_raid() and value == MissionState.CARGO:
					hud.feed(_name(a) + (" a trouvé les codes" if summit else " a trouvé les armes"), SQUAD_BLUE)
		Defs.EV_INTEL_TAKEN:
			hud.feed(_name(a) + (" a pris le manifeste" if harbor else (" a pris le disque des codes" if summit else " a pris les documents")), SQUAD_BLUE)
		Defs.EV_INTEL_DROPPED:
			hud.feed("Manifeste tombé au sol : récupérez-le" if harbor else ("Disque tombé au sol : récupérez-le" if summit
				else "Documents tombés au sol : récupérez-les"), YELLOW)
		Defs.EV_CHARGE_PLANTED:
			hud.feed("%s a posé une charge (%d/%d)" % [_name(a), b, 2 if ms.is_raid() else _target_total(MissionState.DEPOT)], SQUAD_BLUE)
		Defs.EV_CARGO_EMPTY:
			hud.feed(_name(a) + (" : terminal sans les codes" if summit else " : conteneur vide"), GREY)
		Defs.EV_SQUAD_ORDER:
			var orders := ["suivez-moi", "tenez la position", "allez là", "objectif", "éliminez la cible"]
			hud.feed("Escouade : " + (orders[b] if b >= 0 and b < 5 else ("ne tirez pas" if value else "tir libre")), SQUAD_BLUE)
		Defs.EV_SQUAD_TARGET_DOWN:
			hud.feed("Escouade : cible éliminée", SQUAD_BLUE)
		Defs.EV_ALARM:
			hud.banner("ALERTE : LA STATION EST EN ÉTAT D'ALERTE" if summit else "ALERTE : LE PORT EST EN ÉTAT D'ALERTE", ALERT, 3.5)
			hud.feed("La réserve sort (%d hommes)" % value, ALERT)
		Defs.EV_CONVOY_LOST:
			hud.banner("CONVOI DÉTRUIT : UN AUTRE REPART DU PONT", ALERT, 3.5)
		Defs.EV_REINFORCEMENTS:
			hud.banner(("CONTRE-ATTAQUE ENNEMIE : %d HOMMES" % value) if b == 0 else ("EXTRACTION : VAGUE %d" % b), ALERT)


# --- Barre du haut ------------------------------------------------------------------------

## Les deux nombres de la barre du haut et leurs etiquettes, selon le mode.
func header(w: World, me: PlayerState) -> Dictionary:
	var mode := int(w.settings["mode"])
	if mode == Defs.MODE_FFA:
		var best := 0
		for p in w.players:
			if p.active:
				best = maxi(best, p.kills)
		return {"left": str(me.kills if me else 0), "right": str(best), "left_tag": "VOUS", "right_tag": "EN TÊTE", "solo": true}
	if mode == Defs.MODE_SURVIVAL:
		return {"left": str(w.wave), "right": str(w.enemies_remaining), "left_tag": "VAGUE", "right_tag": "ENNEMIS", "solo": true}
	if mode == Defs.MODE_MISSION and w.mission.active():
		var done := 0
		for i in range(1, MissionState.OBJECTIVE_COUNT):
			if w.mission.status(i) == MissionState.DONE:
				done += 1
		var enemies := 0
		for p in w.players:
			if p.active and p.alive and p.team == Defs.MISSION_ENEMY:
				enemies += 1
		return {"left": "%d/%d" % [done, MissionState.OBJECTIVE_COUNT - 1], "right": str(enemies), "left_tag": "OBJECTIFS", "right_tag": "ENNEMIS",
			"solo": true}
	return {"left": str(w.team_scores[Defs.Team.RED]), "right": str(w.team_scores[Defs.Team.BLUE]), "left_tag": "ROUGES", "right_tag": "BLEUS",
		"solo": false}


## Ligne d'objectif, sous la barre du haut.
func rail(w: World, me: PlayerState) -> String:
	var mode := int(w.settings["mode"])
	var limit := int(w.settings["score_limit"])
	var team := me.team if me else Defs.Team.NONE
	match mode:
		Defs.MODE_FFA:
			return "CHACUN POUR SOI" + ("  /  OBJECTIF %d" % limit if limit > 0 else "")
		Defs.MODE_TDM:
			return "MATCH À MORT  /  ÉQUIPE %s" % ("ROUGE" if team == Defs.Team.RED else "BLEUE") + ("  /  OBJECTIF %d" % limit if limit > 0 else "")
		Defs.MODE_CTF:
			return "ROUGE : %s  /  BLEU : %s" % [_flag_state(w, Defs.Team.RED), _flag_state(w, Defs.Team.BLUE)] \
				+ ("  /  %d CAPTURES" % limit if limit > 0 else "")
		Defs.MODE_ASSAULT:
			var count := w.checkpoints.size()
			var line := "%s  /  POINT %d/%d" % ["ATTAQUE" if team == Defs.ASSAULT_ATTACKERS else "DÉFENSE", mini(w.active_checkpoint + 1, count), count]
			if w.active_checkpoint < count:
				var hold := maxf(1.0, float(w.settings.get("assault_hold", 10)))
				line += "  /  %d %%" % int(clampf(float(w.checkpoints[w.active_checkpoint]["progress"]) / hold, 0.0, 1.0) * 100.0)
			return line
		Defs.MODE_SURVIVAL:
			if w.intermission > 0.0:
				return "PROCHAINE VAGUE DANS %d S" % int(ceil(w.intermission))
			return "SURVIVRE  /  VAGUE %d/%d" % [w.wave, int(w.settings.get("survival_waves", 8))]
		Defs.MODE_MISSION:
			if w.mission.active():
				return _raid_line(w) if w.mission.is_raid() else _valley_line(w)
	return ""


func _flag_state(w: World, team: int) -> String:
	var f: Dictionary = w.flags[team]
	if f.is_empty():
		return "—"
	return "EN MOUVEMENT" if int(f["carrier"]) >= 0 else ("À LA BASE" if f["at_home"] else "AU SOL")


func _percent(progress: float) -> String:
	return "%d %%" % int(clampf(progress, 0.0, 1.0) * 100.0)


func _seconds(s: float) -> String:
	return "%d S" % int(ceil(s))


func _target_total(objective: int) -> int:
	var n := 0
	for t: Dictionary in _world().mission.targets:
		if int(t["objective"]) == objective:
			n += 1
	return n


func _target_done(objective: int) -> int:
	var n := 0
	for t: Dictionary in _world().mission.targets:
		if int(t["objective"]) == objective and t["done"]:
			n += 1
	return n


func _raid_line(w: World) -> String:
	var ms := w.mission
	var cur := ms.current()
	var summit := ms.scenario == MissionState.SCENARIO_SUMMIT
	var progress := 1.0 if cur == MissionState.OBJECTIVE_COUNT else float(ms.objectives[cur]["progress"])
	var line := "MISSION ACCOMPLIE"
	match cur:
		MissionState.LOOKOUT:
			line = "TIREUR  /  ABATTRE LE TIREUR DE LA TOUR RADAR" if summit else "GUETTEUR  /  ABATTRE LE TIREUR DE LA GRUE"
		MissionState.CARGO:
			line = ("TERMINAUX  /  FOUILLÉS %d/%d" if summit else "CARGAISON  /  CONTENEURS INSPECTÉS %d/%d") \
				% [_target_done(MissionState.CARGO), _target_total(MissionState.CARGO)]
		MissionState.SABOTAGE:
			if ms.detonation > 0.0:
				line = "SABOTAGE  /  DÉTONATION DANS %s : %s" % [_seconds(ms.detonation), "S'ÉLOIGNER" if summit else "QUITTER LA CALE"]
			else:
				line = "SABOTAGE  /  CHARGES %d/2" % _target_done(MissionState.SABOTAGE)
		MissionState.MANIFEST:
			if ms.intel == MissionState.INTEL_CARRIED:
				line = ("CODES  /  DESCENDRE LE DISQUE AU REFUGE  /  " if summit else "MANIFESTE  /  LE DESCENDRE SUR LE QUAI  /  ") + _percent(progress)
			elif ms.intel == MissionState.INTEL_DROPPED:
				line = "CODES  /  DISQUE AU SOL : LE REPRENDRE" if summit else "MANIFESTE  /  AU SOL : LE REPRENDRE"
			else:
				line = "CODES  /  PRENDRE LE DISQUE EN SALLE DE CONTRÔLE" if summit else "MANIFESTE  /  LE PRENDRE DANS LE CHÂTEAU"
		MissionState.RAID_EXTRACTION:
			if ms.wave == 0:
				line = "EXTRACTION  /  TENIR LA TERRASSE DU CHALET" if summit else "EXTRACTION  /  TENIR LE BOUT EST DU QUAI"
			else:
				line = ("EXTRACTION  /  HÉLICOPTÈRE " if summit else "EXTRACTION  /  VEDETTE ") + _percent(progress)
				if ms.wave < ms.wave_count and ms.wave_timer > 0.0:
					line += "  /  VAGUE SUIVANTE DANS " + _seconds(ms.wave_timer)
	if cur != MissionState.OBJECTIVE_COUNT:
		line += "  /  ALERTE" if ms.alarm else "  /  DISCRÉTION"
	if ms.status(MissionState.POWER) == MissionState.ACTIVE:
		line += "  /  FACULTATIF : RELAIS" if summit else "  /  FACULTATIF : COURANT"
	return line


func _valley_line(w: World) -> String:
	var ms := w.mission
	var cur := ms.current()
	var progress := 1.0 if cur == MissionState.OBJECTIVE_COUNT else float(ms.objectives[cur]["progress"])
	var line := "MISSION ACCOMPLIE"
	match cur:
		MissionState.INTEL:
			if ms.intel == MissionState.INTEL_CARRIED:
				line = "RENSEIGNEMENTS  /  RAPPORTER LES DOCUMENTS AU RALLIEMENT  /  " + _percent(progress)
			elif ms.intel == MissionState.INTEL_DROPPED:
				line = "RENSEIGNEMENTS  /  DOCUMENTS AU SOL : LES REPRENDRE"
			else:
				line = "RENSEIGNEMENTS  /  PRENDRE LES DOCUMENTS À CORRE"
		MissionState.BRIDGE:
			line = "PONT DE CORRE  /  TENIR LA TÊTE DE PONT  /  " + _percent(progress)
		MissionState.CONVOY:
			if ms.convoy >= 0 and not w.vehicles[ms.convoy].active:
				line = "CONVOI DU GÉNIE  /  DÉTRUIT : UN AUTRE ARRIVE"
			else:
				line = "CONVOI DU GÉNIE  /  ESCORTER JUSQU'AU DÉPÔT  /  " + _percent(progress)
		MissionState.DEPOT:
			if ms.detonation > 0.0:
				line = "DÉPÔT  /  DÉTONATION DANS %s : À L'ABRI" % _seconds(ms.detonation)
			else:
				line = "DÉPÔT DE CARBURANT  /  CHARGES %d/%d" % [_target_done(MissionState.DEPOT), _target_total(MissionState.DEPOT)]
		MissionState.EXTRACTION:
			if ms.wave == 0:
				line = "EXTRACTION  /  REJOINDRE LA ZONE DE L'AÉRODROME"
			elif ms.wave_timer > 0.0:
				line = "EXTRACTION  /  VAGUE SUIVANTE DANS " + _seconds(ms.wave_timer)
			else:
				line = "EXTRACTION  /  VAGUE %d/%d" % [ms.wave, ms.wave_count]
	if ms.status(MissionState.RELAY) == MissionState.ACTIVE:
		line += "  /  FACULTATIF : RELAIS"
	return line


## Action sur une cible de mission (invite « Maintenir [Utiliser] : ... »).
func target_verb(objective: int) -> String:
	var ms := _world().mission
	if ms.scenario == MissionState.SCENARIO_SUMMIT:
		match objective:
			MissionState.POWER: return "saboter le relais"
			MissionState.CARGO: return "fouiller le terminal"
			MissionState.MANIFEST: return "prendre le disque"
		return "poser la charge"
	if ms.scenario == MissionState.SCENARIO_HARBOR:
		match objective:
			MissionState.POWER: return "couper le courant"
			MissionState.CARGO: return "inspecter le conteneur"
			MissionState.MANIFEST: return "prendre le manifeste"
		return "poser la charge"
	return "prendre les documents" if objective == MissionState.INTEL else "poser la charge"


## Invite d'interaction avec une cible de mission a portee de main (vide : aucune).
func prompt(w: World, me: PlayerState) -> String:
	if not w.mission.active() or me.in_vehicle():
		return ""
	var target := w.mission_target_near(me)
	if target < 0:
		return ""
	var t: Dictionary = w.mission.targets[target]
	return "Maintenir %s : %s  %d %%" % [Controls.key("use"), target_verb(int(t["objective"])), int(float(t["progress"]) * 100.0)]


# --- Reperes dans le monde ---------------------------------------------------------------

func _project(pos: Vector3) -> Variant:
	var cam := hud.get_viewport().get_camera_3d()
	if cam == null or cam.is_position_behind(pos):
		return null
	return cam.unproject_position(pos)


func _marker(me: PlayerState, pos: Vector3, label: String, color: Color) -> void:
	var at: Variant = _project(pos)
	if at == null:
		return
	var s := hud.canvas_size()
	var p := Vector2(clampf(at.x, 40.0, s.x - 40.0), clampf(at.y, 168.0, s.y - 150.0))
	hud.text(p, "%s  %d m" % [label, int(me.pos.distance_to(pos))], 16, color, HORIZONTAL_ALIGNMENT_CENTER)


func draw_markers(w: World, me: PlayerState) -> void:
	if me == null or not me.active:
		return
	var mode := int(w.settings["mode"])
	var ms := w.mission
	# Escouade : point de « Allez la », cible de « Eliminez ».
	if ms.active() and ms.leader >= 0 and me.team == Defs.MISSION_SQUAD:
		if ms.order == MissionState.ORDER_MOVE:
			_marker(me, ms.order_pos + Vector3(0, 1.6, 0), "POSITION", Color(0.59, 0.78, 0.9, 0.9))
		if ms.order == MissionState.ORDER_ELIMINATE and ms.order_target >= 0 and w.players[ms.order_target].alive:
			_marker(me, w.players[ms.order_target].view_pos + Vector3(0, 2.3, 0), "CIBLE", ALERT)
	if mode == Defs.MODE_CTF:
		for team: int in [Defs.Team.RED, Defs.Team.BLUE]:
			var f: Dictionary = w.flags[team]
			if f.is_empty():
				continue
			var pos: Vector3 = f["pos"]
			var carrier := int(f["carrier"])
			if carrier >= 0 and w.players[carrier].active:
				pos = w.players[carrier].view_pos
			_marker(me, pos + Vector3(0, 3.0, 0), "DÉFENDRE" if team == me.team else "DRAPEAU", _team_color(team))
	elif mode == Defs.MODE_ASSAULT:
		if w.active_checkpoint < w.checkpoints.size():
			var cp: Dictionary = w.checkpoints[w.active_checkpoint]
			_marker(me, cp["pos"] + Vector3(0, 4.0, 0), "PRENDRE" if me.team == Defs.ASSAULT_ATTACKERS else "DÉFENDRE", YELLOW)
	elif ms.active() and ms.is_raid():
		var L := w.map.mission
		var summit := ms.scenario == MissionState.SCENARIO_SUMMIT
		if ms.status(MissionState.POWER) == MissionState.ACTIVE:
			_marker(me, L["power_target"] + Vector3(0, 2.5, 0), "RELAIS (FACULTATIF)" if summit else "COURANT (FACULTATIF)", GREY)
		match ms.current():
			MissionState.LOOKOUT:
				_marker(me, L["lookout"] + Vector3(0, 2.2, 0), "TIREUR" if summit else "GUETTEUR", YELLOW)
			MissionState.CARGO:
				_target_markers(me, MissionState.CARGO, "TERMINAL" if summit else "CONTENEUR", "VIDE", "TERMINAUX" if summit else "CONTENEURS")
			MissionState.SABOTAGE:
				_target_markers(me, MissionState.SABOTAGE, "CHARGE", "CHARGE POSÉE", "CHARGES")
			MissionState.MANIFEST:
				var what := "CODES" if summit else "MANIFESTE"
				if ms.intel == MissionState.INTEL_CARRIED:
					_marker(me, L["intel_drop"] + Vector3(0, 3.0, 0), "REFUGE" if summit else "QUAI", YELLOW)
					if ms.intel_carrier >= 0 and ms.intel_carrier != me.id:
						_marker(me, w.players[ms.intel_carrier].view_pos + Vector3(0, 2.4, 0), what, SQUAD_BLUE)
				else:
					_marker(me, ms.intel_pos + Vector3(0, 1.2, 0), what, YELLOW)
			MissionState.RAID_EXTRACTION:
				_marker(me, L["lz"] + Vector3(0, 3.0, 0), "EXTRACTION", YELLOW)
	elif ms.active():
		var L := w.map.mission
		if ms.status(MissionState.RELAY) == MissionState.ACTIVE:
			_marker(me, L["relay_target"] + Vector3(0, 3.0, 0), "RELAIS (FACULTATIF)", GREY)
		match ms.current():
			MissionState.INTEL:
				if ms.intel == MissionState.INTEL_CARRIED:
					_marker(me, L["intel_drop"] + Vector3(0, 3.0, 0), "RALLIEMENT", YELLOW)
					if ms.intel_carrier >= 0 and ms.intel_carrier != me.id:
						_marker(me, w.players[ms.intel_carrier].view_pos + Vector3(0, 2.4, 0), "DOCUMENTS", SQUAD_BLUE)
				else:
					_marker(me, ms.intel_pos + Vector3(0, 1.2, 0), "DOCUMENTS", YELLOW)
			MissionState.BRIDGE:
				_marker(me, L["bridge_hold"] + Vector3(0, 3.0, 0), "TÊTE DE PONT", YELLOW)
			MissionState.CONVOY:
				if ms.convoy >= 0 and w.vehicles[ms.convoy].active:
					_marker(me, w.vehicles[ms.convoy].view_pos + Vector3(0, 3.0, 0), "CONVOI", YELLOW)
				_marker(me, L["convoy_end"] + Vector3(0, 3.0, 0), "DÉPÔT", GREY)
			MissionState.DEPOT:
				for t: Dictionary in ms.targets:
					if int(t["objective"]) == MissionState.DEPOT:
						_marker(me, t["pos"] + Vector3(0, 2.0, 0), "CHARGE POSÉE" if t["done"] else "CHARGE", GREY if t["done"] else YELLOW)
			MissionState.EXTRACTION:
				_marker(me, L["lz"] + Vector3(0, 3.0, 0), "EXTRACTION", YELLOW)


## Cibles voisines (portes de la cale) : un seul repere de loin, un par cible a l'approche.
func _target_markers(me: PlayerState, objective: int, todo: String, done: String, group: String) -> void:
	var ms := _world().mission
	var center := Vector3.ZERO
	var n := 0
	for t: Dictionary in ms.targets:
		if int(t["objective"]) == objective and not t["done"]:
			center += t["pos"]
			n += 1
	if n > 1 and me.pos.distance_to(center / n) > 25.0:
		_marker(me, center / n + Vector3(0, 2.0, 0), group, YELLOW)
		return
	for t: Dictionary in ms.targets:
		if int(t["objective"]) == objective:
			_marker(me, t["pos"] + Vector3(0, 2.0, 0), done if t["done"] else todo, GREY if t["done"] else YELLOW)


# --- Boussole, ombre, escouade ----------------------------------------------------------

func _strip(y: float, line: String, tint: Color) -> void:
	var s := hud.canvas_size()
	var half := hud.text_width(line, 14) * 0.5 + 16.0
	var x := s.x * 0.5 - half
	hud.rect(Rect2(x, y, half * 2.0, 22.0), PANEL)
	hud.rect(Rect2(x, y, 3.0, 22.0), tint)
	hud.text(Vector2(s.x * 0.5 + 2.0, y + 16.0), line, 14, tint, HORIZONTAL_ALIGNMENT_CENTER)


## Sous la ligne d'objectif, en mission : boussole avec le cap de l'objectif, encart d'ombre (Quais),
## ordre en cours de l'escouade.
func draw_panels(w: World, me: PlayerState, view_yaw: float) -> void:
	var ms := w.mission
	if not ms.active() or me == null or not me.active:
		return
	var s := hud.canvas_size()
	var cx := s.x * 0.5
	var width := minf(380.0, s.x - 80.0)
	var x0 := cx - width * 0.5
	var y := COMPASS_Y
	# Cap : 0 au nord (-Z), croissant vers l'est.
	var heading := rad_to_deg(-view_yaw)
	hud.rect(Rect2(x0, y, width, 24.0), Color(0.03, 0.075, 0.1, 0.67))
	var names := ["N", "NE", "E", "SE", "S", "SO", "O", "NO"]
	for deg in range(0, 360, 15):
		var d := fposmod(deg - heading + 540.0, 360.0) - 180.0
		if absf(d) > COMPASS_SPAN * 0.5:
			continue
		var x := cx + d / (COMPASS_SPAN * 0.5) * (width * 0.5 - 10.0)
		if deg % 45 == 0:
			hud.text(Vector2(x, y + 17.0), names[deg / 45], 13, UiKit.ACCENT if deg == 0 else UiKit.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
		else:
			hud.rect(Rect2(x - 0.5, y + 8.0, 1.0, 8.0), UiKit.DIM)
	hud.rect(Rect2(cx - 1.0, y - 3.0, 2.0, 4.0), UiKit.TEXT)
	var cur := ms.current()
	if cur < MissionState.OBJECTIVE_COUNT:
		var goal := ms.marker(cur, w.map.mission)
		var to := goal - me.pos
		var bearing := rad_to_deg(atan2(to.x, -to.z))
		var d := clampf(fposmod(bearing - heading + 540.0, 360.0) - 180.0, -COMPASS_SPAN * 0.5, COMPASS_SPAN * 0.5)
		var x := cx + d / (COMPASS_SPAN * 0.5) * (width * 0.5 - 10.0)
		hud.rect(Rect2(x - 4.0, y + 20.0, 8.0, 4.0), YELLOW)
		hud.text(Vector2(x, y + 40.0), "%d m" % int(Defs.dist_xz(goal, me.pos)), 13, YELLOW, HORIZONTAL_ALIGNMENT_CENTER)
	y += 50.0
	if not me.alive:
		return
	# Visibilite (World.can_spot) : a moins de NIGHT_SPOT_DISTANCE on se voit toujours ; plus loin, il faut
	# une lumiere de night_spot_light x (1 + d / 25 m). Au-dela de 45 m (vue d'un garde), peu importe.
	if ms.scenario == MissionState.SCENARIO_HARBOR and w.map.night and not me.in_vehicle():
		var light := w.light_at(me.chest_pos())
		var seen_at := clampf(25.0 * (light / w.night_spot_light() - 1.0), Defs.NIGHT_SPOT_DISTANCE, 45.0)
		var hidden := seen_at <= Defs.NIGHT_SPOT_DISTANCE
		var tint := Color(0.47, 0.63, 0.75) if hidden else (Color(0.89, 0.75, 0.31) if seen_at < 25.0 else Color(0.9, 0.43, 0.31))
		var line := "DANS L'OMBRE" if hidden else ("PÉNOMBRE" if seen_at < 25.0 else "À DÉCOUVERT")
		line += "  /  VU DE LOIN" if seen_at >= 45.0 else "  /  VU À %d M" % int(seen_at)
		if w.night_vision_available(me):
			line += "  /  JVN BAISSÉES (%s)" % Controls.key("night_vision") if me.night_vision else "  /  JVN (%s)" % Controls.key("night_vision")
		_strip(y, line, tint)
		y += 26.0
		if not ms.alarm:
			_draw_suspicion(w, me, view_yaw)
	if ms.leader >= 0 and me.team == Defs.MISSION_SQUAD:
		var line := ("ESCOUADE (%s)" % Controls.key("squad_menu")) if ms.leader == me.id else "ESCOUADE DE %s" % _name(ms.leader).to_upper()
		line += "  :  %s  /  %s" % [MissionState.ORDER_NAMES[clampi(ms.order, 0, 4)], "NE TIREZ PAS" if ms.hold_fire else "TIR LIBRE"]
		_strip(y, line, SQUAD_BLUE)


## Gardes qui ont remarque le joueur : un arc du cote du garde, qui se remplit du jaune (remarque) au
## rouge (l'alerte), et « ? » puis « ! » au-dessus de sa tete.
func _draw_suspicion(w: World, me: PlayerState, view_yaw: float) -> void:
	var ms := w.mission
	var s := hud.canvas_size()
	var center := s * 0.5
	var radius := minf(s.x, s.y) * 0.21
	var half_span := deg_to_rad(16.0)
	for g in w.players:
		var level := ms.suspicion[g.id]
		if not g.active or not g.alive or level <= 0.0 or ms.suspect[g.id] != me.id:
			continue
		var t := clampf(level, 0.0, 1.0)
		var c := Color(0.92 - 0.01 * t, 0.8 - 0.49 * t, 0.27 - 0.04 * t, 0.94)
		var dir := g.pos - me.pos
		var angle := atan2(dir.dot(Defs.flat_right(view_yaw)), dir.dot(Defs.flat_forward(view_yaw))) - PI * 0.5
		hud.arc(center, radius, angle - half_span, angle + half_span, Color(c.r, c.g, c.b, 0.27), 6.0)
		hud.arc(center, radius, angle - half_span, angle - half_span + 2.0 * half_span * t, c, 6.0)
		var at: Variant = _project(g.view_pos + Vector3(0, g.height() + 0.55, 0))
		if at != null:
			hud.text(at, "?" if level < 0.6 else "!", 32, c, HORIZONTAL_ALIGNMENT_CENTER, true)


## Menu des ordres ouvert : ce que designent « Allez la » et « Eliminez », et l'ordre en cours.
func draw_squad_header(w: World, me: PlayerState, overlay: Overlay) -> void:
	var ms := w.mission
	var s := hud.canvas_size()
	var y := s.y - 232.0
	var aim := ("POINT VISÉ À %d M" % int(me.pos.distance_to(overlay.squad_point))) if overlay.squad_point_valid else "VISEZ LE SOL POUR « ALLEZ LÀ »"
	if overlay.squad_target >= 0:
		aim += "  /  CIBLE À %d M" % int(me.pos.distance_to(w.players[overlay.squad_target].pos))
	else:
		aim += "  /  VISEZ UN ENNEMI POUR « ÉLIMINEZ »"
	var now := "EN COURS : %s / %s" % [MissionState.ORDER_NAMES[clampi(ms.order, 0, 4)], "NE TIREZ PAS" if ms.hold_fire else "TIR LIBRE"]
	hud.rect(Rect2(0.0, y, s.x, 62.0), Color(0.03, 0.06, 0.08, 0.86))
	hud.text(Vector2(s.x * 0.5, y + 26.0), "ORDRES À L'ESCOUADE", 22, GREY, HORIZONTAL_ALIGNMENT_CENTER, true)
	hud.text(Vector2(s.x * 0.5, y + 50.0), now + "     " + aim, 15, GREY, HORIZONTAL_ALIGNMENT_CENTER)
	if overlay.squad_point_valid:
		var at: Variant = _project(overlay.squad_point + Vector3(0, 0.3, 0))
		if at != null:
			hud.text(at, "+ ICI", 17, Color(0.59, 0.78, 0.9, 0.94), HORIZONTAL_ALIGNMENT_CENTER)
	if overlay.squad_target >= 0:
		var at: Variant = _project(w.players[overlay.squad_target].view_pos + Vector3(0, 2.2, 0))
		if at != null:
			hud.text(at, "CIBLE", 17, ALERT, HORIZONTAL_ALIGNMENT_CENTER)


# --- Carte tactique -----------------------------------------------------------------------

## Relief en cases ombrees, l'eau en bleu ; calcule une fois par carte.
func _terrain_texture(w: World) -> ImageTexture:
	if _map_texture and _map_of == w.map.name:
		return _map_texture
	var b0 := w.map.bounds_min
	var b1 := w.map.bounds_max
	var cells_x := 256
	var cells_z := maxi(16, roundi(cells_x * (b1.z - b0.z) / (b1.x - b0.x)))
	var image := Image.create(cells_x, cells_z, false, Image.FORMAT_RGB8)
	for j in cells_z:
		for i in cells_x:
			var x := b0.x + (i + 0.5) * (b1.x - b0.x) / cells_x
			var z := b0.z + (j + 0.5) * (b1.z - b0.z) / cells_z      # nord (-Z) en haut
			var y := w.ground_height(x, z)
			var t := clampf((y + 4.0) / 80.0, 0.0, 1.0)
			var c := Color((52.0 + 70.0 * t) / 255.0, (70.0 + 50.0 * t) / 255.0, (48.0 + 44.0 * t) / 255.0)
			if y < w.map.water_level(x, z):
				c = Color(0.18, 0.32, 0.41)
			# ce qui depasse du sol de plus de deux metres (batiments, conteneurs, coque) : plus clair selon la hauteur
			var roof := w.ray(Vector3(x, y + 150.0, z), Vector3(x, y + 2.0, z), Defs.L_SOLID)
			if not roof.is_empty():
				var rise := clampf((float(roof["position"].y) - y) / 14.0, 0.0, 1.0)
				c = Color(0.36, 0.37, 0.36).lerp(Color(0.62, 0.61, 0.56), rise)
			image.set_pixel(i, j, c)
	_map_texture = ImageTexture.create_from_image(image)
	_map_of = w.map.name
	return _map_texture


## Mission : la touche du tableau des scores ouvre la carte tactique (nord en haut).
func draw_map(w: World, me: PlayerState) -> void:
	var ms := w.mission
	var L := w.map.mission
	var s := hud.canvas_size()
	hud.rect(Rect2(Vector2.ZERO, s), Color(0.024, 0.055, 0.078, 0.88))
	var list_w := minf(420.0, s.x * 0.32)
	var avail := Vector2(s.x - list_w - 96.0, s.y - 150.0)
	var b0 := w.map.bounds_min
	var b1 := w.map.bounds_max
	var aspect := (b1.x - b0.x) / (b1.z - b0.z)
	var map_w := minf(avail.x, avail.y * aspect)
	var map_h := map_w / aspect
	var origin := Vector2(32.0 + (avail.x - map_w) * 0.5, 86.0 + (avail.y - map_h) * 0.5)
	var screen := func(p: Vector3) -> Vector2:
		return origin + Vector2((p.x - b0.x) / (b1.x - b0.x) * map_w, (p.z - b0.z) / (b1.z - b0.z) * map_h)
	hud.text(Vector2(origin.x, 56.0), "CARTE TACTIQUE  /  %s" % w.map.name.to_upper(), 24, UiKit.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
	hud.texture(_terrain_texture(w), Rect2(origin, Vector2(map_w, map_h)))
	# Routes et pistes.
	for k in range(0, w.map.road_links.size() - 1, 2):
		hud.line(screen.call(w.map.road_nodes[w.map.road_links[k]]), screen.call(w.map.road_nodes[w.map.road_links[k + 1]]),
			Color(0.7, 0.69, 0.65, 0.9), 2.0)
	hud.frame(Rect2(origin, Vector2(map_w, map_h)), Color(0.47, 0.55, 0.55))
	if not ms.is_raid():
		var sites: Array = L.get("sites", [])
		for i in mini(sites.size(), MissionState.SITE_NAMES.size()):
			hud.text(screen.call(sites[i]["center"]) - Vector2(0, 22.0), MissionState.SITE_NAMES[i], 14, UiKit.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	# Objectifs : jaune en cours, vert remplis, gris a venir.
	var cur := ms.current()
	for i in MissionState.OBJECTIVE_COUNT:
		var status := ms.status(i)
		var c := GREEN if status == MissionState.DONE else (YELLOW if status == MissionState.ACTIVE else Color(0.51, 0.53, 0.54))
		var at: Vector2 = screen.call(ms.marker(i, L))
		hud.rect(Rect2(at - Vector2(5, 5), Vector2(10, 10)), c)
		hud.frame(Rect2(at - Vector2(5, 5), Vector2(10, 10)), Color(0.04, 0.04, 0.04))
		if i == cur:
			hud.text(at + Vector2(0, 24.0), str(i), 14, c, HORIZONTAL_ALIGNMENT_CENTER)
	# Escouade et vehicules ; soi-meme avec son cap.
	for v in w.vehicles:
		if v.active and me and v.team == me.team:
			hud.frame(Rect2(screen.call(v.pos) - Vector2(3, 3), Vector2(6, 6)), SQUAD_BLUE)
	for p in w.players:
		if not p.active or not p.alive or me == null or p.team != me.team:
			continue
		var at: Vector2 = screen.call(p.pos)
		var d := 4.0 if p.id == me.id else 2.5
		hud.rect(Rect2(at - Vector2(d, d), Vector2(d, d) * 2.0), UiKit.TEXT if p.id == me.id else SQUAD_BLUE)
		if p.id == me.id:
			var ahead := Defs.flat_forward(p.yaw)
			for k in range(1, 5):
				hud.rect(Rect2(at + Vector2(ahead.x, ahead.z) * 3.0 * k - Vector2(1, 1), Vector2(2, 2)), UiKit.TEXT)
	# Objectifs de la mission, a droite (le facultatif en dernier).
	var lx := s.x - list_w - 32.0
	var ly := origin.y
	hud.rect(Rect2(lx - 14.0, ly - 14.0, list_w + 28.0, minf(s.y - ly, 520.0)), PANEL)
	hud.text(Vector2(lx, ly + 10.0), "OBJECTIFS", 14, UiKit.DIM)
	ly += 40.0
	for i in range(1, MissionState.OBJECTIVE_COUNT + 1):
		var o := i % MissionState.OBJECTIVE_COUNT
		var st: Dictionary = ms.objectives[o]
		var active := int(st["status"]) == MissionState.ACTIVE
		var done := int(st["status"]) == MissionState.DONE
		var c := GREEN if done else (YELLOW if active else UiKit.DIM)
		var line := "%s %d. %s" % ["[OK]" if done else ("[>>]" if active else "[  ]"), o, ms.objective_name(o)]
		if o == 0:
			line += " (facultatif)"
		if active and float(st["progress"]) > 0.0 and float(st["progress"]) < 1.0:
			line += "  " + _percent(float(st["progress"]))
		hud.text(Vector2(lx, ly), line, 17, c)
		ly += 26.0
		if active:      # consigne, sur trois lignes au plus
			var words := ms.objective_hint(o).split(" ")
			var current := ""
			var lines := 0
			for word: String in words:
				var trial := word if current == "" else current + " " + word
				if hud.text_width(trial, 14) > list_w - 20.0 and current != "":
					hud.text(Vector2(lx + 18.0, ly), current, 14, UiKit.DIM)
					ly += 19.0
					lines += 1
					current = word
					if lines >= 3:
						break
				else:
					current = trial
			if current != "" and lines < 3:
				hud.text(Vector2(lx + 18.0, ly), current, 14, UiKit.DIM)
				ly += 19.0
			ly += 6.0
	hud.text(Vector2(origin.x + map_w * 0.5, origin.y + map_h + 26.0),
		"Nord en haut  /  carrés : objectifs (jaune en cours, vert remplis)  /  points : escouade", 14, UiKit.DIM, HORIZONTAL_ALIGNMENT_CENTER)
