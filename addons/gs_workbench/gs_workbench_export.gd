class_name GSWorkbenchExport
extends RefCounted

## "Export changes as defaults" and "Import": the tuning round trip.
## Export writes only changed values, one yml per profile in the repo's cfg/ layout (files, zip or text bundle);
## Import applies any of them through the api, so it is validated and permission-checked.

const CHANNEL := "workbench"
const ROOT := "user://workbench-export"
const BUNDLE_MARK := "# ---- file: "
const README_NAME := "README.txt"

var api: GSWorkbenchApi
## Optional Callable() -> {cvar name: value} of cvars changed from their shipped default, written to
## `game-cvars.yml` for pasting into the game's `game.yml` `cvars:` block.
var cvars_provider: Callable = Callable()
## Where exports go; tests point it elsewhere.
var root := ROOT
## Export also takes what was saved to this machine's server tier in earlier sessions. Leave off where the saved files are not this server's own (a client on somebody else's server).
var include_saved := false
## An import also saves each profile it touched, so it survives a restart. Needs the save flag.
var save_imports := false


func _init(p_api: GSWorkbenchApi) -> void:
	api = p_api


## The diff as {relative file path: yml text}; empty when nothing differs.
func collect() -> Dictionary:
	var files := {}
	for kind in api.kinds():
		var set: GSProfileSet = api.get_set(kind)
		for id in _changed_ids(set):
			var tree := _saved_tree(set, id)
			var paths: Dictionary = set.runtime_paths(id)
			for path in paths:
				var base := api.baseline_value(kind, id, path)
				if not _has_path(tree, String(path)) and base["found"] and _same(base["value"], paths[path]):
					continue
				_put(tree, String(path).split("."), paths[path])
			if tree.is_empty():
				continue
			var text: Variant = _emit(tree, 0)
			if text == null:
				GSLog.warn(CHANNEL, "export skipped a profile with an unwritable value", {"kind": kind, "id": id})
				continue
			files[_file_for(set, id)] = text
	if cvars_provider.is_valid():
		var cv: Variant = cvars_provider.call()
		if cv is Dictionary and not (cv as Dictionary).is_empty():
			var tree := {"cvars": cv}
			var text: Variant = _emit(tree, 0)
			if text != null:
				files["game-cvars.yml"] = text
	return files


## Writes the diff under `<root>/<timestamp>/` plus a zip beside it. Value: {dir, zip, files: [...], bundle}.
func export_changes(stamp: String = "") -> GSResult:
	var files := collect()
	if files.is_empty():
		return GSResult.fail(GSError.CODE_STATE, "no changes differ from the shipped defaults")
	if stamp.is_empty():
		stamp = Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var dir := root.path_join(stamp)
	files[README_NAME] = _readme(files.keys())
	for rel in files:
		var wrote := GSPaths.write_text(dir.path_join(rel), files[rel])
		if not wrote.ok:
			return wrote.wrap("exporting %s" % rel)
	var zip_path := dir + ".zip"
	var zipper := ZIPPacker.new()
	if zipper.open(zip_path) != OK:
		return GSResult.fail(GSError.CODE_IO, "cannot write %s" % zip_path)
	for rel in files:
		var _s := zipper.start_file(rel)
		var _w := zipper.write_file((files[rel] as String).to_utf8_buffer())
		var _c := zipper.close_file()
	var _z := zipper.close()
	GSWeb.sync_filesystem()
	GSLog.info(CHANNEL, "workbench changes exported", {"dir": dir, "files": files.size()})
	var names: Array = files.keys()
	names.sort()
	return GSResult.success({"dir": dir, "zip": zip_path, "files": names, "bundle": bundle(files)})


## One text for the clipboard: every file behind a `# ---- file: <path>` line.
static func bundle(files: Dictionary) -> String:
	var out := ""
	var names: Array = files.keys()
	names.sort()
	for rel in names:
		if rel == README_NAME:
			continue
		out += "%s%s\n%s" % [BUNDLE_MARK, rel, files[rel]]
		if not (files[rel] as String).ends_with("\n"):
			out += "\n"
	return out


## {relative path: text} from a bundle (see [method bundle]); a text with no marker is one file named "pasted.yml".
static func parse_bundle(text: String) -> Dictionary:
	var files := {}
	var name := ""
	var buf := ""
	for line in text.split("\n"):
		if line.begins_with(BUNDLE_MARK):
			if not name.is_empty():
				files[name] = buf
			name = line.substr(BUNDLE_MARK.length()).strip_edges()
			buf = ""
		else:
			buf += line + "\n"
	if name.is_empty():
		name = "pasted.yml"
	if not buf.strip_edges().is_empty():
		files[name] = buf
	return files


## {relative path: text} read from an export folder or zip; unreadable pieces are skipped.
static func read_package(path: String) -> GSResult:
	var files := {}
	if path.to_lower().ends_with(".zip"):
		var reader := ZIPReader.new()
		if reader.open(path) != OK:
			return GSResult.fail(GSError.CODE_IO, "cannot open %s" % path)
		for rel in reader.get_files():
			if not rel.ends_with("/"):
				files[rel] = reader.read_file(rel).get_string_from_utf8()
		reader.close()
		return GSResult.success(files)
	for rel in GSPaths.list_files_recursive(path):
		if not rel.ends_with(".yml") and not rel.ends_with(".txt"):
			continue
		var text := GSPaths.read_text(path.path_join(rel))
		if text.ok:
			files[rel] = text.value
	return GSResult.success(files)


## Applies files (as from [method read_package] or [method parse_bundle]) to the api as [param actor], as one write.
## Value: {applied: n, added: n, saved: n, skipped: [reasons]}. A profile the server lacks (a map's first spawn file) is added; a kind it lacks is skipped, not an error.
func import_files(actor: Variant, files: Dictionary) -> GSResult:
	var slot := api.begin_batch(actor)
	if not slot.ok:
		return slot
	var res := _import_all(actor, files)
	api.end_batch()
	return res


func _import_all(actor: Variant, files: Dictionary) -> GSResult:  # perf-lint: allow untyped_array (parsed yml)
	var total := {"applied": 0, "added": 0, "saved": 0, "skipped": []}
	var names: Array = files.keys()  # perf-lint: allow untyped_array (parsed yml)
	names.sort()
	for rel: String in names:
		if rel == "game-cvars.yml":
			total["skipped"].append("game-cvars.yml: cvars are edited in the console, not imported here")
		if rel == "game-cvars.yml" or not rel.ends_with(".yml"):
			continue
		var target := _target_of(rel)
		if target.is_empty():
			total["skipped"].append("%s: not a profile file under cfg/game or cfg/addons" % rel)
			continue
		var parsed := GSYaml.parse(files[rel], rel)
		if not parsed.ok:
			return parsed.wrap("importing %s" % rel)
		var tree: Dictionary = parsed.value if parsed.value is Dictionary else {}  # perf-lint: allow untyped_array (parsed yml)
		var res := _import_one(actor, rel, target["kind"], target["id"], tree, total)
		if not res.ok:
			return res
	GSLog.info(CHANNEL, "workbench defaults imported", {"applied": total["applied"], "added": total["added"], "saved": total["saved"], "skipped": total["skipped"].size()})
	return GSResult.success(total)


## Fails only on a refused permission; everything else is a line in `skipped`.
func _import_one(actor: Variant, rel: String, kind: String, id: String, tree: Dictionary, total: Dictionary) -> GSResult:  # perf-lint: allow untyped_array (parsed yml)
	var set: GSProfileSet = api.get_set(kind)
	var made := false
	if not set.has_id(id):
		var add := api.handle(actor, {"op": "add", "kind": kind, "id": id, "key": "", "value": {}})
		if not add.ok:
			return _skip(add, "%s: %s" % [rel, add.error.message], total)
		made = true
	var applied := 0
	var writes := _writes_of(set, id, tree)
	for path: String in writes:
		var res := api.handle(actor, {"op": "set", "kind": kind, "id": id, "key": path, "value": writes[path]})
		if res.ok:
			applied += 1
		elif not _skip(res, "%s: %s: %s" % [rel, path, res.error.message], total).ok:
			return res
	if made and applied == 0:
		var _gone := api.handle(actor, {"op": "delete", "kind": kind, "id": id, "key": "", "value": null})
		return GSResult.success(true)
	total["applied"] += applied
	total["added"] += 1 if made else 0
	if save_imports and applied > 0:
		var saved := api.handle(actor, {"op": "save", "kind": kind, "id": id, "key": "", "value": null})
		if saved.ok:
			total["saved"] += 1
		else:
			total["skipped"].append("%s: live but not saved: %s" % [rel, saved.error.message])
	return GSResult.success(true)


static func _skip(res: GSResult, line: String, total: Dictionary) -> GSResult:  # perf-lint: allow untyped_array (parsed yml)
	if res.error.code == GSError.CODE_FORBIDDEN:
		return res
	total["skipped"].append(line)
	return GSResult.success(true)


## {key path: value} to set for [param tree]. An entry of a mapping field (one spawn point) is written whole over what the profile has, so no half-made entry is ever live.
func _writes_of(set: GSProfileSet, id: String, tree: Dictionary) -> Dictionary:  # perf-lint: allow untyped_array (parsed yml)
	var out := {}
	var now := {}
	var loaded := set.load_profile(id)
	if loaded.ok:
		now = (loaded.value as GSProfile).values.duplicate()
		now[GSProfileSet.EXTRA_KEY] = (loaded.value as GSProfile).extra
	for key: Variant in tree:
		var name := String(key)
		if name == GSProfileSet.EXTENDS_KEY:
			continue
		var value: Variant = tree[key]
		if not (value is Dictionary) or (value as Dictionary).is_empty() or not _is_mapping(set, name):
			out[name] = value
			continue
		var have: Variant = now.get(name)
		for sub: Variant in value:
			var entry: Variant = value[sub]
			var old: Variant = (have as Dictionary).get(sub) if have is Dictionary else null
			if entry is Dictionary and old is Dictionary:
				var whole: Dictionary = (old as Dictionary).duplicate(true)  # perf-lint: allow untyped_array (parsed yml)
				# A point deleted on this server and present in the file comes back.
				if not (entry as Dictionary).has("removed"):
					var _was := whole.erase("removed")
				GSAddonConfig.merge(whole, entry)
				entry = whole
			out["%s.%s" % [name, sub]] = entry
	return out


static func _is_mapping(set: GSProfileSet, key: String) -> bool:
	if key == GSProfileSet.EXTRA_KEY:
		return true
	for f: Dictionary in set.schema:
		if f["name"] == key:
			return f["type"] == "dict" or f["type"] == "any"
	return false


## Imports an export folder, zip or pasted bundle text, whichever [param source] is.
func import_source(actor: Variant, source: String) -> GSResult:
	var files: Dictionary
	var s := source.strip_edges()
	if s.contains("\n") or s.begins_with("#"):
		files = parse_bundle(s)
	else:
		var read := read_package(s)
		if not read.ok:
			return read
		files = read.value
	if files.is_empty():
		return GSResult.fail(GSError.CODE_INVALID, "nothing to import")
	return import_files(actor, files)


func _file_for(set: GSProfileSet, id: String) -> String:
	var tier := "cfg/game/%s" % set.game if set.game != "" else "cfg/addons/%s" % set.addon_name
	return "%s/%s/%s.%s" % [tier, set.rel_path, id, GSProfileSet.EXTENSION]


## {kind, id} for a file path, matched against the registered sets; empty when none fits.
func _target_of(rel: String) -> Dictionary:
	var parts := rel.trim_suffix(".yml").split("/")
	if parts.size() < 4 or parts[0] != "cfg" or (parts[1] != "game" and parts[1] != "addons"):
		return {}
	var owner := parts[2]
	var id := parts[parts.size() - 1]
	var kind := "/".join(parts.slice(3, parts.size() - 1))
	var set: GSProfileSet = api.get_set(kind)
	if set == null:
		return {}
	var own := set.game if parts[1] == "game" else set.addon_name
	if own != owner:
		return {}
	return {"kind": kind, "id": id}


## Ids with something to export: edited this session, plus those saved earlier when [member include_saved].
func _changed_ids(set: GSProfileSet) -> PackedStringArray:
	var ids := PackedStringArray(set.runtime.keys())
	if include_saved:
		for id in set.list_ids():
			if not ids.has(id) and not _saved_file(set, id).is_empty():
				ids.append(id)
	return ids


func _saved_tree(set: GSProfileSet, id: String) -> Dictionary:  # perf-lint: allow untyped_array (parsed yml)
	var file := _saved_file(set, id) if include_saved else ""
	if file.is_empty():
		return {}
	var read := GSYaml.parse_file(file)
	if not read.ok:
		GSLog.warn(CHANNEL, "export skipped an unreadable saved profile", {"file": file, "why": read.error.message})
		return {}
	return read.value if read.value is Dictionary else {}


static func _has_path(tree: Dictionary, path: String) -> bool:  # perf-lint: allow untyped_array (parsed yml)
	var node: Variant = tree
	for part in path.split("."):
		if not (node is Dictionary) or not (node as Dictionary).has(part):
			return false
		node = node[part]
	return true


static func _saved_file(set: GSProfileSet, id: String) -> String:
	for f: Dictionary in set._files_for(id):
		if f["tier"] == GSProfileSet.TIER_SERVER:
			return f["path"]
	return ""


static func _put(tree: Dictionary, parts: PackedStringArray, value: Variant) -> void:
	var node := tree
	for i in parts.size() - 1:
		if not (node.get(parts[i]) is Dictionary):
			node[parts[i]] = {}
		node = node[parts[i]]
	node[parts[parts.size() - 1]] = value


static func _same(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return is_equal_approx(float(a), float(b))
	return typeof(a) == typeof(b) and a == b


static func _emit(tree: Dictionary, depth: int) -> Variant:
	var out := ""
	var pad := "  ".repeat(depth)
	for k in tree:
		var v: Variant = tree[k]
		if v is Dictionary:
			var inner: Variant = _emit(v, depth + 1)
			if inner == null:
				return null
			out += "%s%s:\n%s" % [pad, k, inner]
			continue
		var s: Variant = _scalar(v)
		if s == null:
			return null
		out += "%s%s: %s\n" % [pad, k, s]
	return out


static func _scalar(v: Variant) -> Variant:
	if v is Array:
		var parts := PackedStringArray()
		for e in v:
			var one: Variant = _scalar(e)
			if e is Array or e is Dictionary or one == null:
				return null
			parts.append(one)
		return "[" + ", ".join(parts) + "]"
	if v is bool or v is int:
		return str(v)
	if v is float:
		var t := str(v)
		return t if t.contains(".") or t.contains("e") else t + ".0"
	if v is String or v is StringName:
		return "\"" + String(v).replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\""
	return null


static func _readme(names: Array) -> String:
	var out := "gs-workbench export: only values that differ from the shipped defaults.\n\n"
	out += "Send this folder (or the zip) back. To adopt it as new defaults, copy the cfg/ folder over the\nrepository's cfg/ and commit it.\n\nFiles:\n"
	var sorted := names.duplicate()
	sorted.sort()
	for n in sorted:
		out += "  %s\n" % n
	out += "\ngame-cvars.yml, when present, goes into the cvars: block of game.yml.\n"
	return out
