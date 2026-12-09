extends Node

var _openxr: OpenXRInterface


func _session_name(state: int) -> String:
	match state:
		OpenXRInterface.SESSION_STATE_FOCUSED:
			return "FOCUSED"
		OpenXRInterface.SESSION_STATE_VISIBLE:
			return "VISIBLE"
	return str(state)


func _ready() -> void:
	_openxr = XRServer.find_interface("OpenXR") as OpenXRInterface
	if _openxr == null or not _openxr.is_initialized():
		push_warning("XR diagnóstico: OpenXR no está inicializado.")
		set_process(false)
		return
