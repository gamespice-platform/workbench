class_name GSWorkbenchApi
extends RefCounted

## Maps JSON-able request dictionaries onto GSProfileRuntime and returns JSON-able replies; no transport.

const CHANNEL := "workbench"
const TOKEN_ACTOR := "workbench-token"
const OP_LIST := "list"
const OP_GET := "get"
const OP_CHANGES := "changes"

## Flag a caller needs for list and get; edits use the runtime's own edit_flag and save_flag.
var read_flag := "cvar"
## Kind -> a flag its values need on top of the op's own, on every transport: get, changes and every write. Listing stays open.
var kind_flags: Dictionary = {}  # perf-lint: allow untyped_array transports hand theirs over as is
## Flags the admin token holds; the token is a full admin by default.
var token_flags := PackedStringArray(["cvar", "root"])
## Optional Callable(token) -> actor or null, for GameSpice Auth style identities (duck-typed).
var identity: Callable = Callable()
## Optional Callable(req) called with each write request this api applied, to repeat it elsewhere: a client's panel edits its local copy and forwards here to the server, which checks it again.
var forward: Callable = Callable()

## The host's Callable(actor, flag) -> bool (GameSpice Server's GSAdminManager); set it here, not on the runtime.
var permit: Callable = Callable():
	set(v):
		_inner_permit = v
		permit = v

## Writes one actor may make per [member write_window_sec] before CODE_RATE_LIMITED; 0 disables.
var write_limit := 120
var write_window_sec := 10.0
## Actors never rate limited, as {actor: true}: the host adds only an actor it has proven to own the server.
var write_exempt: Dictionary[String, bool] = {}
var _in_batch := false
## Callable() -> seconds; tests replace it so no real time passes.
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

var runtime: GSProfileRuntime
var _writes: Dictionary = {}
var _token := ""
var _inner_permit: Callable = Callable()
var _sets: Dictionary = {}
## View kind -> base kind, for [GSWorkbenchSetView]s: listed and read here, edited as the base kind.
var _views: Dictionary = {}
## "kind/id" -> {dotted path: value before the first edit of this session}.
var _baseline: Dictionary = {}


func _init(p_runtime: GSProfileRuntime = null) -> void:
	runtime = p_runtime if p_runtime != null else GSProfileRuntime.new()
	if runtime.permit.is_valid():
		permit = runtime.permit
	runtime.permit = _permit


## Registers a set with the runtime and with the list/get surface. A [GSWorkbenchSetView] is listed and read under its own
## kind but kept out of the runtime: requests naming it are edits of its base kind.
func add_set(set: GSProfileSet) -> void:
	if set is GSWorkbenchSetView:
		_views[set.rel_path] = (set as GSWorkbenchSetView).base_kind
	else:
		runtime.add_set(set)
	_sets[set.rel_path] = set


## Sets the admin token (read from a secrets file by the host, never from env or argv).
func set_admin_token(token: String) -> void:
	_token = token


## Value on success: the actor to pass to [method handle]. An empty configured token refuses everything.
func authenticate(token: String) -> GSResult:
	if token.is_empty():
		return GSResult.fail(GSError.CODE_FORBIDDEN, "missing token")
	if identity.is_valid():
		var who: Variant = identity.call(token)
		if who != null:
			return GSResult.success(who)
	if not _token.is_empty() and _safe_equal(token, _token):
		return GSResult.success(TOKEN_ACTOR)
	GSLog.warn(CHANNEL, "workbench auth refused", {})
	return GSResult.fail(GSError.CODE_FORBIDDEN, "bad token")


## Handles one request; value on success is a JSON-able Dictionary.
# hot-script: menu the workbench editor, one call per request.
func handle(actor: Variant, req: Dictionary) -> GSResult:
	var op := str(req.get("op", ""))
	if op == OP_LIST or op == OP_GET or op == OP_CHANGES:
		if not _permit(actor, read_flag):
			return GSResult.fail(GSError.CODE_FORBIDDEN, "reading profiles needs '%s'" % read_flag)
		if op == OP_CHANGES:
			return _read_changes(actor, req)
		if op == OP_LIST:
			return _read_list(req)
		var refused := _refuse_kind(actor, str(req.get("kind", "")))  # perf-lint: allow string_build one request
		return refused if refused != null else _read_get(req)
	for k in ["kind", "id", "key"]:
		if req.has(k) and not (req[k] is String):
			return GSResult.fail(GSError.CODE_INVALID, "'%s' must be a string" % k)
	if write_limit > 0 and not _take_write_slot(actor):
		GSLog.warn(CHANNEL, "workbench write rate limited", {"actor": str(actor)})
		return GSResult.fail(GSError.CODE_RATE_LIMITED, "too many writes; wait %d s" % ceili(write_window_sec))
	var gated := _refuse_kind(actor, str(req.get("kind", "")))  # perf-lint: allow string_build one request
	if gated != null:
		return gated
	if _views.has(str(req.get("kind", ""))):
		req = req.duplicate()
		req["kind"] = _views[req["kind"]]
	var before: Variant = _value_before(req)
	var res := runtime.handle_request(actor, req)
	if res.ok and forward.is_valid():
		forward.call(req)
	if res.ok and before != null and not (res.value is Dictionary and res.value.get("changed", true) == false):
		var bkey := "%s/%s" % [req["kind"], req["id"]]
		if not _baseline.has(bkey):
			_baseline[bkey] = {}
		if not (_baseline[bkey] as Dictionary).has(req["key"]):
			_baseline[bkey][req["key"]] = before[0]
	return res


## The shipped value of [param path] before this session's first edit, for "export changes as defaults":
## Dictionary {found: bool, value}. Falls back to the profile without its runtime layer.
func baseline_value(kind: String, id: String, path: String) -> Dictionary:
	var rec: Dictionary = _baseline.get("%s/%s" % [kind, id], {})
	if rec.has(path):
		return {"found": true, "value": rec[path]}
	return _lookup_without_runtime(kind, id, path)


## The kinds registered with [method add_set], views left out (each edit, export and baseline is under the base kind).
func kinds() -> Array:
	return _sets.keys().filter(func(k: String) -> bool: return not _views.has(k))


## Every registered kind, views included, in the order added: what the overlay may list.
func all_kinds() -> Array:
	return _sets.keys()


## The set behind [param kind], or null.
func get_set(kind: String) -> GSProfileSet:
	return _sets.get(kind)


## Turns a result into the wire reply: {ok: true, value} or {ok: false, error: {code, message}}.
static func to_reply(res: GSResult) -> Dictionary:
	if res.ok:
		return {"ok": true, "value": res.value}
	return {"ok": false, "error": {"code": res.error.code, "message": res.error.message}}


## Token + JSON text in, JSON text out; the whole API for a transport that only moves strings.
func handle_json(token: String, text: String) -> String:
	var auth := authenticate(token)
	if not auth.ok:
		return JSON.stringify(to_reply(auth))
	var json := JSON.new()
	var parsed: Variant = json.data if json.parse(text) == OK else null
	if not (parsed is Dictionary):
		return JSON.stringify(to_reply(GSResult.fail(GSError.CODE_INVALID, "body must be a JSON object")))
	return JSON.stringify(to_reply(handle(auth.value, parsed)))


## Opens one write of [param actor] that covers every request until [method end_batch], so an import of many values is not cut off by the limit; each request inside is still permission-checked.
func begin_batch(actor: Variant) -> GSResult:
	if write_limit > 0 and not _take_write_slot(actor):
		return GSResult.fail(GSError.CODE_RATE_LIMITED, "too many writes; wait a moment")
	_in_batch = true
	return GSResult.success(true)


func end_batch() -> void:
	_in_batch = false


## Sliding window per actor, so a stolen or buggy token cannot flood the audit log and the save path.
func _take_write_slot(actor: Variant) -> bool:
	var key := str(actor)
	if _in_batch or write_exempt.has(key):
		return true
	var now: float = clock.call()
	var stamps: Array = _writes.get(key, [])
	while not stamps.is_empty() and now - stamps[0] >= write_window_sec:
		stamps.pop_front()
	if stamps.size() >= write_limit:
		_writes[key] = stamps
		return false
	stamps.append(now)
	_writes[key] = stamps
	return true


## `[value]` of a `set` request's path as it is now (without the runtime layer), or null when not a set.
func _value_before(req: Dictionary) -> Variant:
	if str(req.get("op", "")) != "set" or not req.has("key"):
		return null
	var found := _lookup_without_runtime(str(req.get("kind", "")), str(req.get("id", "")), str(req["key"]))
	return [found["value"]] if found["found"] else null


func _lookup_without_runtime(kind: String, id: String, path: String) -> Dictionary:
	if not _sets.has(kind) or not (_sets[kind] as GSProfileSet).has_id(id):
		return {"found": false, "value": null}
	var set: GSProfileSet = _sets[kind]
	var held := set.runtime_paths(id)
	set.set_runtime(id, {})
	var loaded := set.load_profile(id)
	set.set_runtime(id, held)
	if not loaded.ok:
		return {"found": false, "value": null}
	var d: Dictionary = (loaded.value as GSProfile).to_dictionary()
	var tree: Dictionary = (d["values"] as Dictionary).duplicate(true)
	tree["extra"] = d["extra"]
	var parts := path.split(".")
	var node: Variant = tree
	for part in parts:
		if not (node is Dictionary) or not (node as Dictionary).has(part):
			return {"found": false, "value": null}
		node = node[part]
	return {"found": true, "value": node}


## Lets the admin token hold [param flag], for an extension that gates its own routes on it. Idempotent.
func add_flag(flag: String) -> void:
	if not token_flags.has(flag):
		token_flags.append(flag)


## True when [param actor] holds [param flag] (the token's flags, or the host's permit callable). For extensions mounted with [method GSWorkbenchHttp.mount_extension].
func permits(actor: Variant, flag: String) -> bool:
	return _permit(actor, flag)


func _permit(actor: Variant, flag: String) -> bool:
	if actor is String and actor == TOKEN_ACTOR:
		return token_flags.has(flag)
	return _inner_permit.is_valid() and bool(_inner_permit.call(actor, flag))


## The refusal when [param kind] (or the kind it views) needs a flag [param actor] lacks; null when allowed.
# hot-script: menu the workbench editor, one call per request.
func _refuse_kind(actor: Variant, kind: String) -> GSResult:
	for k: Variant in [kind, _views.get(kind, kind)]:
		var flag := str(kind_flags.get(k, ""))  # perf-lint: allow string_build one request
		if not flag.is_empty() and not _permit(actor, flag):
			return GSResult.fail(GSError.CODE_FORBIDDEN, "'%s' needs '%s'" % [kind, flag])  # perf-lint: allow string_build one request
	return null


func _read_list(req: Dictionary) -> GSResult:
	var kind := str(req.get("kind", ""))
	if kind.is_empty():
		return GSResult.success({"kinds": _sets.keys()})
	if not _sets.has(kind):
		return GSResult.fail(GSError.CODE_INVALID, "unknown profile kind '%s'" % kind)
	var ids: Array = []
	for id in (_sets[kind] as GSProfileSet).list_ids():
		ids.append(String(id))
	return GSResult.success({"kind": kind, "ids": ids})


## Keys edited this session whose value now differs from the shipped one: {profiles: [{kind, id, changes: [{path, before, now}]}]}.
# hot-script: menu the editor's change list, one call per request.
func _read_changes(actor: Variant, req: Dictionary) -> GSResult:
	var kind := str(req.get("kind", ""))
	var id := str(req.get("id", ""))
	var profiles: Array = []
	for bkey in _baseline:
		var parts := String(bkey).split("/", true, 1)
		if (not kind.is_empty() and parts[0] != kind) or (not id.is_empty() and parts[1] != id):
			continue
		if _refuse_kind(actor, parts[0]) != null:
			continue
		var changes: Array = []
		for path in _baseline[bkey]:
			var now := _current_value(parts[0], parts[1], String(path))
			if now["found"] and now["value"] != _baseline[bkey][path]:
				changes.append({"path": path, "before": _baseline[bkey][path], "now": now["value"]})
		if not changes.is_empty():
			profiles.append({"kind": parts[0], "id": parts[1], "changes": changes})
	return GSResult.success({"profiles": profiles})


func _current_value(kind: String, id: String, path: String) -> Dictionary:
	var got := _read_get({"kind": kind, "id": id})
	if not got.ok:
		return {"found": false, "value": null}
	var tree: Dictionary = (got.value["values"] as Dictionary).duplicate(true)
	tree["extra"] = got.value["extra"]
	var node: Variant = tree
	for part in path.split("."):
		if not (node is Dictionary) or not (node as Dictionary).has(part):
			return {"found": false, "value": null}
		node = node[part]
	return {"found": true, "value": node}


func _read_get(req: Dictionary) -> GSResult:
	var kind := str(req.get("kind", ""))
	var id := str(req.get("id", ""))
	if not _sets.has(kind):
		return GSResult.fail(GSError.CODE_INVALID, "unknown profile kind '%s'" % kind)
	var set: GSProfileSet = _sets[kind]
	if not set.has_id(id):
		return GSResult.fail(GSError.CODE_INVALID, "%s/%s: no such profile" % [kind, id])
	var loaded := set.load_profile(id)
	if not loaded.ok:
		return loaded
	return GSResult.success({
		"kind": kind, "id": id, "rev": runtime.revision(String(_views.get(kind, kind)), id),
		"values": (loaded.value as GSProfile).to_dictionary()["values"],
		"extra": (loaded.value as GSProfile).to_dictionary()["extra"],
		"runtime": set.runtime_paths(id),
	})


static func _safe_equal(a: String, b: String) -> bool:
	var x := a.to_utf8_buffer()
	var y := b.to_utf8_buffer()
	var diff := x.size() ^ y.size()
	for i in mini(x.size(), y.size()):
		diff |= x[i] ^ y[i]
	return diff == 0
