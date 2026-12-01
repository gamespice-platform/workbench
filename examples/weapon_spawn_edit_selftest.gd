extends Node
## Weapon spawn placement in the spawn editor: W switches to the weapon_spawn kind, [ and ] pick the weapon.
## Run: godot --headless --path . res://examples/weapon_spawn_edit_selftest.tscn

const CHECKS := 7
const BASE := "user://weapon_spawn_edit_selftest"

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
	for kind in ["spawn", "weapon_spawn"]:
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
	ed._tool_key(KEY_W)
	_check(ed.profile_kind == "spawn", "W does nothing when no weapons are offered")
	ed.weapon_ids = ["rifle", "pistol"]
	ed._tool_key(KEY_W)
	_check(ed.profile_kind == "weapon_spawn" and _switched == "weapon_spawn" and ed.place_weapon == "rifle", "W switches to weapons and picks the first")
	var id: String = ed.click(Vector3(40, 0, 40), Vector3.FORWARD)
	_check(id != "" and str(ed.points[id]["weapon"]) == "rifle" and float(ed.points[id]["respawn_sec"]) > 0.0, "a click places the chosen weapon with a respawn time")
	ed._tool_key(KEY_BRACKETRIGHT)
	var id2: String = ed.click(Vector3(60, 0, 60), Vector3.FORWARD)
	_check(id2 != "" and str(ed.points[id2]["weapon"]) == "pistol", "] steps to the next weapon")
	var w := api.handle(ed.actor, {"op": "get", "kind": "weapon_spawn", "id": "arena_a", "key": "points", "value": null})
	_check(w.ok and str(w.value).contains("pistol"), "the point is saved in the weapon_spawn profile")
	var sp := api.handle(ed.actor, {"op": "list", "kind": "spawn"})
	_check(sp.ok and not (sp.value["ids"] as Array).has("arena_a"), "nothing is written to the spawn profile")
	ed._tool_key(KEY_W)
	_check(ed.profile_kind == "spawn" and _switched == "spawn", "W again goes back to player spawns")
	print("weapon spawn edit: %d passed, %d failed" % [_passed, _failed])
	if _passed + _failed != CHECKS:
		printerr("ERROR: %d checks ran, expected %d" % [_passed + _failed, CHECKS])
		_failed += 1
	get_tree().quit(1 if _failed > 0 else 0)
