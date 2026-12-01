extends Node
## Zone placement in the spawn editor: Z switches to the map_zone kind, [ ] pick the zone, - = resize.
## Run: godot --headless --path . res://examples/zone_edit_selftest.tscn

const CHECKS := 7
const BASE := "user://zone_edit_selftest"

var _passed := 0
var _failed := 0
var _switched := ""


func _check(ok: bool, what: String) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: ", what)


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var api := GSWorkbenchApi.new()
	api.runtime.save_root = BASE
	for kind in ["spawn", "map_zone"]:
		var s := GSProfileSet.create("gs_spawn", "mygame", kind, [GSProfileSet.field("points", "dict", {})])
		s.roots = PackedStringArray([BASE])
		api.add_set(s)
	var ed: GSWorkbenchSpawnEditor = GSWorkbenchSpawnEditor.new()
	add_child(ed)
	ed.api = api
	ed.actor = GSWorkbenchApi.TOKEN_ACTOR
	ed.map_id = "arena_a"
	ed.ray_fn = func(from: Vector3, dir: Vector3) -> Dictionary: return {"position": from + dir.normalized() * 10.0, "normal": Vector3.UP}
	ed.profile_kind_changed.connect(func(k: String) -> void: _switched = k)
	ed.load_points([])
	ed._tool_key(KEY_Z)
	_check(ed.profile_kind == "spawn", "Z does nothing when no zones are offered")
	ed.zone_ids = ["START", "END"]
	ed._tool_key(KEY_Z)
	_check(ed.profile_kind == "map_zone" and _switched == "map_zone" and ed.place_zone == "START", "Z switches to zones and picks the first")
	var id: String = ed.click(Vector3(40, 0, 40), Vector3.FORWARD)
	_check(id != "" and str(ed.points[id]["zone"]) == "START" and ed.points[id]["size"] == [4.0, 3.0, 4.0], "a click places the chosen zone at the default size")
	ed._tool_key(KEY_BRACKETRIGHT)
	_check(str(ed.points[id]["zone"]) == "END", "] retypes the selected zone")
	ed._tool_key(KEY_EQUAL)
	_check(ed.points[id]["size"] == [5.0, 4.0, 5.0], "= grows the selected zone")
	var w := api.handle(ed.actor, {"op": "get", "kind": "map_zone", "id": "arena_a", "key": "points", "value": null})
	_check(w.ok and str(w.value).contains("END"), "the zone is saved in the map_zone profile")
	var sp := api.handle(ed.actor, {"op": "list", "kind": "spawn"})
	_check(sp.ok and not (sp.value["ids"] as Array).has("arena_a"), "nothing is written to the spawn profile")
	print("zone edit: %d passed, %d failed" % [_passed, _failed])
	if _passed + _failed != CHECKS:
		printerr("ERROR: %d checks ran, expected %d" % [_passed + _failed, CHECKS])
		_failed += 1
	get_tree().quit(1 if _failed > 0 else 0)
