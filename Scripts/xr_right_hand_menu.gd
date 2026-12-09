extends Node3D

signal mode_selected(mode: int)

@export var right_controller: XRController3D
@export var right_hand: XRNode3D
@export var camera: XRCamera3D
@export var toggle_action: StringName = &"by_button"
@export var hand_offset: Vector3 = Vector3(0.0, 0.18, 0.0)

@onready var display: MeshInstance3D = $Display
@onready var menu_viewport: SubViewport = $MenuViewport
@onready var origen_xr := get_parent() as XROrigin3D
@onready var _buttons: Array[Button] = [
	$MenuViewport/UI/Layout/Modes/Creation,
	$MenuViewport/UI/Layout/Modes/Edition,
	$MenuViewport/UI/Layout/Modes/Deletion,
]
@onready var active_mode_label: Label = $MenuViewport/UI/Layout/ActiveMode

var _opened: bool = false
var _openxr: OpenXRInterface
var _navigation_index: int = 0
var _navigation_latched: bool = true
var selected_mode: int = -1

func _session_focused() -> bool:
	return _openxr != null and _openxr.is_initialized() and _openxr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED


func _get_right_anchor() -> Node3D:
	if Controls.gestos_experimentales and right_hand != null:
		var hand_tracker := XRServer.get_tracker(right_hand.tracker) as XRHandTracker
		if hand_tracker != null and hand_tracker.has_tracking_data and right_hand.get_has_tracking_data():
			var optical := hand_tracker.hand_tracking_source == XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
			if get_parent().has_method("_has_hand_data"):
				optical = bool(get_parent().call("_has_hand_data", right_hand))
			if optical:
				return right_hand

	if right_controller.get_is_active() and right_controller.get_has_tracking_data():
		return right_controller
	return null


func _focus_current() -> void:
	if visible and _navigation_index < _buttons.size():
		_buttons[_navigation_index].grab_focus()


func _choose_mode(mode: int) -> void:
	if mode < 0 or mode >= _buttons.size():
		return

	selected_mode = mode
	_navigation_index = mode

	for index in range(_buttons.size()):
		_buttons[index].set_pressed_no_signal(index == mode)

	active_mode_label.text = "Modo activo: " + _buttons[mode].text
	_focus_current()
	mode_selected.emit(mode)


func _poll_navigation(axis: Vector2) -> void:
	if absf(axis.y) <= 0.25:
		_navigation_latched = false
		return

	if _navigation_latched or absf(axis.y) < 0.65 or _buttons.is_empty():
		return

	_navigation_latched = true
	var direction := -1 if axis.y > 0.0 else 1
	_navigation_index = posmod(_navigation_index + direction, _buttons.size())
	_focus_current()


func _refresh_menu() -> void:
	var anchor := _get_right_anchor()
	visible = _opened and _session_focused() and anchor != null
	menu_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if visible else SubViewport.UPDATE_DISABLED
	if not visible:
		return

	global_position = anchor.global_position + camera.global_basis.orthonormalized() * hand_offset
	var toward_camera := camera.global_position - global_position
	if toward_camera.length_squared() > 0.000001:
		var up := Vector3.UP
		if absf(toward_camera.normalized().dot(up)) > 0.98:
			up = camera.global_basis.z
		look_at(camera.global_position, up, true)


func _on_button_pressed(boton: StringName, emisor: XRController3D) -> void:
	if not _session_focused():
		return

	if _coincide("abrir_cerrar_menu", boton, emisor):
		_opened = not _opened
		_navigation_latched = true
		_refresh_menu()
		if visible:
			_focus_current.call_deferred()
	elif visible and _coincide("confirmar_menu", boton, emisor):
		_choose_mode(_navigation_index)


func _ready() -> void:
	hide()
	if right_controller == null or camera == null:
		push_error("Asigna Right Controller y Camera en RightHandMenu.")
		set_process(false)
		return

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_texture = menu_viewport.get_texture()
	display.material_override = material

	mode_selected.connect(Tools.select_mode)
	
	for index in range(_buttons.size()):
		_buttons[index].pressed.connect(_choose_mode.bind(index))

	_openxr = XRServer.find_interface("OpenXR") as OpenXRInterface
	for nodo in origen_xr.get_children():
		if nodo is XRController3D:
			nodo.button_pressed.connect(_on_button_pressed.bind(nodo))
	_refresh_menu()


func _process(_delta: float) -> void:
	_refresh_menu()
	if not visible:
		return

	var mando := Controls.mando_para("navegar_menu", origen_xr)
	if mando != null and mando.get_is_active() and mando.get_has_tracking_data():
		_poll_navigation(mando.get_vector2(Controls.entrada_mando("navegar_menu")))

func _coincide(accion: String, boton: StringName, emisor: XRController3D) -> bool:
	return (
		emisor == Controls.mando_para(accion, origen_xr)
		and boton == Controls.entrada_mando(accion)
	)
