extends Node

const RUTA := "user://controles.cfg"


const PREDETERMINADOS := {
	"mandos": {
		"caminar":                 {"mano": "izquierda", "entrada": "primary"},
		"girar":                   {"mano": "derecha",   "entrada": "primary"},
		"alternar_teletransporte": {"mano": "izquierda", "entrada": "by_button"},
		"confirmar_teletransporte":{"mano": "izquierda", "entrada": "ax_button"},
		"abrir_cerrar_menu":       {"mano": "derecha",   "entrada": "by_button"},
		"navegar_menu":            {"mano": "derecha",   "entrada": "primary"},
		"confirmar_menu":          {"mano": "derecha",   "entrada": "ax_button"},
		"agarrar_izquierda":       {"mano": "izquierda", "entrada": "grip"},
		"agarrar_derecha":         {"mano": "derecha",   "entrada": "grip"},
	},
	"mano_izquierda": {
		"caminar": "pinza_pulgar_corazon",
		"apuntar_teletransporte": "pinza_pulgar_anular",
	},
}

var _personalizados := ConfigFile.new()

var gestos_experimentales: bool:
	get:
		return _personalizados.get_value(
			"experimental", "gestos_de_mano", false
		) == true


func _ready() -> void:
	if FileAccess.file_exists(RUTA):
		var error := _personalizados.load(RUTA)
		if error != OK:
			_personalizados.clear()
			push_warning("No se pudieron cargar los controles: " + error_string(error))


func entrada(modalidad: String, accion: String) -> StringName:
	var acciones: Dictionary = PREDETERMINADOS.get(modalidad, {})
	if not acciones.has(accion):
		push_error("Control desconocido: %s / %s" % [modalidad, accion])
		return &""

	var valor = _personalizados.get_value(modalidad, accion, acciones[accion])
	return StringName(valor) if valor is String else StringName(acciones[accion])


func reasignar(modalidad: String, accion: String, nueva_entrada: StringName) -> Error:
	var acciones: Dictionary = PREDETERMINADOS.get(modalidad, {})
	if not acciones.has(accion) or nueva_entrada == &"":
		return ERR_INVALID_PARAMETER

	# Guarda solo las diferencias respecto a los controles originales.
	if nueva_entrada == StringName(acciones[accion]):
		if _personalizados.has_section_key(modalidad, accion):
			_personalizados.erase_section_key(modalidad, accion)
	else:
		_personalizados.set_value(modalidad, accion, String(nueva_entrada))

	return _personalizados.save(RUTA)


func asignacion_mando(accion: String) -> Dictionary:
	var defaults: Dictionary = PREDETERMINADOS["mandos"]
	if not defaults.has(accion):
		push_error("Acción de mando desconocida: " + accion)
		return {}

	var base: Dictionary = defaults[accion]
	var valor: Variant = _personalizados.get_value("mandos", accion, {})

	if valor is Dictionary and valor.get("mano") in ["izquierda", "derecha"]:
		if valor.get("entrada") is String and not valor["entrada"].is_empty():
			return valor

	# Recupera botones que el jugador guardó con el primer autoload.
	var anterior := "mando_izquierdo" if base["mano"] == "izquierda" else "mando_derecho"
	var tecla: Variant = _personalizados.get_value(anterior, accion, base["entrada"])
	if tecla is String and not tecla.is_empty():
		return {"mano": base["mano"], "entrada": tecla}

	return base


func entrada_mando(accion: String) -> StringName:
	return StringName(asignacion_mando(accion).get("entrada", ""))


func mando_para(accion: String, origen: XROrigin3D) -> XRController3D:
	var datos := asignacion_mando(accion)
	if datos.is_empty() or origen == null:
		return null

	var ruta := "LeftHand" if datos["mano"] == "izquierda" else "RightHand"
	return origen.get_node_or_null(ruta) as XRController3D


func reasignar_mando(accion: String, mano: String, nombre: String) -> Error:
	if not PREDETERMINADOS["mandos"].has(accion):
		return ERR_INVALID_PARAMETER
	if mano not in ["izquierda", "derecha"] or nombre.is_empty():
		return ERR_INVALID_PARAMETER

	var respaldo := _personalizados.encode_to_text()
	var base: Dictionary = PREDETERMINADOS["mandos"][accion]
	var nuevo := {"mano": mano, "entrada": nombre}

	for seccion in ["mandos", "mando_izquierdo", "mando_derecho"]:
		if _personalizados.has_section_key(seccion, accion):
			_personalizados.erase_section_key(seccion, accion)

	if nuevo != base:
		_personalizados.set_value("mandos", accion, nuevo)

	var error := _personalizados.save(RUTA)
	if error != OK:
		_personalizados.clear()
		_personalizados.parse(respaldo)
	return error


func configurar_gestos_experimentales(activar: bool) -> Error:
	var anterior := gestos_experimentales
	if activar == anterior:
		return OK

	_personalizados.set_value("experimental", "gestos_de_mano", activar)
	var error := _personalizados.save(RUTA)
	if error != OK:
		_personalizados.set_value("experimental", "gestos_de_mano", anterior)
	return error
