class_name Match
extends Node3D
## Une partie : la carte, le monde simule, son affichage, le joueur local et son interface.
## En solo comme en reseau, le joueur local envoie des commandes au monde de l'hote et lit son
## etat : hote, le monde est ici et fait autorite ; client, c'est une replique tenue a jour par
## les instantanes.

const RESTART_DELAY := 14.0

var settings: Dictionary
var local_id := -1
var solo := false
var is_client := false
var map_root: Node3D
var map: MapData
var world: World
var view: WorldView
var local: LocalPlayer
var hud: Hud
var audio: GameAudio              # sons de la partie (regles de BattleOfDuty)
var overlay: Overlay
var objectives: MissionView       # drapeaux, zones, cibles de mission dessines dans le monde
var goggles: NightVision
var autoplay: BotBrain            # essais : le joueur local est pilote par un bot
var _end_timer := 0.0


func configure(p_settings: Dictionary, client_id: int, p_solo: bool) -> void:
	settings = p_settings
	solo = p_solo
	is_client = client_id >= 0
	local_id = client_id


func _ready() -> void:
	var scene := load(Defs.MAPS[int(settings["map"])]["scene"]) as PackedScene
	map_root = scene.instantiate()
	add_child(map_root)
	map = MapData.from_scene(map_root)
	world = World.new()
	world.hold_spawn_view = true
	world.name = "World"
	add_child(world)
	world.setup(settings, map, not is_client, randi())
	world.nav_map = map_root.nav_map
	world.vehicle_nav_map = map_root.vehicle_nav_map
	if is_client:
		Net.client_world_ready(world)
	else:
		if not Dev.no_local_player:
			local_id = world.add_player(Game.profile, false)
			world.squad_leader = local_id      # mission : l'hote commande l'escouade
		Net.attach_world(world, local_id)
	if Game.headless:
		return
	view = WorldView.new()
	view.name = "View"
	view.setup(world, self)
	add_child(view)
	local = LocalPlayer.new()
	local.name = "LocalPlayer"
	local.setup(self)
	add_child(local)
	hud = Hud.new()
	hud.setup(self)
	add_child(hud)
	audio = GameAudio.new()      # se libere avec la partie (ses boucles s'arretent a sa sortie de l'arbre)
	audio.name = "Audio"
	audio.setup(world, self)
	add_child(audio)
	overlay = Overlay.new()
	overlay.setup(self)
	add_child(overlay)
	objectives = MissionView.new()
	objectives.name = "Objectives"
	objectives.setup(world, map_root)
	add_child(objectives)
	goggles = NightVision.new()
	goggles.setup(self)
	add_child(goggles)
	var weather := Weather.new()     # neige ou bruine de la carte
	weather.name = "Weather"
	weather.setup(world, map_root)
	add_child(weather)
	apply_quality(int(Game.options["quality"]))


func apply_quality(q: int) -> void:
	var env_node := map_root.get_node_or_null("Environment") as WorldEnvironment
	if env_node and env_node.environment:
		env_node.environment.ssao_enabled = q >= 1
		env_node.environment.glow_enabled = q >= 1
	var sun := map_root.get_node_or_null("Sun") as DirectionalLight3D
	if sun:
		sun.shadow_enabled = true
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if q >= 1 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS


func me() -> PlayerState:
	return world.players[local_id] if local_id >= 0 else null


func _physics_process(dt: float) -> void:
	if autoplay:
		autoplay.think(dt)
	elif local and local_id >= 0:
		var c := local.command()
		if is_client:
			Net.send_command(c[0], c[1], c[2], c[3], c[4], c[5])
		else:
			world.set_command(local_id, c[0], c[1], c[2], c[3], c[4], c[5])
	elif is_client and local_id >= 0 and Game.headless:      # client d'essai sans affichage (voir dev.gd)
		var p := world.players[local_id]
		Net.send_command(Dev.forced_move.y, Dev.forced_move.x, p.yaw, 0.0, Dev.forced_buttons, Dev.forced_slot)
	if is_client:
		return
	world.step(dt)
	Net.host_tick()
	# Fin de manche : apres le tableau des scores, une nouvelle manche commence.
	if world.ended:
		_end_timer += dt
		if _end_timer >= RESTART_DELAY:
			_end_timer = 0.0
			world.restart()
	else:
		_end_timer = 0.0


func _process(dt: float) -> void:
	world.update_view(Engine.get_physics_interpolation_fraction(), Time.get_ticks_usec() / 1000000.0, dt, local_id)


func restart_in() -> float:
	return maxf(0.0, RESTART_DELAY - _end_timer)


func select_class(index: int) -> void:
	Net.select_class(index)


func change_team(team: int) -> void:
	Net.change_team(team)


## Mission : le joueur local commande-t-il l'escouade ? (L'hote ; en solo, le joueur.)
func commands_squad() -> bool:
	var p := me()
	return not is_client and p != null and p.active and p.alive and world.mission.active() and world.mission.leader == local_id


func order_squad(order: int, point: Vector3, target: int) -> void:
	if not is_client:
		world.order_squad(local_id, order, point, target)


func set_squad_hold_fire(hold: bool) -> void:
	if not is_client:
		world.set_squad_hold_fire(local_id, hold)


## En solo, la pause arrete le temps ; en reseau, la partie continue.
func set_paused(paused: bool) -> void:
	if solo:
		get_tree().paused = paused
