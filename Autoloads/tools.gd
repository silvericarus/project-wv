extends Node

signal changed_mode(mode: int)

enum Mode{
	NONE = -1,
	CREATION = 0,
	EDITION = 1,
	DELETION = 2
}

var active_mode: Mode = Mode.NONE

func select_mode(mode: int) -> void:
	if not Mode.values().has(mode):
		push_warning("Unknown tool mode: %d" % mode)
		return
	
	if mode == active_mode:
		return
	
	active_mode = mode as Mode
	changed_mode.emit(active_mode)
