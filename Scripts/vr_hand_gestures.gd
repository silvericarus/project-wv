class_name VRHandGestures
extends RefCounted

# Umbrales de pinza en metros, medidos en el espacio de seguimiento.
const PINCH_CLOSE := 0.025
const PINCH_OPEN := 0.040
const INDEX_CLEARANCE := 0.040
const INDEX_STRAIGHT_DOT := 0.80

const TURN_GAIN := 1.0
const YAW_EPSILON := PI / 180.0
const UPRIGHT_ENTER := 0.82
const UPRIGHT_EXIT := 0.68

const THUMB := XRHandTracker.HAND_JOINT_THUMB_TIP
const INDEX_BASE := XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL
const INDEX_BEND := XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE
const INDEX_TIP := XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
const MIDDLE_TIP := XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP
const PINKY_BASE := XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL
const WRIST := XRHandTracker.HAND_JOINT_WRIST
const WALK_JOINTS := [THUMB, INDEX_BASE, INDEX_BEND, INDEX_TIP]
const TURN_JOINTS := [WRIST, INDEX_BASE, PINKY_BASE, INDEX_TIP, MIDDLE_TIP, THUMB]
const REQUIRED_FLAGS := (
	XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
	| XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED
)

const DEDOS := {
	&"pinza_pulgar_corazon": MIDDLE_TIP,
	&"pinza_pulgar_anular": XRHandTracker.HAND_JOINT_RING_FINGER_TIP,
	&"pinza_pulgar_menique": XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP,
}

var apuntando := false
var confirmar_salto := false
var punta := Vector3.ZERO
var direccion := Vector3.ZERO

var left_active := false
var right_active := false
var walking := false
var yaw_delta := 0.0

var _walk_armed := false
var _turn_armed := false
var _last_palm_axis := Vector3.ZERO
var _allow_unknown_source := false
var _xr := XRServer.find_interface("OpenXR") as OpenXRInterface

func _init() -> void:
	if _xr != null and _xr.is_initialized():
		var runtime := str(_xr.get_system_info().get(&"XRRuntimeName", "")).to_lower()
		# Meta Link puede proporcionar articulaciones ópticas con fuente UNKNOWN.
		_allow_unknown_source = runtime.contains("oculus") or runtime.contains("meta")


# Leer una vez por paso de física antes de procesar la locomoción.
func sample(menu_open: bool) -> void:
	if not Controls.gestos_experimentales:
		left_active = false
		right_active = false
		yaw_delta = 0.0
		_reset_walk()
		_reset_turn()
		return
	var left := XRServer.get_tracker(&"/user/hand_tracker/left") as XRHandTracker
	var right := XRServer.get_tracker(&"/user/hand_tracker/right") as XRHandTracker
	left_active = _using_hand(left)
	right_active = _using_hand(right)
	yaw_delta = 0.0
	confirmar_salto = false

	if menu_open or not _session_focused():
		_reset_walk()
		_reset_turn()
		return

	if left_active and _tracked(left, WALK_JOINTS):
		_update_walk(left)
	else:
		_reset_walk()

	if right_active and _tracked(right, TURN_JOINTS):
		_update_turn(right)
	else:
		_reset_turn()


func apply_turn(origin: XROrigin3D, head: XRCamera3D) -> void:
	if yaw_delta == 0.0:
		return
	var pivot := head.global_position
	origin.global_rotate(Vector3.UP, yaw_delta)
	origin.global_position += pivot - head.global_position


func _session_focused() -> bool:
	return (
		_xr != null and _xr.is_initialized()
		and _xr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED
	)


func _using_hand(hand: XRHandTracker) -> bool:
	if hand == null or not hand.has_tracking_data:
		return false
	match hand.hand_tracking_source:
		XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED:
			return true
		XRHandTracker.HAND_TRACKING_SOURCE_UNKNOWN:
			return _allow_unknown_source
	return false


func _tracked(hand: XRHandTracker, joints: Array) -> bool:
	for joint: XRHandTracker.HandJoint in joints:
		if (hand.get_hand_joint_flags(joint) & REQUIRED_FLAGS) != REQUIRED_FLAGS:
			return false
	return true


func _point(hand: XRHandTracker, joint: XRHandTracker.HandJoint) -> Vector3:
	return hand.get_hand_joint_transform(joint).origin


func _reset_walk() -> void:
	walking = false
	apuntando = false
	confirmar_salto = false
	_walk_armed = false


func _update_walk(hand: XRHandTracker) -> void:
	var marcha := Controls.entrada("mano_izquierda", "caminar")
	var salto := Controls.entrada("mano_izquierda", "apuntar_teletransporte")
	if not DEDOS.has(marcha) or not DEDOS.has(salto) or marcha == salto:
		_reset_walk()
		return

	var dedo_marcha: XRHandTracker.HandJoint = DEDOS[marcha]
	var dedo_salto: XRHandTracker.HandJoint = DEDOS[salto]
	if not _tracked(hand, [dedo_marcha, dedo_salto]):
		_reset_walk()
		return

	var thumb := _point(hand, THUMB)
	var base := _point(hand, INDEX_BASE)
	var bend := _point(hand, INDEX_BEND)
	punta = _point(hand, INDEX_TIP)
	direccion = (punta - base).normalized()

	var rectitud := (bend - base).normalized().dot((punta - bend).normalized())
	if rectitud < INDEX_STRAIGHT_DOT or thumb.distance_to(punta) <= INDEX_CLEARANCE:
		_reset_walk()
		return

	var distancia_marcha := thumb.distance_to(_point(hand, dedo_marcha))
	var distancia_salto := thumb.distance_to(_point(hand, dedo_salto))

	if apuntando:
		if distancia_salto >= PINCH_OPEN:
			confirmar_salto = true
			apuntando = false
		return

	if walking:
		if distancia_marcha >= PINCH_OPEN:
			walking = false
		return

	# Exige ver ambas pinzas abiertas antes de empezar otro gesto.
	if distancia_marcha >= PINCH_OPEN and distancia_salto >= PINCH_OPEN:
		_walk_armed = true
	elif _walk_armed:
		var pide_marcha := distancia_marcha <= PINCH_CLOSE
		var pide_salto := distancia_salto <= PINCH_CLOSE
		if pide_marcha or pide_salto:
			walking = pide_marcha and not pide_salto
			apuntando = pide_salto and not pide_marcha
			_walk_armed = false


func _reset_turn() -> void:
	_turn_armed = false
	_last_palm_axis = Vector3.ZERO


func _update_turn(hand: XRHandTracker) -> void:
	var wrist := _point(hand, WRIST)
	var index_base := _point(hand, INDEX_BASE)
	var pinky_base := _point(hand, PINKY_BASE)
	var palm := (index_base + pinky_base) * 0.5 - wrist
	if palm.length_squared() < 0.000001:
		_reset_turn()
		return

	var palm_up := palm.normalized()
	var up_amount := palm_up.dot(Vector3.UP)
	if up_amount < UPRIGHT_EXIT:
		_last_palm_axis = Vector3.ZERO
		_turn_armed = true
		return

	var index_tip := _point(hand, INDEX_TIP)
	var fingers_up := minf(
		(index_tip - wrist).y, (_point(hand, MIDDLE_TIP) - wrist).y
	) > palm.length() * 1.20
	if not fingers_up or _point(hand, THUMB).distance_to(index_tip) <= INDEX_CLEARANCE:
		_reset_turn()
		return

	if not _turn_armed or (_last_palm_axis == Vector3.ZERO and up_amount < UPRIGHT_ENTER):
		return

	# El giro del mundo no altera la dirección medida en el espacio físico.
	var normal := (index_base - pinky_base).normalized().cross(palm_up)
	var axis := normal.slide(Vector3.UP)
	if axis.length_squared() < 0.25:
		_reset_turn()
		return

	axis = axis.normalized()
	if _last_palm_axis == Vector3.ZERO:
		_last_palm_axis = axis
		return

	var angle := _last_palm_axis.signed_angle_to(axis, Vector3.UP)
	if absf(angle) > PI / 4.0:
		# Una discontinuidad entre dos lecturas exige volver a levantar la palma.
		_reset_turn()
	elif absf(angle) >= YAW_EPSILON:
		yaw_delta = angle * TURN_GAIN
		_last_palm_axis = axis
