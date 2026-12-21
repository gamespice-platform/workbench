extends Node

## Saved edits come out of a later session's export, and an import into another server adds, saves and keeps them.
## Run: godot --headless --path . res://examples/export_saved_selftest.tscn

const CHECKS := 11
const BASE := "user://export_saved_selftest"
const OUT := "user://export_saved_selftest_out"

var _passed := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_line("gs-workbench saved-edit export self-test")
	_clean()
	_test_export_saved()
	_clean()
	_line("%d passed, %d failed" % [_passed, _failed])
	if _passed + _failed != CHECKS:
		_line("ERROR: %d checks ran; expected %d." % [_passed + _failed, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


## The solo-to-server round trip: edits saved in one session are exported in the next, and an import into a server without the map's file adds and saves it.
func _test_export_saved() -> void:
	var a := GSWorkbenchApi.TOKEN_ACTOR
	var api := _spawn_api("solo", true)
	var point := {"pos": [1.5, 2.0, -3.0], "yaw": 0.5, "team": "1", "enabled": true}
	_check(api.handle(a, _req("add", "spawn", "de_test", "", {})).ok, "a map's first spawn file is added")
	_check(api.handle(a, _req("set", "spawn", "de_test", "points.p1", point)).ok, "a point is placed")
	_check(api.handle(a, _req("save", "spawn", "de_test")).ok, "and saved")
	var again := _spawn_api("solo", false)
	var ex := GSWorkbenchExport.new(again)
	ex.root = OUT
	_check(ex.collect().is_empty(), "after a restart the default export has only session edits")
	ex.include_saved = true
	var _more := again.handle(a, _req("set", "spawn", "de_test", "points.p2", point))
	var done := ex.export_changes("saved")
	_check(done.ok and str(done.value["bundle"]).contains("p1:") and str(done.value["bundle"]).contains("p2:"), "include_saved exports the saved point and this session's")
	var zip := OUT.path_join("saved.zip")
	var server := _spawn_api("dedicated", true)
	server.write_limit = 1
	var forwarded: Array = []
	server.forward = func(req: Dictionary) -> void: forwarded.append(req["op"])
	var im := GSWorkbenchExport.new(server)
	im.save_imports = true
	var res := im.import_source(a, zip)
	_check(res.ok and res.value["applied"] == 2 and res.value["added"] == 1 and res.value["saved"] == 1, "the import adds the map, sets two whole points and saves, as one rate-limited write")
	_check(forwarded == ["add", "set", "set", "save"], "each write is still forwarded one by one")
	var after := _spawn_api("dedicated", false).handle(a, _req("get", "spawn", "de_test"))
	_check(after.ok and after.value["values"]["points"].get("p1") == point, "after a restart the server still has the point as placed")
	server.write_exempt["s"] = true
	server.permit = func(actor: Variant, _f: String) -> bool: return actor == "s"
	var many := true
	for i in 5:
		many = many and server.handle("s", _req("set", "spawn", "de_test", "points.p1", {"removed": true, "n": i})).ok
	_check(many, "an exempt actor is not rate limited")
	_check(im.import_source("s", zip).ok and not server.handle("s", _req("get", "spawn", "de_test")).value["values"]["points"]["p1"].has("removed"), "importing a point deleted on the server brings it back")
	_check(im.import_source("other", zip).error.code == GSError.CODE_FORBIDDEN, "an actor without the flag cannot import")


func _spawn_api(where: String, fresh: bool) -> GSWorkbenchApi:
	if fresh:
		_rm(BASE)
	var s := GSProfileSet.create("", "mygame", "spawn", [GSProfileSet.field("points", "dict", {})])
	s.roots = PackedStringArray([BASE.path_join(where)])
	s.override_prefix = "wbt"
	var api := GSWorkbenchApi.new()
	api.runtime.save_root = BASE.path_join(where)
	api.add_set(s)
	api.set_admin_token("s3cret")
	return api


func _req(op: String, kind: String = "npc", id: String = "zombie", key: String = "", value: Variant = null) -> Dictionary:
	return {"op": op, "kind": kind, "id": id, "key": key, "value": value}


func _rm(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_rm(dir.path_join(d))
	DirAccess.remove_absolute(dir)


func _check(condition: bool, what: String) -> void:
	if condition:
		_passed += 1
		_line("   ok   %s" % what)
	else:
		_failed += 1
		_line("  FAIL  %s" % what)


func _line(text: String) -> void:
	print(text)


func _clean() -> void:
	_rm(BASE)
	_rm(OUT)
