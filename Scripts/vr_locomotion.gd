extends Node

enum TurnMode {PASOS, CONTINUO}

@export var left_controller: XRController3D
@export var move_action: StringName = &"primary"
@export_range(0.2, 3.0, 0.1) var walk_speed: float = 1.5
@export_range(0.0, 0.9, 0.05) var dead_zone: float = 0.2
@export var floor_spawn: Marker3D
@export var right_controller: XRController3D
@export var right_hand_menu: Node3D
@export var turn_mode: TurnMode = TurnMode.PASOS
@export_range(5.0, 90.0, 5.0) var turn_step: float = 30.0
@export_range(15.0, 180.0, 5.0) var turn_speed: float = 75.0

@onready var origin := get_parent() as XROrigin3D
@onready var head: XRCamera3D = $"../XRCamera3D"
@onready var body: CharacterBody3D = $"../VRBody"
@onready var teleport: VRTeleport = $Teleport

var forward := Vector3.FORWARD
var _turn_needs_center := true
var hand_gestures := VRHandGestures.new()


func _ready() -> void:
	body.top_level = true
	if floor_spawn != null:
		origin.global_position.y = floor_spawn.global_position.y
	body.global_position = origin.global_position
	
	teleport.preparar(origin, head, body, left_controller)


func _physics_process(delta: float) -> void:
	# Si das un paso físico, la cápsula intenta situarse bajo el visor.
	var room_motion := (head.global_position - body.global_position).slide(Vector3.UP)
	if room_motion.length_squared() > 0.000001:
		body.move_and_collide(room_motion)
	
	var menu_open := right_hand_menu != null and right_hand_menu.is_visible_in_tree()
	hand_gestures.sample(menu_open)

	if hand_gestures.right_active:
		_turn_needs_center = true
		hand_gestures.apply_turn(origin, head)
	else:
		_update_turn(delta)

	var asignacion := Controls.asignacion_mando("alternar_teletransporte")
	var usando_mano := hand_gestures.left_active
	if asignacion.get("mano") == "derecha":
		usando_mano = hand_gestures.right_active

	var en_teleport: bool
	if hand_gestures.apuntando or hand_gestures.confirmar_salto:
		en_teleport = teleport.actualizar_mano(hand_gestures)
	else:
		en_teleport = teleport.actualizar(menu_open, usando_mano)

	# La dirección de la mirada se proyecta sobre el suelo.
	var facing := (-head.global_basis.z).slide(Vector3.UP)
	if facing.length_squared() > 0.001:
		forward = facing.normalized()
	var right := forward.cross(Vector3.UP)

	var stick := Vector2.ZERO
	if hand_gestures.left_active:
		if hand_gestures.walking:
			stick.y = 1.0
	elif not menu_open and not en_teleport:
		var mando := Controls.mando_para("caminar", origin)
		if mando != null and mando.get_is_active():
			stick = mando.get_vector2(Controls.entrada_mando("caminar"))

	var strength := clampf(inverse_lerp(dead_zone, 1.0, stick.length()), 0.0, 1.0)
	stick = stick.normalized() * strength

	var motion := (right * stick.x + forward * stick.y) * walk_speed
	body.velocity.x = motion.x
	body.velocity.z = motion.z
	body.velocity.y += body.get_gravity().y * delta

	# El origen XR recibe solo el desplazamiento permitido por las colisiones.
	var before := body.global_position
	body.move_and_slide()
	origin.global_position += body.global_position - before


func _update_turn(delta: float) -> void:
	var mando := Controls.mando_para("girar", origin)
	if mando == null or not mando.get_is_active():
		_turn_needs_center = true
		return

	if right_hand_menu != null and right_hand_menu.is_visible_in_tree():
		_turn_needs_center = true
		return

	var stick := mando.get_vector2(Controls.entrada_mando("girar"))
	if stick.length() <= 0.25:
		_turn_needs_center = false
		return

	if _turn_needs_center or absf(stick.x) <= absf(stick.y):
		return

	var degrees: float
	if turn_mode == TurnMode.PASOS:
		if absf(stick.x) < 0.7:
			return
		degrees = turn_step
		_turn_needs_center = true
	else:
		var strength := clampf(inverse_lerp(0.25, 1.0, absf(stick.x)), 0.0, 1.0)
		degrees = turn_speed * strength * delta

	# Giramos alrededor de los ojos aunque estés a un lado de tu zona de juego.
	var pivot := head.global_position
	origin.global_rotate(Vector3.UP, -signf(stick.x) * deg_to_rad(degrees))
	origin.global_position += pivot - head.global_position

	if turn_mode == TurnMode.PASOS:
		origin.reset_physics_interpolation()
