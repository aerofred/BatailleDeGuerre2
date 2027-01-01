extends Node
## Etat de l'application : profil du joueur (nom, classes), reglages, lancement et fin des parties.

const PROFILE_PATH := "user://profile.json"
const OPTIONS_PATH := "user://options.json"
const MENU_SCENE := "res://scenes/ui/menu.tscn"
const QUALITY_NAMES := ["Basse", "Moyenne", "Haute", "Ultra"]

var profile: Dictionary = Defs.default_profile()
var options := {"sensitivity": 1.0, "pad_sensitivity": 1.0, "invert_y": false, "fov": 58.0, "volume": 0.8, "quality": 2,
	"fullscreen": true, "third_person": false, "crosshair": true}
var match_settings: Dictionary = Defs.default_settings()
var current: Match                 # partie en cours
var message := ""                  # a afficher au retour au menu (deconnexion...)
var headless := DisplayServer.get_name() == "headless"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
	apply_options()
	Net.connected.connect(_on_connected)
	Net.connection_failed.connect(func(reason: String) -> void: leave(reason))
	Net.disconnected.connect(func(reason: String) -> void: leave(reason))


# --- Profil et reglages ------------------------------------------------------

func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _load() -> void:
	var saved := _read(PROFILE_PATH)
	if not saved.is_empty():
		profile = Defs.sanitize_profile(saved)
	var opts := _read(OPTIONS_PATH)
	# Premier lancement : la qualite de depart suit la machine (le PC en Haute, le Mac en Moyenne, un
	# telephone en Basse) ; elle se change dans les reglages.
	if not opts.has("quality"):
		options["quality"] = 0 if OS.has_feature("mobile") else (1 if OS.get_name() == "macOS" else 2)
	for key: String in options:
		if opts.has(key) and typeof(opts[key]) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL]:
			options[key] = bool(opts[key]) if options[key] is bool else (int(opts[key]) if options[key] is int else float(opts[key]))
	var saved_match: Variant = opts.get("match")
	if saved_match is Dictionary:
		for key: String in saved_match:
			if saved_match[key] is float and match_settings.get(key) is int:
				saved_match[key] = int(saved_match[key])
		match_settings = Defs.sanitize_settings(saved_match)


func save() -> void:
	# Les lancements de mise au point (options apres `--`) n'ecrivent pas dans les reglages du joueur.
	if headless or not Dev.args.is_empty():
		return
	var f := FileAccess.open(PROFILE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(profile, "\t"))
	var all := options.duplicate()
	all["match"] = match_settings
	f = FileAccess.open(OPTIONS_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(all, "\t"))


func apply_options() -> void:
	Sound.set_volume(options["volume"])
	if headless:
		return
	var q := clampi(options["quality"], 0, 3)
	var viewport := get_viewport()
	viewport.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_4X][q]
	viewport.scaling_3d_scale = [0.75, 1.0, 1.0, 1.0][q]
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if q >= 1 else Viewport.SCREEN_SPACE_AA_DISABLED
	RenderingServer.directional_shadow_atlas_set_size([2048, 4096, 8192, 8192][q], true)
	if not Dev.windowed:
		var want := DisplayServer.WINDOW_MODE_FULLSCREEN if options["fullscreen"] else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != want:
			DisplayServer.window_set_mode(want)
	if current:
		current.apply_quality(q)


# --- Parties -----------------------------------------------------------------

func _swap(node: Node) -> void:
	var tree := get_tree()
	tree.paused = false
	if tree.current_scene:
		tree.current_scene.queue_free()
	tree.root.add_child(node)
	tree.current_scene = node


func _start(settings: Dictionary, local_id: int, solo: bool) -> void:
	current = Match.new()
	current.name = "Match"
	current.configure(settings, local_id, solo)
	_swap(current)


func start_solo(settings: Dictionary) -> void:
	Net.close()
	match_settings = Defs.sanitize_settings(settings)
	save()
	_start(match_settings, -1, true)


## Heberge une partie sur le reseau local ; renvoie "" ou un message d'erreur.
func start_host(settings: Dictionary) -> String:
	var err := Net.host()
	if err != "":
		return err
	Net.host_name = "Partie de %s" % profile["name"]
	match_settings = Defs.sanitize_settings(settings)
	save()
	_start(match_settings, -1, false)
	return ""


## Rejoint une partie ; la suite arrive par Net.connected ou Net.connection_failed.
func join(address: String) -> String:
	return Net.join(address.strip_edges())


func _on_connected(player_id: int, settings: Dictionary) -> void:
	_start(settings, player_id, false)


## Retour au menu principal.
func leave(reason := "") -> void:
	Net.close()
	message = reason
	current = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var tree := get_tree()
	tree.paused = false
	if tree.current_scene:
		tree.current_scene.queue_free()
		tree.current_scene = null
	tree.change_scene_to_file.call_deferred(MENU_SCENE)
