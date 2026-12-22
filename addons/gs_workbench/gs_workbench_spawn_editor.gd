class_name GSWorkbenchSpawnEditor
extends Node3D

## Point-and-click spawn authoring: aim, click to add, select, move, turn, edit, delete. Every edit goes through [GSWorkbenchApi] into the `spawn` profile of [member map_id] and is saved at once.
##
## Duck-typed to gs-spawn: points are plain Dictionaries in the override entry format (pos, yaw, team, kind, enabled, weight, tags).

const KIND := "spawn"
const PICK_RADIUS := 1.2
## Marker colours, all derived from the Console palette: hues are turned round its accent.
static var TEAM_COLORS: Array[Color] = [_turn(0.38), GSUiTheme.CONSOLE_DANGER, GSUiTheme.CONSOLE_ACCENT,
	GSUiTheme.CONSOLE_GOOD, _turn(0.57), _turn(0.23), _turn(-0.07), _turn(0.5), GSUiTheme.CONSOLE_TEXT_DIM]
static var SELECTED_COLOR: Color = _turn(0.59)


## The accent with its hue turned by [param by] of a full circle, at full strength.
static func _turn(by: float) -> Color:
	var a := GSUiTheme.CONSOLE_ACCENT
	return Color.from_hsv(wrapf(a.h + by, 0.0, 1.0), 0.75, a.v)
const KIND_FLAG := "flag"
const MAX_TEAMS := 8
const KIND_WEAPON := "weapon_spawn"
const KIND_ZONE := "map_zone"
const Gizmo := preload("gs_workbench_spawn_gizmo.gd")

signal changed(id: String)
signal selected_changed(id: String)
## The profile kind being edited changed (W): the host reloads the points shown.
signal profile_kind_changed(kind: String)

var api: GSWorkbenchApi
var actor: Variant
var map_id := ""
## The profile kind written: "spawn" (player spawns and flags) or "weapon_spawn" (a weapon that respawns on the map).
var profile_kind := KIND
## Weapon ids W lets you place; empty keeps the editor on player spawns.
var weapon_ids: Array = []
## The weapon a click places in weapon mode; [ and ] step through [member weapon_ids].
var place_weapon := ""
## Zone names Z lets you place (a game's own vocabulary); empty keeps zones off.
var zone_ids: Array = []
## The zone a click places in zone mode; [ and ] step through [member zone_ids].
var place_zone := ""
## The extent of a placed zone; - and = shrink and grow it (and the selected zone).
var place_size := Vector3(4.0, 3.0, 4.0)
## (from: Vector3, dir: Vector3) -> Dictionary {position, normal} or {}; the game supplies its physics ray.
var ray_fn: Callable
var camera: Camera3D
var selected := ""
## How many teams the mode plays; T cycles a point's team through none and 1..team_count.
var team_count := 2
## What a click places: "" for a player spawn, "flag" for a flag stand.
var place_kind := ""
## The team a placed point gets; flags need one.
var place_team := 1
## The team a placed player spawn gets: 0 is a random (any team) spawn. Key 0 sets it, keys 1..team_count set it with [member place_team].
var spawn_team := 0
## Aim at the middle of the viewport (the crosshair) instead of the cursor: for a game that keeps the mouse captured.
var aim_centre := false
## id -> entry, everything shown (map points merged with the saved overrides).
var points: Dictionary = {}

var _next := 1
var _gizmos: Dictionary = {}
## Steps of {id, before, after} (an entry, or null for absent); [method undo] walks back, [method redo] forward. A new edit clears the redo side.
var _undo_steps: Array = []
var _redo_steps: Array = []
## How many steps are kept; 0 keeps all.
var history_limit := 0
## Markers are drawn at full strength up to this many metres from [member camera] and are gone at [member fade_to]; a [member fade_to] of 0 never fades. The selected marker never fades.
var fade_from := 30.0
var fade_to := 60.0


## Loads [param shown], an Array of {id, pos, yaw, team, enabled, weight, tags} (the map's points with overrides applied).
func load_points(shown: Array) -> void:
	points.clear()
	for e: Variant in shown:
		var d: Dictionary = (e as Dictionary).duplicate(true)
		points[str(d["id"])] = d
		d.erase("id")
	_rebuild()


## Adds an authored point at [param pos]; returns its id, or "" when the write was refused.
func add_point(pos: Vector3, yaw := 0.0, team := "", kind := "") -> String:
	if kind == KIND_FLAG:
		return add_flag(pos, int(team) if team.is_valid_int() else place_team, yaw)
	return _add(pos, yaw, team, kind)


## Places a team's flag stand, moving the one that team already has: a team owns exactly one. Returns the id, or "".
func add_flag(pos: Vector3, team: int, yaw := 0.0) -> String:
	if team < 1 or team > MAX_TEAMS:
		return ""
	for id: String in points:
		var e: Dictionary = points[id]
		if str(e.get("kind", "")) == KIND_FLAG and str(e.get("team", "")) == str(team):
			if not move_point(id, pos):
				return ""
			select(id)
			return id
	return _add(pos, yaw, str(team), KIND_FLAG)


## The flag stand of [param team], or "".
func flag_of(team: int) -> String:
	for id: String in points:
		var e: Dictionary = points[id]
		if str(e.get("kind", "")) == KIND_FLAG and str(e.get("team", "")) == str(team):
			return id
	return ""


func _add(pos: Vector3, yaw: float, team: String, kind: String) -> String:
	var id := "auth_%d" % _next
	while points.has(id):
		_next += 1
		id = "auth_%d" % _next
	var entry := {"pos": _vec(pos), "yaw": yaw, "team": team, "enabled": true, "weight": 1.0, "tags": []}
	if profile_kind == KIND_WEAPON:
		if place_weapon.is_empty():
			return ""
		entry = {"pos": _vec(pos), "yaw": yaw, "weapon": place_weapon, "enabled": true, "respawn_sec": 20.0}
	elif profile_kind == KIND_ZONE:
		if place_zone.is_empty():
			return ""
		entry = {"pos": _vec(pos), "yaw": yaw, "zone": place_zone, "size": _vec(place_size), "number": 0.0, "track": 0, "enabled": true}
	elif kind != "":
		entry["kind"] = kind
	if not _write(id, entry).ok:
		return ""
	points[id] = entry
	_record(id, null, entry)
	select(id)
	_rebuild()
	return id


## Moves a point; true when stored.
func move_point(id: String, pos: Vector3) -> bool:
	return edit(id, "pos", _vec(pos))


## Sets one entry key (yaw, team, enabled, weight, tags, pos).
func edit(id: String, key: String, value: Variant) -> bool:
	if not points.has(id):
		return false
	var entry: Dictionary = (points[id] as Dictionary).duplicate(true)
	entry[key] = value
	if not _write(id, entry).ok:
		return false
	_record(id, points[id], entry)
	points[id] = entry
	_rebuild()
	return true


## Deletes a point: a map point is marked removed, so the override survives a map reload.
func delete_point(id: String) -> bool:
	if not points.has(id):
		return false
	if not _write(id, {"removed": true}).ok:
		return false
	_record(id, points[id], null)
	points.erase(id)
	if selected == id:
		select("")
	_rebuild()
	return true


## Steps back one edit; false when there is none or the write was refused.
func undo() -> bool:
	return _step(_undo_steps, _redo_steps, "before")


## Redoes the edit [method undo] took back.
func redo() -> bool:
	return _step(_redo_steps, _undo_steps, "after")


func can_undo() -> bool:
	return not _undo_steps.is_empty()


func can_redo() -> bool:
	return not _redo_steps.is_empty()


func _record(id: String, before: Variant, after: Variant) -> void:
	_undo_steps.append({"id": id, "before": before.duplicate(true) if before != null else null, "after": after.duplicate(true) if after != null else null})
	_redo_steps.clear()
	if history_limit > 0 and _undo_steps.size() > history_limit:
		_undo_steps.pop_front()


func _step(from: Array, to: Array, side: String) -> bool:
	if from.is_empty():
		return false
	var step: Dictionary = from.back()
	var id: String = step["id"]
	var entry: Variant = step[side]
	var res := _write(id, {"removed": true} if entry == null else entry)
	if not res.ok:
		return false
	from.pop_back()
	to.append(step)
	if entry == null:
		points.erase(id)
		if selected == id:
			select("")
	else:
		points[id] = (entry as Dictionary).duplicate(true)
	_rebuild()
	return true


func select(id: String) -> void:
	if selected == id:
		return
	selected = id
	_rebuild()
	selected_changed.emit(id)


## The id of the point nearest the ray within [constant PICK_RADIUS], or "".
func pick(from: Vector3, dir: Vector3) -> String:
	var best := ""
	var best_d := PICK_RADIUS
	for id: String in points:
		var p := _pos(points[id])
		var d := _ray_distance(from, dir.normalized(), p + Vector3.UP * 0.9)
		if d < best_d:
			best_d = d
			best = id
	return best


## What a click at the aim does: select a point under it, else add one facing away from the camera.
func click(from: Vector3, dir: Vector3) -> String:
	var hit := pick(from, dir)
	if not hit.is_empty():
		select(hit)
		return hit
	if not ray_fn.is_valid():
		return ""
	var r: Dictionary = ray_fn.call(from, dir)
	if r.is_empty():
		return ""
	var flat := Vector3(dir.x, 0.0, dir.z)
	var yaw := atan2(-flat.x, -flat.z) if flat.length() > 0.01 else 0.0
	var team := str(place_team) if place_kind == KIND_FLAG else (str(spawn_team) if spawn_team > 0 else "")
	return add_point(r["position"], yaw, team, place_kind)


func _unhandled_input(event: InputEvent) -> void:
	if camera == null:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var m := get_viewport().get_visible_rect().size / 2.0 if aim_centre else (event as InputEventMouseButton).position
		click(camera.project_ray_origin(m), camera.project_ray_normal(m))
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and (event as InputEventKey).ctrl_pressed:
		var code := (event as InputEventKey).keycode
		if code == KEY_Z and not (event as InputEventKey).shift_pressed:
			undo()
		elif code == KEY_Y or code == KEY_Z:
			redo()
	elif event is InputEventKey and event.pressed:
		_tool_key((event as InputEventKey).keycode)
		if not selected.is_empty():
			_key((event as InputEventKey).keycode)


## Keys that choose what the next click places: F toggles player spawn and flag stand, 1..8 pick the team, 0 a random spawn.
func _tool_key(code: Key) -> void:
	if code == KEY_W and not weapon_ids.is_empty():
		set_profile_kind(KIND if profile_kind == KIND_WEAPON else KIND_WEAPON)
	elif code == KEY_Z and not zone_ids.is_empty():
		set_profile_kind(KIND if profile_kind == KIND_ZONE else KIND_ZONE)
	elif profile_kind == KIND_ZONE:
		_zone_key(code)
	elif profile_kind == KIND_WEAPON:
		_weapon_key(code)
	elif code == KEY_F:
		place_kind = "" if place_kind == KIND_FLAG else KIND_FLAG
	elif code == KEY_0:
		spawn_team = 0
	elif code >= KEY_1 and code <= KEY_8 and code - KEY_1 + 1 <= team_count:
		place_team = code - KEY_1 + 1
		spawn_team = place_team


## Switches between player spawns and map weapons; the host reloads the points through [signal profile_kind_changed].
func set_profile_kind(kind: String) -> void:
	if kind == profile_kind or (kind == KIND_WEAPON and weapon_ids.is_empty()) or (kind == KIND_ZONE and zone_ids.is_empty()):
		return
	profile_kind = kind
	if kind == KIND_WEAPON and place_weapon.is_empty():
		place_weapon = str(weapon_ids[0])
	if kind == KIND_ZONE and place_zone.is_empty():
		place_zone = str(zone_ids[0])
	select("")
	profile_kind_changed.emit(kind)


## [ and ] step the weapon a click places.
func _weapon_key(code: Key) -> void:
	var step := -1 if code == KEY_BRACKETLEFT else (1 if code == KEY_BRACKETRIGHT else 0)
	if step != 0 and not weapon_ids.is_empty():
		place_weapon = str(weapon_ids[posmod(weapon_ids.find(place_weapon) + step, weapon_ids.size())])


## [ and ] step the zone a click places; - and = resize what a click places, and the selected zone.
func _zone_key(code: Key) -> void:
	var step := -1 if code == KEY_BRACKETLEFT else (1 if code == KEY_BRACKETRIGHT else 0)
	if step != 0:
		place_zone = str(zone_ids[posmod(zone_ids.find(place_zone) + step, zone_ids.size())])
		if points.has(selected):
			edit(selected, "zone", place_zone)
		return
	var grow := 1.0 if code == KEY_EQUAL else (-1.0 if code == KEY_MINUS else 0.0)
	if grow == 0.0:
		return
	place_size = (place_size + Vector3.ONE * grow).max(Vector3.ONE)
	if points.has(selected):
		var cur: Array = (points[selected] as Dictionary).get("size", _vec(place_size))
		edit(selected, "size", _vec((Vector3(float(cur[0]), float(cur[1]), float(cur[2])) + Vector3.ONE * grow).max(Vector3.ONE)))


func _key(code: Key) -> void:
	var e: Dictionary = points[selected]
	match code:
		KEY_DELETE, KEY_X:
			delete_point(selected)
		KEY_Q:
			edit(selected, "yaw", float(e.get("yaw", 0.0)) + deg_to_rad(15.0))
		KEY_E:
			edit(selected, "yaw", float(e.get("yaw", 0.0)) - deg_to_rad(15.0))
		KEY_T:
			var teams := [""]
			for t in team_count:
				teams.append(str(t + 1))
			var next: String = teams[(teams.find(str(e.get("team", ""))) + 1) % teams.size()]
			if str(e.get("kind", "")) == KIND_FLAG and next == "":
				next = "1"
			edit(selected, "team", next)
		KEY_G:
			edit(selected, "kind", "" if str(e.get("kind", "")) == KIND_FLAG else KIND_FLAG)
		KEY_V:
			edit(selected, "enabled", not bool(e.get("enabled", true)))
		KEY_BRACKETLEFT:
			edit(selected, "weight", maxf(float(e.get("weight", 1.0)) - 0.5, 0.0))
		KEY_BRACKETRIGHT:
			edit(selected, "weight", float(e.get("weight", 1.0)) + 0.5)
		KEY_M:
			if ray_fn.is_valid() and camera != null:
				var c := get_viewport().get_visible_rect().size / 2.0
				var r: Dictionary = ray_fn.call(camera.project_ray_origin(c), camera.project_ray_normal(c))
				if not r.is_empty():
					move_point(selected, r["position"])


func _write(id: String, entry: Dictionary) -> GSResult:
	if api == null:
		return GSResult.fail(GSError.CODE_INVALID, "no api")
	var listed := api.handle(actor, {"op": "list", "kind": profile_kind})
	if not listed.ok:
		return listed
	if not (listed.value["ids"] as Array).has(map_id):
		var made := api.handle(actor, {"op": "add", "kind": profile_kind, "id": map_id, "key": "", "value": {}})
		if not made.ok:
			return made
	var res := api.handle(actor, {"op": "set", "kind": profile_kind, "id": map_id, "key": "points.%s" % id, "value": entry})
	if not res.ok:
		return res
	var saved := api.handle(actor, {"op": "save", "kind": profile_kind, "id": map_id, "key": "", "value": null})
	if saved.ok:
		changed.emit(id)
	return saved


func _rebuild() -> void:
	for g: Node in _gizmos.values():
		remove_child(g)
		g.queue_free()
	_gizmos.clear()
	for id: String in points:
		var g := _gizmo(id, points[id])
		add_child(g)
		_gizmos[id] = g


func _gizmo(id: String, e: Dictionary) -> Node3D:
	var root := Gizmo.new()
	root.position = _pos(e)
	root.rotation.y = float(e.get("yaw", 0.0))
	var sel := id == selected
	var on := 1.0 if bool(e.get("enabled", true)) else 0.35
	var flag := str(e.get("kind", "")) == KIND_FLAG
	if flag:
		_flag_gizmo(root, e, _color(e), on)
	elif profile_kind == KIND_WEAPON:
		_weapon_gizmo(root, e, on)
	elif profile_kind == KIND_ZONE:
		_zone_gizmo(root, e, sel, on)
	else:
		_spawn_gizmo(root, e, _color(e), on)
	if sel:
		var radius := 1.95 if flag else maxf(0.7, root.extent.x)
		root.lines(Gizmo.ring(radius, 0.05), SELECTED_COLOR, 1.0)
		root.lines(Gizmo.ring(radius + 0.08, 0.05), SELECTED_COLOR, 1.0)
	_fade(id, root)
	return root


## A spawn point: a player-sized outline, an arrow for the way it faces and its team.
func _spawn_gizmo(root: Gizmo, e: Dictionary, color: Color, on: float) -> void:
	var shape := Gizmo.ring(0.35, 0.05)
	shape.append_array(Gizmo.ring(0.35, 1.8))
	for side: Vector3 in [Vector3(0.35, 0, 0), Vector3(-0.35, 0, 0), Vector3(0, 0, 0.35), Vector3(0, 0, -0.35)]:
		shape.append_array(PackedVector3Array([side + Vector3.UP * 0.05, side + Vector3.UP * 1.8]))
	var tip := Vector3(0, 1.0, -1.1)
	for from: Vector3 in [Vector3(0, 1.0, -0.35), Vector3(-0.25, 1.0, -0.75), Vector3(0.25, 1.0, -0.75), Vector3(0, 1.25, -0.75)]:
		shape.append_array(PackedVector3Array([from, tip]))
	root.lines(shape, color, on)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.35
	cyl.bottom_radius = 0.35
	cyl.height = 1.75
	root.solid(cyl, Vector3(0, 0.925, 0), color, 0.1 * on)
	var team := str(e.get("team", ""))
	_name_tag(root, "Spawn" if team.is_empty() else "Spawn T%s" % team, 2.1, color, on)


func _flag_gizmo(root: Gizmo, e: Dictionary, color: Color, on: float) -> void:
	root.extent = Vector3(1.8, 1.5, 1.8)
	root.centre = Vector3(0, 1.5, 0)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.05
	cyl.bottom_radius = 0.05
	cyl.height = 3.0
	root.solid(cyl, Vector3(0, 1.5, 0), color, on)
	var box := BoxMesh.new()
	box.size = Vector3(0.05, 0.8, 1.2)
	root.solid(box, Vector3(0, 2.5, -0.6), color, 0.85 * on)
	root.lines(Gizmo.ring(1.8, 0.05), color, on)
	_name_tag(root, "Flag T%s" % str(e.get("team", "")), 3.3, color, on)


## A weapon point: a flat plinth with the weapon's id above it.
func _weapon_gizmo(root: Gizmo, e: Dictionary, on: float) -> void:
	root.extent = Vector3(0.45, 0.4, 0.3)
	root.centre = Vector3(0, 0.4, 0)
	var color := TEAM_COLORS[7]
	var box := BoxMesh.new()
	box.size = Vector3(0.9, 0.12, 0.35)
	root.solid(box, Vector3(0, 0.3, 0), color, 0.3 * on)
	root.lines(Gizmo.box_edges(AABB(Vector3(-0.45, 0.24, -0.175), box.size)), color, on)
	_name_tag(root, str(e.get("weapon", "")), 0.7, color, on)


## A zone: the edges of its extent, a faint fill and its name above.
func _zone_gizmo(root: Gizmo, e: Dictionary, sel: bool, on: float) -> void:
	var sz: Array = e.get("size", _vec(place_size))
	var mesh := BoxMesh.new()
	mesh.size = Vector3(float(sz[0]), float(sz[1]), float(sz[2]))
	root.extent = mesh.size / 2.0
	root.centre = Vector3(0, mesh.size.y / 2.0, 0)
	var color := SELECTED_COLOR if sel else TEAM_COLORS[6]
	root.solid(mesh, root.centre, color, 0.07 * on)
	root.lines(Gizmo.box_edges(AABB(root.centre - root.extent, mesh.size)), color, on)
	_name_tag(root, str(e.get("zone", "")), mesh.size.y + 0.4, color, on)


func _name_tag(root: Gizmo, text: String, height: float, color: Color, on: float) -> void:
	root.name_tag(text if on == 1.0 else "%s (off)" % text, height, color, on)


func _process(_delta: float) -> void:
	if camera == null or not is_visible_in_tree():
		return
	for id: String in _gizmos:
		_fade(id, _gizmos[id] as Gizmo)


## The selected marker never fades.
func _fade(id: String, gizmo: Gizmo) -> void:
	if camera != null and camera.is_inside_tree():
		var eye := camera.global_position
		if is_inside_tree():
			eye = global_transform.affine_inverse() * eye
		gizmo.fade(eye, fade_from, 0.0 if id == selected else fade_to)


func _color(e: Dictionary) -> Color:
	var t := str(e.get("team", ""))
	return TEAM_COLORS[0] if t.is_empty() else TEAM_COLORS[clampi(int(t), 1, TEAM_COLORS.size() - 1)]


static func _vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func _pos(e: Dictionary) -> Vector3:
	var p: Array = e.get("pos", [0, 0, 0])
	return Vector3(float(p[0]), float(p[1]), float(p[2]))


static func _ray_distance(from: Vector3, dir: Vector3, p: Vector3) -> float:
	var t := maxf((p - from).dot(dir), 0.0)
	return p.distance_to(from + dir * t)
