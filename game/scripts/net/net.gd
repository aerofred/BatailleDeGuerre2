extends Node
## Reseau local. L'hote fait autorite : les clients lui envoient leurs commandes (60 fois par
## seconde), il renvoie des instantanes du monde (30 fois par seconde). L'hote s'annonce sur le
## reseau local (UDP, port 27961) ; les clients ecoutent ces annonces pour lister les parties.

signal connected(player_id: int, settings: Dictionary)
signal connection_failed(reason: String)
signal disconnected(reason: String)
signal servers_changed

const ANNOUNCE_INTERVAL := 1.0
const SERVER_TIMEOUT := 3.5
const MAGIC := "BDG2"
const PROTOCOL := 2

var role := 0                       # 0 : hors ligne, 1 : hote, 2 : client
var world: World                    # monde de la partie en cours (hote ou replique)
var local_id := -1
var servers := {}                   # adresse -> {name, map, mode, players, max, port, seen}
var host_name := "Partie"
var _host_key := 0                  # hote : numero tire au hasard, pour reconnaitre sa partie annoncee par deux cartes reseau

var _peers := {}                    # hote : identifiant reseau -> place du joueur
var _pending_events: Array = []
var _roster_dirty := false
var _mode_hash := 0                 # hote : dernier etat du mode envoye (drapeaux, checkpoints, mission)
var _announce: PacketPeerUDP
var _announce_timer := 0.0
var _listen: PacketPeerUDP
var _bytes_out := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(func() -> void: _fail("Connexion impossible."))
	multiplayer.server_disconnected.connect(func() -> void: _drop("L'hôte a fermé la partie."))


func is_host() -> bool:
	return role == 1


func is_client() -> bool:
	return role == 2


# ---------------------------------------------------------------------------
# Hote
# ---------------------------------------------------------------------------

## Ouvre la partie aux joueurs du reseau local ; renvoie "" ou un message d'erreur.
func host(port := Defs.GAME_PORT) -> String:
	close()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, Defs.MAX_PLAYERS - 1)
	if err != OK:
		return "Impossible d'ouvrir le port %d (une autre partie est peut-être déjà hébergée sur cette machine)." % port
	multiplayer.multiplayer_peer = peer
	role = 1
	_announce = PacketPeerUDP.new()
	_announce.set_broadcast_enabled(true)
	_announce_timer = 0.0
	return ""


## A appeler par la partie quand son monde est pret (hote ou client).
func attach_world(p_world: World, p_local_id: int) -> void:
	world = p_world
	local_id = p_local_id
	_pending_events.clear()
	if role == 1 and world:
		world.event_pushed.connect(_on_world_event)


func _on_world_event(e: Dictionary) -> void:
	_pending_events.append(e)
	if int(e["type"]) in [Defs.EV_JOINED, Defs.EV_LEFT, Defs.EV_TEAM_CHANGED]:
		_roster_dirty = true


func _on_peer_connected(_id: int) -> void:
	pass      # le client se presente lui-meme (c_hello)


func _on_peer_disconnected(id: int) -> void:
	if role == 1 and _peers.has(id):
		if world:
			world.remove_player(_peers[id])
			world.mode.update_bot_population()
		_peers.erase(id)


## Un client se presente : on lui donne une place, ou on lui dit pourquoi il n'y en a pas.
@rpc("any_peer", "call_remote", "reliable")
func c_hello(protocol: int, profile: Dictionary) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role != 1 or world == null or _peers.has(peer):
		return
	if protocol != PROTOCOL:
		s_refuse.rpc_id(peer, "Version du jeu différente de celle de l'hôte.")
		return
	var capacity := Defs.max_players(world.settings)
	if world.human_count() >= mini(int(world.settings["max_humans"]), capacity):
		s_refuse.rpc_id(peer, "La partie est complète.")
		return
	# Les bots cedent leur place aux humains.
	if world.active_count() >= capacity or world.active_count() >= Defs.MAX_PLAYERS:
		world.mode.make_room()
	var id := world.add_player(Defs.sanitize_profile(profile), false)
	if id == Defs.NO_PLAYER:
		s_refuse.rpc_id(peer, "La partie est complète.")
		return
	_peers[peer] = id
	world.mode.update_bot_population()
	s_welcome.rpc_id(peer, id, world.settings, world.roster_entries())
	_roster_dirty = true
	_mode_hash = 0      # le nouveau venu recoit l'etat du mode


@rpc("any_peer", "call_remote", "unreliable_ordered")
func c_cmd(forward: float, right: float, yaw: float, pitch: float, buttons: int, slot: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == 1 and world and _peers.has(peer) and is_finite(forward) and is_finite(right) and is_finite(yaw) and is_finite(pitch):
		world.set_command(_peers[peer], forward, right, yaw, pitch, buttons & 0x7FF, slot)


@rpc("any_peer", "call_remote", "reliable")
func c_select_class(index: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == 1 and world and _peers.has(peer):
		world.select_class(_peers[peer], index)


@rpc("any_peer", "call_remote", "reliable")
func c_change_team(team: int) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == 1 and world and _peers.has(peer):
		world.change_team(_peers[peer], team)


## Appele a chaque pas de simulation par la partie de l'hote.
func host_tick() -> void:
	if role != 1 or world == null or _peers.is_empty():
		_pending_events.clear()
		_roster_dirty = false
		return
	if _roster_dirty:
		_roster_dirty = false
		s_roster.rpc(world.roster_entries())
	if not _pending_events.is_empty():
		s_events.rpc(_pending_events)
		_pending_events = []
	# Etat du mode de jeu (drapeaux, checkpoints, vagues, mission) : dix fois par seconde au plus, quand il change.
	if world.tick % 6 == 0:
		var state := world.mode_state()
		var h := state.hash()
		if h != _mode_hash:
			_mode_hash = h
			s_mode.rpc(state)
	if world.tick % 2 == 0:
		_bytes_out = 0
		for bytes in Snapshot.encode(world):
			_bytes_out = maxi(_bytes_out, bytes.size())
			s_snap.rpc(bytes)


# ---------------------------------------------------------------------------
# Client
# ---------------------------------------------------------------------------

func join(address: String, port := Defs.GAME_PORT) -> String:
	close()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		return "Adresse invalide."
	multiplayer.multiplayer_peer = peer
	role = 2
	return ""


func _on_connected_to_server() -> void:
	c_hello.rpc_id(1, PROTOCOL, Game.profile)


@rpc("authority", "call_remote", "reliable")
func s_welcome(player_id: int, settings: Dictionary, roster: Array) -> void:
	local_id = player_id
	_pending_roster = roster
	connected.emit(player_id, Defs.sanitize_settings(settings))


var _pending_roster: Array = []


## La replique du client vient d'etre creee : on y verse la liste des joueurs recue a l'accueil.
func client_world_ready(p_world: World) -> void:
	world = p_world
	world.apply_roster(_pending_roster)


@rpc("authority", "call_remote", "reliable")
func s_refuse(reason: String) -> void:
	_fail(reason)


@rpc("authority", "call_remote", "reliable")
func s_roster(roster: Array) -> void:
	_pending_roster = roster
	if world and role == 2:
		world.apply_roster(roster)


@rpc("authority", "call_remote", "reliable")
func s_events(list: Array) -> void:
	if world and role == 2:
		for e in list:
			if e is Dictionary and e.has("type") and e.has("seq"):
				world.push_replicated_event(e)


@rpc("authority", "call_remote", "reliable")
func s_mode(state: Dictionary) -> void:
	if world and role == 2:
		world.apply_mode_state(state)


@rpc("authority", "call_remote", "unreliable")
func s_snap(bytes: PackedByteArray) -> void:
	if world and role == 2:
		Snapshot.decode(world, bytes, Time.get_ticks_usec() / 1000000.0)


func send_command(forward: float, right: float, yaw: float, pitch: float, buttons: int, slot: int) -> void:
	if role == 2 and _is_connected():
		c_cmd.rpc_id(1, forward, right, yaw, pitch, buttons, slot)


func select_class(index: int) -> void:
	if role == 2:
		if _is_connected():
			c_select_class.rpc_id(1, index)
	elif world:
		world.select_class(local_id, index)


func change_team(team: int) -> void:
	if role == 2:
		if _is_connected():
			c_change_team.rpc_id(1, team)
	elif world:
		world.change_team(local_id, team)


func _is_connected() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _fail(reason: String) -> void:
	close()
	connection_failed.emit(reason)


func _drop(reason: String) -> void:
	close()
	disconnected.emit(reason)


func close() -> void:
	if multiplayer.multiplayer_peer and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	role = 0
	world = null
	local_id = -1
	_peers.clear()
	_pending_events.clear()
	_announce = null


func snapshot_bytes() -> int:
	return _bytes_out


# ---------------------------------------------------------------------------
# Annonce et recherche des parties du reseau local
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if role == 1 and _announce and world:
		_announce_timer -= delta
		if _announce_timer <= 0.0:
			_announce_timer = ANNOUNCE_INTERVAL
			if _host_key == 0:
				_host_key = randi_range(1, 2000000000)
			var info := {"game": MAGIC, "protocol": PROTOCOL, "key": _host_key, "name": host_name, "map": world.map.name,
				"mode": int(world.settings["mode"]), "players": world.human_count(), "bots": world.active_count() - world.human_count(),
				"max": mini(int(world.settings["max_humans"]), Defs.max_players(world.settings)), "port": Defs.GAME_PORT}
			var packet := JSON.stringify(info).to_utf8_buffer()
			# Diffusion generale, et adresse locale pour deux fenetres sur la meme machine.
			for address: String in ["255.255.255.255", "127.0.0.1"]:
				_announce.set_dest_address(address, Defs.DISCOVERY_PORT)
				_announce.put_packet(packet)
	if _listen:
		var now := Time.get_ticks_msec() / 1000.0
		var changed := false
		while _listen.get_available_packet_count() > 0:
			var packet := _listen.get_packet()
			var address := _listen.get_packet_ip()
			var info: Variant = JSON.parse_string(packet.get_string_from_utf8())
			if not (info is Dictionary) or info.get("game") != MAGIC or int(info.get("protocol", 0)) != PROTOCOL:
				continue
			# Une meme partie peut arriver par plusieurs adresses (diffusion et adresse locale) : une seule ligne.
			var known := false
			for other: String in servers:
				if other != address and servers[other].get("key") == info.get("key"):
					servers[other]["seen"] = now
					known = true
			if known:
				continue
			if not servers.has(address):
				changed = true
			elif servers[address].get("players") != info.get("players"):
				changed = true
			info["seen"] = now
			servers[address] = info
		for address: String in servers.keys():
			if now - float(servers[address]["seen"]) > SERVER_TIMEOUT:
				servers.erase(address)
				changed = true
		if changed:
			servers_changed.emit()


## Ecoute les annonces des hotes ; faux si le port d'ecoute est deja pris sur cette machine.
func start_discovery() -> bool:
	stop_discovery()
	servers.clear()
	_listen = PacketPeerUDP.new()
	if _listen.bind(Defs.DISCOVERY_PORT) != OK:
		_listen = null
		return false
	return true


func stop_discovery() -> void:
	if _listen:
		_listen.close()
	_listen = null
