class_name BotObjective
extends RefCounted
## Consigne donnee aux bots par le mode de jeu : l'IA reste generique, c'est le mode qui sait ou
## est l'objectif.

enum { HUNT, GOTO, DEFEND }      # chercher le combat ; rejoindre une position ; tenir une zone

var kind := HUNT
var position := Vector3.ZERO
var radius := 4.0
var has_watch_point := false     # DEFEND : direction a surveiller pendant la garde
var watch_point := Vector3.ZERO
var urgent := false              # GOTO : ne jamais s'arreter pour un duel (porteur de drapeau...)
# Mission
var vehicle := -1                # monter dans ce vehicule et y rester ; au volant, le conduire a `position`
var hold := false                # au volant : attendre sur place (convoi sous le feu)
var land := false                # helicoptere : se poser a `position` (insertion)
var max_speed := 0.0             # au volant : vitesse limite (convoi escorte a pied) ; 0 : aucune
var interact := false            # a portee de `position` : maintenir Utiliser (charge, documents)
var view_distance := 0.0         # guetteur : portee de detection (0 : celle du niveau)
var quiet := false               # discretion (raid avant l'alerte) : on marche, pistolet a silencieux en main
var unaware := false             # ne prend personne pour cible de lui-meme (sauf qui le touche, ou `attack`)
var crouch := false              # accroupi (escouade : le chef l'est)
var no_chase := false            # ne part pas voir un bruit ni poursuivre (ordre du chef : on reste en place)
var attack := -1                 # cible a abattre (ordre « eliminez la cible »), meme sans tir libre
var knife := false               # `attack` au couteau : pas un coup de feu, on va au contact


static func hunt(at: Vector3, r := 3.0) -> BotObjective:
	var o := BotObjective.new()
	o.position = at
	o.radius = r
	return o


static func go(at: Vector3, r: float) -> BotObjective:
	var o := BotObjective.new()
	o.kind = GOTO
	o.position = at
	o.radius = r
	return o


static func defend(at: Vector3, r: float, watch: Variant = null) -> BotObjective:
	var o := BotObjective.new()
	o.kind = DEFEND
	o.position = at
	o.radius = r
	if watch != null:
		o.has_watch_point = true
		o.watch_point = watch
	return o
