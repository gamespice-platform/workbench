extends Node
## The spawn editor: team and random placement (spawn_team, keys 0..8, the crosshair aim) and the markers' distance fade.
## Run: godot --headless --path . res://examples/spawn_team_selftest.tscn

const CHECKS := 10
const BASE := "user://spawn_team_selftest"

var _passed := 0
var _failed := 0


func _check(ok: bool, what: String) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: ", what)


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var s := GSProfileSet.create("gs_spawn", "mygame", "spawn", [GSProfileSet.field("points", "dict", {})])
	s.roots = PackedStringArray([BASE])
	var api := GSWorkbenchApi.new()
	api.runtime.save_root = BASE
	api.add_set(s)
	var ed: GSWorkbenchSpawnEditor = GSWorkbenchSpawnEditor.new()
	add_child(ed)
	ed.api = api
	ed.actor = GSWorkbenchApi.TOKEN_ACTOR
	ed.map_id = "arena_a"
	ed.ray_fn = func(from: Vector3, dir: Vector3) -> Dictionary: return {"position": from + dir.normalized() * 10.0, "normal": Vector3.UP}
	ed.load_points([])
	var rnd: String = ed.click(Vector3(40, 0, 40), Vector3.FORWARD)
	_check(rnd != "" and str(ed.points[rnd].get("team", "")) == "", "with spawn_team 0 a click places a random (teamless) spawn")
	ed._tool_key(KEY_2)
	var t2: String = ed.click(Vector3(60, 0, 60), Vector3.FORWARD)
	_check(t2 != "" and str(ed.points[t2]["team"]) == "2" and ed.spawn_team == 2 and ed.place_team == 2, "key 2 makes a click place a team 2 spawn")
	ed._tool_key(KEY_0)
	_check(ed.spawn_team == 0, "key 0 goes back to random spawns")
	_check(not ed.aim_centre, "the editor aims at the cursor unless the host asks for the crosshair")
	_test_fade(ed)
	ed.actor = "guest"
	api.permit = func(_a: Variant, _f: String) -> bool: return false
	_check(ed.click(Vector3(80, 0, 80), Vector3.FORWARD) == "", "an actor without the flag places nothing")
	print("spawn team: %d passed, %d failed" % [_passed, _failed])
	if _passed + _failed != CHECKS:
		printerr("ERROR: %d checks ran, expected %d" % [_passed + _failed, CHECKS])
		_failed += 1
	get_tree().quit(1 if _failed > 0 else 0)


func _test_fade(ed: GSWorkbenchSpawnEditor) -> void:
	var cam := Camera3D.new()
	add_child(cam)
	ed.camera = cam
	var id := str(ed._gizmos.keys()[0])
	var marker := ed._gizmos[id] as Node3D
	var tags := marker.find_children("*", "Label3D", true, false)
	_check(tags.size() == 1 and (tags[0] as Label3D).text.begins_with("Spawn"), "a marker is named")
	ed.selected = ""
	cam.position = marker.position + Vector3(0, 0, 10)
	ed._process(0.0)
	_check(marker.visible and marker.strength == 1.0, "a near marker is drawn at full strength")
	cam.position = marker.position + Vector3(0, 0.9, 45)
	ed._process(0.0)
	_check(marker.visible and marker.strength > 0.0 and marker.strength < 1.0 and (tags[0] as Label3D).modulate.a < 1.0, "a far marker fades")
	cam.position = marker.position + Vector3(0, 0, 500)
	ed._process(0.0)
	_check(not marker.visible, "and is gone further out")
	ed.selected = id
	ed._process(0.0)
	_check(marker.visible and marker.strength == 1.0, "the selected marker never fades")
	ed.camera = null
	cam.free()
