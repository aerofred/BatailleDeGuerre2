class_name NightVision
extends CanvasLayer
## Lunettes de vision nocturne du joueur local (raid de nuit) : un intensificateur de lumiere. La
## scene est surexposee (la nuit d'un port sans courant devient lisible, les lampes eblouissent), puis
## l'image passe au phosphore vert, avec un grain qui scintille et le bord du tube assombri.
## Fondu : 0,35 s pour les baisser, 0,25 s pour les relever (comme BattleOfDuty).

const GAIN := 14.0
const SHADER := "
shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_linear;
uniform float amount = 0.0;
uniform float frame = 0.0;

// Bruit blanc par pixel sans sinus (hachage de Hoskins).
float pixel_hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	float v = dot(c, vec3(0.2126, 0.7152, 0.0722));
	vec2 p = floor(FRAGCOORD.xy * 0.5);      // grain de 2 pixels
	float n = pixel_hash(p + frame * vec2(37.0, 17.0));
	v = clamp(v + (n - 0.5) * (0.07 + 0.12 * v), 0.0, 1.0);
	vec2 ndc = SCREEN_UV * 2.0 - 1.0;
	float r = length(vec2(ndc.x / SCREEN_PIXEL_SIZE.x * SCREEN_PIXEL_SIZE.y, ndc.y));
	float tube = mix(0.25, 1.0, smoothstep(1.75, 0.8, r));
	vec3 green = vec3(0.32, 1.0, 0.38) * (v * tube) + vec3(0.0, 0.03, 0.012);
	COLOR = vec4(mix(c, green, amount), 1.0);
}
"

var game: Match
var level := 0.0                  # 0 relevees, 1 baissees
var _rect: ColorRect
var _material: ShaderMaterial
var _environment: Environment
var _base_exposure := 1.0
var _time := 0.0


func setup(p_game: Match) -> void:
	game = p_game


func _ready() -> void:
	layer = 1      # sous le HUD
	var shader := Shader.new()
	shader.code = SHADER
	_material = ShaderMaterial.new()
	_material.shader = shader
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.material = _material
	_rect.visible = false
	add_child(_rect)
	var env_node := game.map_root.get_node_or_null("Environment") as WorldEnvironment
	if env_node and env_node.environment:
		_environment = env_node.environment
		_base_exposure = _environment.tonemap_exposure


func _exit_tree() -> void:
	if _environment:
		_environment.tonemap_exposure = _base_exposure


func _process(dt: float) -> void:
	_time += dt
	var me := game.me()
	var on := me != null and me.active and me.alive and me.night_vision
	if Dev.args.has("nvg"):      # captures
		on = true
	level = minf(1.0, level + dt / 0.35) if on else maxf(0.0, level - dt / 0.25)
	_rect.visible = level > 0.0
	if _environment:
		_environment.tonemap_exposure = _base_exposure * lerpf(1.0, GAIN, level * level)
	if level > 0.0:
		_material.set_shader_parameter("amount", level)
		_material.set_shader_parameter("frame", fmod(floorf(_time * 30.0), 1024.0))
