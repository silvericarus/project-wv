class_name VRTeleport
extends Node3D

@export_range(1.0, 30.0, 0.5) var alcance := 10.0
@export var grupo_suelo: StringName = &"suelo_teleport"
@export var depurar_destino := false

const MUESTRAS_BORDE := 8
const MARGEN_PIES := 0.012
const COLOR_VALIDO := Color(0.25, 0.95, 0.78)
const COLOR_INVALIDO := Color(1.0, 0.35, 0.18)

var activo := false
var _origen: XROrigin3D
var _ojos: XRCamera3D
var _cuerpo: CharacterBody3D
var _mando: XRController3D
var _forma: CollisionShape3D
var _capsula: CapsuleShape3D
var _espacio_libre := PhysicsShapeQueryParameters3D.new()
var _omitir: Array[RID] = []
var _xr := XRServer.find_interface("OpenXR") as OpenXRInterface

var _antes_modo := true
var _antes_confirmar := true
var _rayo: MeshInstance3D
var _halo: MeshInstance3D
var _indicador: Label3D
var _material_rayo := StandardMaterial3D.new()
var _malla_raiz_csg := RID()
var _superficies_csg: Dictionary[int, TriangleMesh] = {}
var _zona := PhysicsShapeQueryParameters3D.new()


func preparar(origen: XROrigin3D, ojos: XRCamera3D, cuerpo: CharacterBody3D, mando: XRController3D) -> void:
	_origen = origen
	_ojos = ojos
	_cuerpo = cuerpo
	_mando = mando
	_forma = cuerpo.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if _forma == null or not _forma.shape is CapsuleShape3D or _mando == null:
		push_error("Teleport necesita el mando izquierdo y VRBody/CollisionShape3D con una cápsula.")
		return
	_capsula = _forma.shape.duplicate() as CapsuleShape3D
	_omitir.assign([cuerpo.get_rid()])
	_espacio_libre.exclude = _omitir
	_espacio_libre.shape = _capsula
	var sonda := SphereShape3D.new()
	sonda.radius = 0.004
	_zona.shape = sonda
	_zona.collide_with_areas = true
	_zona.collide_with_bodies = false
	_crear_visuales()


func _crear_visuales() -> void:
	var tubo := CylinderMesh.new()
	tubo.top_radius = 0.004
	tubo.bottom_radius = 0.004
	tubo.height = 1.0
	tubo.radial_segments = 8
	_material_rayo.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_rayo = MeshInstance3D.new()
	_rayo.mesh = tubo
	_rayo.material_override = _material_rayo
	_rayo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_rayo)

	var aro := TorusMesh.new()
	aro.inner_radius = _capsula.radius * 0.78
	aro.outer_radius = _capsula.radius
	var material_halo := StandardMaterial3D.new()
	material_halo.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material_halo.albedo_color = COLOR_VALIDO
	_halo = MeshInstance3D.new()
	_halo.mesh = aro
	_halo.material_override = material_halo
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_halo)

	_indicador = Label3D.new()
	_indicador.text = "TELETRANSPORTE"
	_indicador.font_size = 32
	_indicador.pixel_size = 0.0012
	_indicador.no_depth_test = true
	_indicador.position = Vector3(0, 0.24, -1.0)
	_ojos.add_child(_indicador)
	_indicador.hide()
	_ocultar_destino()


func _ocultar_destino() -> void:
	_rayo.hide()
	_halo.hide()


func _con_foco() -> bool:
	return _xr != null and _xr.is_initialized() and _xr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED


# Llamar después del giro y antes de leer el stick de marcha.
# Devuelve true cuando el modo seleccionado consume la locomoción del mando.
func actualizar(menu_abierto: bool, usando_mano: bool) -> bool:
	if _indicador == null:
		return false
	
	_mando = Controls.mando_para("alternar_teletransporte", _origen)
	var mando_confirmar := Controls.mando_para("confirmar_teletransporte", _origen)
	
	if usando_mano or menu_abierto or not _con_foco() or _mando == null or not _mando.get_is_active():
		_antes_modo = true
		_antes_confirmar = true
		_indicador.hide()
		_ocultar_destino()
		return activo and not usando_mano

	var modo_pulsado := _mando.is_button_pressed(
		Controls.entrada_mando("alternar_teletransporte")
	)
	var confirmar_pulsado := (
		mando_confirmar != null
		and mando_confirmar.get_is_active()
		and mando_confirmar.is_button_pressed(
			Controls.entrada_mando("confirmar_teletransporte")
		)
	)
	var cambia := modo_pulsado and not _antes_modo
	var viaja := confirmar_pulsado and not _antes_confirmar
	_antes_modo = modo_pulsado
	_antes_confirmar = confirmar_pulsado
	if cambia:
		activo = not activo
		viaja = false
	_indicador.visible = activo
	if not activo:
		_ocultar_destino()
		return false

	var tracker := XRServer.get_tracker(_mando.tracker) as XRControllerTracker
	var pose := tracker.get_pose(&"aim") if tracker != null else null
	if pose == null or not pose.has_tracking_data or pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE:
		_antes_confirmar = true
		_ocultar_destino()
		return true

	var puntero := _origen.global_transform * pose.get_adjusted_transform()
	_apuntar(puntero.origin, -puntero.basis.z.normalized(), viaja)
	return true


func actualizar_mano(gestos: VRHandGestures) -> bool:
	if _indicador == null:
		return false

	_antes_modo = true
	_antes_confirmar = true
	_indicador.visible = gestos.apuntando

	var marco := _origen.global_transform * XRServer.get_reference_frame()
	var desde := marco * (gestos.punta * XRServer.world_scale)
	var hacia := (marco.basis * gestos.direccion).normalized()

	# Para viajar, el halo tenía que estar visible y el destino seguir siendo válido.
	_apuntar(desde, hacia, gestos.confirmar_salto and _halo.visible)

	if gestos.confirmar_salto:
		_ocultar_destino()
	return true


func _impacto(desde: Vector3, hasta: Vector3, mascara: int = 0xFFFFFFFF) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(desde, hasta, mascara, _omitir)
	q.hit_from_inside = true
	return _cuerpo.get_world_3d().direct_space_state.intersect_ray(q)


func _en_grupo(nodo: Node) -> bool:
	while nodo != null:
		if nodo.is_in_group(grupo_suelo):
			return true
		nodo = nodo.get_parent()
	return false


func _impacto_marcado(hit: Dictionary) -> bool:
	var objeto := hit.collider as Node
	if _en_grupo(objeto):
		return true
	if objeto is CollisionObject3D:
		var cuerpo := objeto as CollisionObject3D
		var propietario := cuerpo.shape_find_owner(hit.shape)
		return _en_grupo(cuerpo.shape_owner_get_owner(propietario) as Node)
	if objeto is CSGShape3D:
		return _cara_csg_marcada(objeto as CSGShape3D, hit.position, hit.normal)
	return false


func _cara_csg_marcada(raiz: CSGShape3D, punto: Vector3, normal: Vector3) -> bool:
	# La física combina todas las piezas en un solo collider. Identificamos
	# la superficie marcada por su geometría en el punto real del impacto.
	if raiz.get_base() != _malla_raiz_csg:
		_malla_raiz_csg = raiz.get_base()
		_superficies_csg.clear()
	for nodo in get_tree().get_nodes_in_group(grupo_suelo):
		var pieza := nodo as CSGShape3D
		if pieza == null or not raiz.is_ancestor_of(pieza):
			continue
		var rama := pieza
		while rama != null and rama != raiz and rama.visible:
			rama = rama.get_parent() as CSGShape3D
		if rama != raiz:
			continue
		var id := pieza.get_instance_id()
		if not _superficies_csg.has(id):
			_superficies_csg[id] = _superficie_de_pieza(pieza)
		var malla := _superficies_csg[id]
		if malla == null:
			continue
		var desde := pieza.to_local(punto + normal * 0.002)
		var hasta := pieza.to_local(punto - normal * 0.002)
		var cara := malla.intersect_segment(desde, hasta)
		if cara.is_empty():
			cara = malla.intersect_segment(hasta, desde)
		if not cara.is_empty():
			var normal_mundo := pieza.global_basis.inverse().transposed() * (cara.normal as Vector3)
			if absf(normal_mundo.normalized().dot(normal)) > 0.985:
				return true
	return false


func _superficie_de_pieza(pieza: CSGShape3D) -> TriangleMesh:
	var copia := pieza.duplicate(0) as CSGShape3D
	if _preparar_geometria(pieza, copia):
		# Un CSGPolygon3D extruido por una ruta puede depender de un Path3D
		# exterior. Resuelve esa ruta en el árbol real al calcular la malla.
		copia.top_level = true
		copia.transform = pieza.global_transform
		add_child(copia)
	var forma := copia.bake_collision_shape()
	copia.free()
	if forma == null:
		return null
	var caras := forma.get_faces()
	if caras.is_empty():
		return null
	var superficie := TriangleMesh.new()
	superficie.create_from_faces(caras)
	return superficie


func _preparar_geometria(original: CSGShape3D, copia: CSGShape3D) -> bool:
	copia.use_collision = false
	copia.layers = 0
	var necesita_arbol := false
	if original is CSGPolygon3D and original.mode == CSGPolygon3D.MODE_PATH:
		var ruta := original.get_node_or_null(original.path_node) as Path3D
		if ruta != null:
			(copia as CSGPolygon3D).path_node = ruta.get_path()
			necesita_arbol = true
	var fuentes := original.get_children()
	var hijos := copia.get_children()
	for i in hijos.size():
		var hijo := hijos[i]
		if hijo is CSGShape3D:
			var fuente := fuentes[i] as CSGShape3D
			if _preparar_geometria(fuente, hijo):
				necesita_arbol = true
		else:
			hijo.free()
	return necesita_arbol


func _zona_marcada(punto: Vector3) -> bool:
	# Un Area3D puede autorizar el suelo sólido que coincide con su volumen.
	_zona.transform = Transform3D(Basis.IDENTITY, punto)
	for zona in _cuerpo.get_world_3d().direct_space_state.intersect_shape(_zona, 128):
		if _impacto_marcado(zona):
			return true
	return false


func _motivo_suelo(hit: Dictionary) -> String:
	if hit.is_empty():
		return "sin impacto físico dentro del alcance"
	if (hit.normal as Vector3).y < cos(_cuerpo.floor_max_angle):
		return "pared o pendiente excesiva"
	if not _impacto_marcado(hit) and not _zona_marcada(hit.position):
		return "la superficie alcanzada no pertenece a " + str(grupo_suelo)
	return ""


func _apuntar(desde: Vector3, direccion: Vector3, viaja: bool) -> void:
	# Un mando al otro lado de una pared tampoco puede apuntar a través de ella.
	if _ojos.global_position.distance_squared_to(desde) > 0.000001 and not _impacto(_ojos.global_position, desde).is_empty():
		_ocultar_destino()
		return
	var fin := desde + direccion * alcance
	var hit := _impacto(desde, fin)
	if not hit.is_empty():
		fin = hit.position
	var superficie := _forma.shape as CapsuleShape3D
	var motivo := _motivo_suelo(hit)
	var destino := fin
	var normal := Vector3.UP
	if motivo.is_empty():
		normal = hit.normal
		if superficie == null or _forma.disabled:
			motivo = "cápsula del jugador desactivada o ausente"
		else:
			destino.y += MARGEN_PIES + superficie.radius * (1.0 / normal.y - 1.0)
			if not _hay_espacio(destino):
				motivo = "la cápsula no cabe en el destino"
			elif not _hay_apoyo(fin, normal):
				motivo = "falta suelo físico bajo los pies; revisa el borde y la máscara de VRBody"
	var valido := motivo.is_empty()

	var longitud := desde.distance_to(fin)
	_rayo.visible = longitud > 0.001
	if _rayo.visible:
		var eje := Basis(Quaternion(Vector3.UP, direccion))
		_rayo.global_transform = Transform3D(eje.scaled_local(Vector3(1, longitud, 1)), (desde + fin) * 0.5)
		_material_rayo.albedo_color = COLOR_VALIDO if valido else COLOR_INVALIDO

	_halo.visible = valido
	if valido:
		_halo.global_transform = Transform3D(Basis(Quaternion(Vector3.UP, normal)), fin + normal * 0.018)
		if viaja:
			_saltar(destino)
			_ocultar_destino()


func _hay_espacio(pies: Vector3) -> bool:
	var actual := _forma.shape as CapsuleShape3D
	if _forma.disabled or actual == null:
		return false
	var prueba := _forma.global_transform
	prueba.origin += pies - _cuerpo.global_position
	var altura_ojos := _ojos.global_position.y - _cuerpo.global_position.y
	var altura := maxf(actual.height, altura_ojos + 0.10)
	_capsula.radius = actual.radius
	_capsula.height = altura
	prueba.origin.y += (altura - actual.height) * 0.5
	_espacio_libre.transform = prueba
	_espacio_libre.collision_mask = _cuerpo.collision_mask
	return _cuerpo.get_world_3d().direct_space_state.intersect_shape(_espacio_libre, 1).is_empty()


func _hay_apoyo(centro: Vector3, normal: Vector3) -> bool:
	# Comprueba el contorno para descartar bordes, huecos y plataformas estrechas.
	for i in MUESTRAS_BORDE + 1:
		var angulo := TAU * i / MUESTRAS_BORDE
		var offset := Vector3(cos(angulo), 0, sin(angulo)) * _capsula.radius
		if i == MUESTRAS_BORDE:
			offset = Vector3.ZERO
		offset.y = -(normal.x * offset.x + normal.z * offset.z) / normal.y
		var punto := centro + offset
		var hit := _impacto(punto + Vector3.UP * 0.08, punto - Vector3.UP * 0.08, _cuerpo.collision_mask)
		if hit.is_empty() or (hit.normal as Vector3).y < cos(_cuerpo.floor_max_angle):
			return false
	return true


func _saltar(pies: Vector3) -> void:
	var desplazamiento := pies - _cuerpo.global_position
	# La cabeza puede estar apartada del centro físico de la habitación.
	desplazamiento.x = pies.x - _ojos.global_position.x
	desplazamiento.z = pies.z - _ojos.global_position.z
	_cuerpo.global_position = pies
	_origen.global_position += desplazamiento
	_cuerpo.velocity = Vector3.ZERO
	_cuerpo.reset_physics_interpolation()
	_origen.reset_physics_interpolation()


func _exit_tree() -> void:
	if is_instance_valid(_indicador):
		_indicador.queue_free()
