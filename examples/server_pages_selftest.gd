extends Node

## The workbench's Console theme (no literal colour) and its server pages (GSWorkbenchServerView).
## Run: godot --headless --path . res://examples/server_pages_selftest.tscn

const SECTIONS := 2
const CHECKS := 10
const BASE := "user://server_pages_selftest"

var _passed := 0
var _failed := 0
var _section_count := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_clean()
	_test_theme_tokens()
	_test_server_view()
	_clean()
	print("\n%d sections, %d passed, %d failed" % [_section_count, _passed, _failed])
	if _section_count != SECTIONS or _passed + _failed != CHECKS:
		print("ERROR: %d sections, %d checks ran; expected %d and %d." % [_section_count, _passed + _failed, SECTIONS, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


func _w(rel: String, text: String) -> void:
	var path := BASE.path_join(rel)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _clean() -> void:
	_rm(BASE)


func _rm(dir: String) -> void:
	for sub: String in DirAccess.get_directories_at(dir):
		_rm(dir.path_join(sub))
	for file: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)


func _section(title: String) -> void:
	_section_count += 1
	print("\n== %s ==" % title)


func _check(condition: bool, what: String) -> void:
	if condition:
		_passed += 1
		print("   ok   %s" % what)
	else:
		_failed += 1
		print("  FAIL  %s" % what)


func _test_theme_tokens() -> void:
	_section("the workbench draws only from the theme")
	var literal := RegEx.create_from_string("Color\\s*\\(\\s*[0-9.\"]|Color\\.[A-Z_]{3,}|Color8\\(|Color\\.html")
	var found := PackedStringArray()
	var dir := "res://addons/gs_workbench"
	for file: String in DirAccess.get_files_at(dir):
		if not file.ends_with(".gd"):
			continue
		var lines := FileAccess.get_file_as_string(dir.path_join(file)).split("\n")
		for i: int in lines.size():
			for m: RegExMatch in literal.search_all(lines[i]):
				if m.get_string() != "Color.TRANSPARENT":
					found.append("%s:%d" % [file, i + 1])
	_check(found.is_empty(), "no hardcoded colour: %s" % ", ".join(found))


func _test_server_view() -> void:
	_section("server pages: settings, actions and what stays visible")
	_clean()
	_w("addons/gs-npc/server_rules/server.yml", "score_limit: 30\nfriendly_fire: false\n")
	var rules := GSProfileSet.create("gs-npc", "mygame", "server_rules", [
		GSProfileSet.field("score_limit", "int", 10, {"min": 1, "max": 100}),
		GSProfileSet.field("friendly_fire", "bool", false),
	])
	rules.roots = PackedStringArray([BASE])
	rules.override_prefix = "wbt"
	var api := GSWorkbenchApi.new()
	api.runtime.save_root = BASE
	api.add_set(rules)
	var log := GSActivityLog.new()
	add_child(log)
	var view := GSWorkbenchServerView.new()
	view.setup(api, GSWorkbenchApi.TOKEN_ACTOR, log)
	add_child(view)
	_check(view.server_kinds() == ["server_rules"], "a server_ set is on the Settings page")
	view.apply_settings({"Rules/score_limit": 50})
	var req := {"op": "get", "kind": "server_rules", "id": "server"}
	_check(api.handle(GSWorkbenchApi.TOKEN_ACTOR, req).value["values"]["score_limit"] == 50, "apply writes through the api")
	_check(log.count(GSActivityLog.APPLIED) == 1 and log.count(GSActivityLog.PENDING) == 0, "and is logged as applied")
	view.apply_settings({"Rules/score_limit": 5000})
	_check(log.count(GSActivityLog.REFUSED) == 1, "a refused value stays in the log")
	var ran: Array = []
	view.set_actions([{"id": "kick", "label": "Kick", "args": ["target", "reason"]},
		{"id": "bot_add", "label": "Add bot"}, {"id": "changemap", "label": "Change map", "args": ["map"]}],
		func(id: String, args: Dictionary) -> Variant:
			ran.append([id, args])
			return null)
	view.set_players([{"id": 1, "name": "ann"}])
	view.set_maps(["ctf_a", "ctf_b"], "ctf_a")
	view.run_action("bot_add", {})
	_check(ran == [["bot_add", {}]] and log.count(GSActivityLog.PENDING) == 1, "a remote action stays pending")
	view.report("you may not add bots", true)
	_check(log.count(GSActivityLog.PENDING) == 0 and log.count(GSActivityLog.REFUSED) == 2, "until its refusal resolves it")
	view._on_roster_action("kick", {"id": 1, "name": "ann"})
	_check(ran.size() == 2 and ran[1][1].get("target") == "ann", "a roster action names its player")
	view.show_page("Match")
	_check(view.page() == "Match", "pages switch")
	view.free()
	log.free()
	var over: GSWorkbenchOverlay = GSWorkbenchOverlay.create(api, GSWorkbenchApi.TOKEN_ACTOR)
	add_child(over)
	over.add_actions([{"id": "bot_add", "label": "Add bot"}], func(_i: String, _a: Dictionary) -> Variant: return null)
	over.show_server(true)
	over.show_action_result("no such map", true)
	_check(over.server.visible and over.activity.count(GSActivityLog.REFUSED) == 1, "the overlay shows the pages and keeps refusals")
	over.free()
