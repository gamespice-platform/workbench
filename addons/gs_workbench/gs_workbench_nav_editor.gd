class_name GSWorkbenchNavEditor
extends Node3D

## A map's navigation graph in the world, and editing it: the points around the camera, their links and marks,
## with the same operations as the `nav_*` console commands (gs-npc `GSNpcNavTools`). The graph lives on the
## server; this holds only the packed window it was last sent, and GameSpice Sim (`GSSimNavEdit`) draws and
## picks it in one call each. [member editing] off shows the graph and takes no input.
##
## Keys: click select; N add at the aim; C connect and V disconnect the selected point and the aimed one; X or
## Delete remove; P path; K check; 1-7 toggle an attribute; Ctrl+Z undo; Ctrl+S save.

## The order the attribute keys 1-7 follow; bit n of a point's flags is entry n of gs-npc's `Flag`.
const ATTRIBUTES := {"crouch": 1, "jump": 2, "avoid": 4, "stop": 8, "walk": 16, "door": 32, "nohide": 64}
const PICK_RADIUS := 0.6
const LOG_LINES := 8

## A console line a reply carried.
signal said(line: String)

## (req: Dictionary) -> int: send a workbench request to the server; its seq (the remote client's `request`).
var send_fn: Callable
## Null follows the viewport's camera.
var camera: Camera3D
## (from: Vector3, dir: Vector3) -> Dictionary {position, normal} or {}; where N puts a point. Unset, a physics ray.
var ray_fn: Callable
## Aim at the middle of the viewport instead of the cursor, for a game that keeps the mouse captured.
var aim_centre := false
## Whether keys and clicks edit; off, the graph is only drawn.
var editing := false:
	set(value):
		editing = value
		if _panel != null:
			_panel.visible = value
## How far round the camera the graph is asked for, in metres.
var reach := 30.0
## Seconds between asking again while nothing was edited.
var refresh_sec := 1.0

var _tool: Object = null
var _blob := PackedByteArray()
var _selected := Vector3.INF
var _window_seq := -1
var _seqs: Dictionary = {}
var _mesh := MeshInstance3D.new()
var _panel: CanvasLayer = null
var _status: Label = null
var _log: Label = null
var _lines := PackedStringArray()
var _timer := Timer.new()
var _total := 0
var _unsaved := false


func _ready() -> void:
	if ClassDB.class_exists(&"GSSimNavEdit"):
		_tool = ClassDB.instantiate(&"GSSimNavEdit")

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.no_depth_test = true
	_mesh.material_override = material
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh.top_level = true
	add_child(_mesh)
	_build_panel()
	_timer.wait_time = refresh_sec
	_timer.autostart = true
	_timer.timeout.connect(refresh)
	add_child(_timer)

	if _tool == null:
		_say("Drawing and editing need GameSpice Sim 171 or newer.")


## Asks the server for the graph round the camera, unless a request is still out.
func refresh() -> void:
	var eye := _eye()

	if eye == null or _tool == null or not send_fn.is_valid() or _window_seq >= 0 or not is_visible_in_tree():
		return

	_window_seq = _send("window", [_vec(eye.global_position), "range=%d" % int(reach)])


## The answer to request [param seq], as the remote client's `replied` gives it; others are ignored.
func handle_reply(seq: int, reply: Dictionary) -> void:
	if not _seqs.has(seq):
		return

	var verb: String = _seqs[seq]
	var _had := _seqs.erase(seq)

	if seq == _window_seq:
		_window_seq = -1

	if not reply.get("ok", false):
		_say(str((reply.get("error", {}) as Dictionary).get("message", "Refused.")))
		return

	var got: Dictionary = reply.get("value", {})

	if got.has("blob"):
		_blob = Marshalls.base64_to_raw(str(got["blob"]))
		_total = int(got.get("total", 0))
		_unsaved = bool(got.get("unsaved", false))
		_draw_window()
		return

	for line: Variant in got.get("lines", []):
		_say(str(line))

	if verb != "window":
		_window_seq = -1
		refresh()


## The server refused request [param seq] (the remote client's `refused`).
func handle_refused(seq: int, message: String) -> void:
	if not _seqs.has(seq):
		return

	var _had := _seqs.erase(seq)

	if seq == _window_seq:
		_window_seq = -1

	_say(message)


## Runs `nav_<verb>` on the server with [param args].
func run(verb: String, args: Array = []) -> void:
	if send_fn.is_valid():
		var _seq := _send(verb, args)


## The point under the ray, or [constant Vector3.INF].
func pick(from: Vector3, dir: Vector3) -> Vector3:
	if _tool == null or _blob.is_empty():
		return Vector3.INF

	var i: int = _tool.call(&"pick", _blob, from, dir, PICK_RADIUS)

	if i < 0:
		return Vector3.INF

	var points: PackedVector3Array = _tool.call(&"window_points", _blob)
	return points[i]


## Selects the point at [param at] ([constant Vector3.INF] for none).
func select(at: Vector3) -> void:
	_selected = at
	_draw_window()


# hot-script: menu the navigation editor and its setup, run on a key or a request
func selected() -> Vector3:
	return _selected


## Marks the selected point with [param attribute], or takes the mark off if it has it.
func toggle(attribute: String) -> void:
	var i := _index_of(_selected)

	if i < 0 or not ATTRIBUTES.has(attribute):
		_say("Select a point first.")
		return

	var flags: PackedInt32Array = _tool.call(&"window_flags", _blob)
	run("unmark" if flags[i] & int(ATTRIBUTES[attribute]) != 0 else "mark", [attribute, _vec(_selected)])


func _unhandled_input(event: InputEvent) -> void:
	var eye := _eye()

	if not editing or eye == null or not is_visible_in_tree():
		return

	var click := event as InputEventMouseButton

	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		var m := get_viewport().get_visible_rect().size / 2.0 if aim_centre else click.position
		select(pick(eye.project_ray_origin(m), eye.project_ray_normal(m)))
		get_viewport().set_input_as_handled()
		return

	var key := event as InputEventKey

	if key != null and key.pressed and not key.echo and _key(key):
		get_viewport().set_input_as_handled()


func _key(key: InputEventKey) -> bool:
	if key.ctrl_pressed:
		match key.keycode:
			KEY_Z:
				run("undo")
			KEY_S:
				run("save")
			_:
				return false

		return true

	var m := get_viewport().get_visible_rect().size / 2.0 if aim_centre else get_viewport().get_mouse_position()
	var eye := _eye()
	var from := eye.project_ray_origin(m)
	var dir := eye.project_ray_normal(m)

	match key.keycode:
		KEY_N:
			var hit: Dictionary = ray_fn.call(from, dir) if ray_fn.is_valid() else _ray(from, dir)

			if hit.is_empty():
				_say("Aim at the ground to add a point.")
			else:
				run("add", [_vec(hit["position"])])
				_selected = hit["position"]
		KEY_C, KEY_V, KEY_P:
			var other := pick(from, dir)
			var verb := "connect" if key.keycode == KEY_C else ("disconnect" if key.keycode == KEY_V else "path")

			if _selected == Vector3.INF or other == Vector3.INF:
				_say("Select a point, then aim at the other one.")
			else:
				run(verb, [_vec(_selected), _vec(other)])
		KEY_X, KEY_DELETE:
			if _selected == Vector3.INF:
				_say("Select a point first.")
			else:
				run("remove", [_vec(_selected)])
				_selected = Vector3.INF
		KEY_K:
			run("check")
		_:
			var n := int(key.keycode) - KEY_1

			if n < 0 or n >= ATTRIBUTES.size():
				return false

			toggle(ATTRIBUTES.keys()[n])

	return true


func _eye() -> Camera3D:
	return camera if camera != null else get_viewport().get_camera_3d()


func _ray(from: Vector3, dir: Vector3) -> Dictionary:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 200.0))


func _send(verb: String, args: Array) -> int:
	var seq: int = send_fn.call({"op": "nav", "verb": verb, "args": args})
	_seqs[seq] = verb
	return seq


func _index_of(at: Vector3) -> int:
	if _tool == null or _blob.is_empty() or at == Vector3.INF:
		return -1

	var points: PackedVector3Array = _tool.call(&"window_points", _blob)

	for i in points.size():
		if points[i].distance_squared_to(at) < 0.01:
			return i

	return -1


func _draw_window() -> void:
	if _tool == null or _blob.is_empty():
		return

	var picked := PackedInt32Array()
	var i := _index_of(_selected)

	if i >= 0:
		var _added := picked.append(i)

	var palette := PackedColorArray([GSUiTheme.CONSOLE_ACCENT, _turn(0.57), GSUiTheme.CONSOLE_DANGER,
		GSUiTheme.CONSOLE_TEXT_DIM, _turn(0.23)])
	var got: Dictionary = _tool.call(&"lines", _blob, picked, palette)
	var verts: PackedVector3Array = got["verts"]
	var mesh: ArrayMesh = null

	if not verts.is_empty():
		var arrays := []
		var _size := arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_COLOR] = got["colours"]
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)

	_mesh.mesh = mesh

	if _status != null:
		var shown: PackedVector3Array = _tool.call(&"window_points", _blob)
		_status.text = "%d of %d points%s%s" % [shown.size(), _total, ", one selected" if i >= 0 else "",
			", unsaved edits" if _unsaved else ""]


func _say(line: String) -> void:
	_lines.append(line)

	if _lines.size() > LOG_LINES:
		_lines = _lines.slice(_lines.size() - LOG_LINES)

	if _log != null:
		_log.text = "\n".join(_lines)

	said.emit(line)


func _build_panel() -> void:
	var look := GSUiTheme.console()
	_panel = CanvasLayer.new()
	_panel.layer = 60
	_panel.visible = editing
	add_child(_panel)

	var plate := PanelContainer.new()
	plate.add_theme_stylebox_override("panel", GSEditorStyle.plate(look))
	plate.position = Vector2(16, 80)
	plate.custom_minimum_size = Vector2(380, 0)
	_panel.add_child(plate)

	var column := VBoxContainer.new()
	plate.add_child(column)

	var title := PanelContainer.new()
	title.add_theme_stylebox_override("panel", GSEditorStyle.header(look))
	title.add_child(GSEditorStyle.text("Navigation", GSUiTheme.CONSOLE_TEXT, look.font_size + 2))
	column.add_child(title)

	_status = GSEditorStyle.text("Waiting for the graph", GSUiTheme.CONSOLE_ACCENT)
	column.add_child(_status)

	var buttons := HFlowContainer.new()
	column.add_child(buttons)

	for verb: String in ["save", "undo", "check", "info", "load", "rebuild"]:
		var button := GSEditorStyle.button(look, verb.capitalize())
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(run.bind(verb))
		buttons.add_child(button)

	var help := GSEditorStyle.text("Click select. N add, C connect, V disconnect, X remove, P path, K check.\n"
		+ "1-7 " + ", ".join(ATTRIBUTES.keys()) + ". Ctrl+Z undo, Ctrl+S save.", GSUiTheme.CONSOLE_TEXT_DIM, look.font_size - 2)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(help)

	_log = GSEditorStyle.text("", GSUiTheme.CONSOLE_TEXT, look.font_size - 2)
	_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_log)


## The accent with its hue turned by [param by] of a full circle.
static func _turn(by: float) -> Color:
	var a := GSUiTheme.CONSOLE_ACCENT
	return Color.from_hsv(wrapf(a.h + by, 0.0, 1.0), 0.75, a.v)


static func _vec(v: Vector3) -> String:
	return "%.3f,%.3f,%.3f" % [v.x, v.y, v.z]
