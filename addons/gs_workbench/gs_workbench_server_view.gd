## The workbench's Server pages: Settings (every server set as one searchable, grouped form), Players
## (the roster with moderator actions) and Match (bots, map, the host's other actions). It asks; the
## host's api and action runner decide what the actor may do.
class_name GSWorkbenchServerView
extends VBoxContainer


const PAGES := ["Settings", "Players", "Match"]
const SERVER_SIDES := ["server", "replicated"]
const PLAYER_ARG := "target"

var look: GSUiTheme = GSUiTheme.console()
var api: GSWorkbenchApi
var actor: Variant
var activity: GSActivityLog

var form: GSUiForm
var roster: GSRosterList
var maps: GSPickList

var _rows: Array = []
var _run: Callable
var _players: Array = []
## Form key -> {kind, id, field}.
var _keys: Dictionary = {}
var _tabs: Dictionary = {}
var _pages: Dictionary = {}
var _page: String = "Settings"
var _settings_note: Label
var _reason: LineEdit
var _duration: LineEdit
var _name_entry: LineEdit
var _manual: HBoxContainer
var _bots: HBoxContainer
var _bot_count: Label
var _other: HFlowContainer
var _map_box: VBoxContainer
var _map_button: Button


func setup(p_api: GSWorkbenchApi, p_actor: Variant, p_activity: GSActivityLog) -> void:
	api = p_api
	actor = p_actor
	activity = p_activity


func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var bar := HBoxContainer.new()
	add_child(bar)
	for p: String in PAGES:
		var tab := GSEditorStyle.button(look, p)
		tab.toggle_mode = true
		tab.pressed.connect(show_page.bind(p))
		bar.add_child(tab)
		_tabs[p] = tab
		var page := VBoxContainer.new()
		page.size_flags_vertical = Control.SIZE_EXPAND_FILL
		add_child(page)
		_pages[p] = page
	_build_settings(_pages["Settings"])
	_build_players(_pages["Players"])
	_build_match(_pages["Match"])
	rebuild_settings()
	_refresh_actions()
	show_page(_page)


func show_page(page: String) -> void:
	if not _pages.has(page):
		return
	_page = page
	for p: String in PAGES:
		(_pages[p] as Control).visible = p == page
		(_tabs[p] as Button).set_pressed_no_signal(p == page)


func page() -> String:
	return _page


## The host's action rows {id, label, args, help, enabled} and what runs one: Callable(id, args),
## returning a GSResult, or null when the answer comes later through [method report].
func set_actions(rows: Array, run_cb: Callable) -> void:
	_rows = rows.filter(func(r: Variant) -> bool: return r is Dictionary)
	_run = run_cb
	_refresh_actions()


## The roster rows of [method GSRosterList.set_rows].
func set_players(rows: Array) -> void:
	_players = rows
	_refresh_actions()


func set_maps(choices: Array, current: String = "") -> void:
	if maps != null:
		maps.set_choices(choices)
		maps.set_current(current)


## The outcome of something answered later.
func report(text: String, bad: bool) -> void:
	if not activity.resolve_oldest(text, bad):
		activity.note(text, bad)


func run_action(id: String, args: Dictionary) -> void:
	if not _run.is_valid():
		return
	var words: String = str(_row_of(id).get("label", id))
	for k: String in args:
		if str(args[k]) != "":
			words += "  %s=%s" % [k, args[k]]
	var entry: int = activity.pending(words)
	var res: Variant = _run.call(id, args)
	if res is GSResult:
		var r: GSResult = res
		if r.ok:
			activity.applied(entry, str(r.value))
		else:
			activity.refused(entry, r.error.message)


## The sets the Settings page edits: the ones a server owns, one profile each.
func server_kinds() -> Array:
	var out: Array = []
	for kind: String in api.all_kinds():
		var set: GSProfileSet = api.get_set(kind)
		if not GSWorkbenchScope.active(set) or set.list_ids().size() != 1:
			continue
		var side: String = str(GSWorkbenchScope.of(set).get("side", ""))
		if SERVER_SIDES.has(side) or kind.begins_with("server_") or set.list_ids()[0] == "server":
			out.append(kind)
	return out


## Reads every server set again; unapplied edits are dropped.
func rebuild_settings() -> void:
	_keys.clear()
	var schema: Array = []
	var values: Dictionary = {}
	for kind: String in server_kinds():
		var set: GSProfileSet = api.get_set(kind)
		var id: String = set.list_ids()[0]
		var got: GSResult = api.handle(actor, {"op": "get", "kind": kind, "id": id})
		if not got.ok:
			continue
		var group: String = kind.trim_prefix("server_").capitalize()
		var names: Dictionary = {}
		for f: Dictionary in set.schema:
			names[str(f.get("name", ""))] = "%s/%s" % [group, f.get("name", "")]
		for f: Dictionary in set.schema:
			var field: String = str(f.get("name", ""))
			if set.sensitive.has(field) or not (got.value["values"] as Dictionary).has(field):
				continue
			var row: Dictionary = f.duplicate(true)
			var key: String = names[field]
			row["name"] = key
			row["label"] = str(f.get("label", field.capitalize()))
			var shipped: Dictionary = api.baseline_value(kind, id, field)
			if shipped["found"]:
				row["default"] = shipped["value"]
			if row.get("visible_if") is Dictionary:
				var when: Dictionary = {}
				for dep: Variant in row["visible_if"]:
					when[names.get(str(dep), str(dep))] = row["visible_if"][dep]
				row["visible_if"] = when
			schema.append(row)
			values[key] = got.value["values"][field]
			_keys[key] = {"kind": kind, "id": id, "field": field}
	_settings_note.visible = schema.is_empty()
	form.visible = not schema.is_empty()
	if not schema.is_empty():
		var built: GSResult = form.build(schema, values)
		if not built.ok:
			activity.note("server settings: " + built.error.message, true)


## Writes and saves each change through the api, logging the outcome per key.
func apply_settings(changes: Dictionary) -> void:
	var refused: bool = false
	var remote: bool = api.forward.is_valid()
	for key: String in changes:
		if not _keys.has(key):
			continue
		var at: Dictionary = _keys[key]
		var words: String = "%s = %s" % [key, changes[key]]
		var res: GSResult = api.handle(actor, {"op": "set", "kind": at["kind"], "id": at["id"], "key": at["field"], "value": changes[key]})
		if res.ok:
			res = api.handle(actor, {"op": "save", "kind": at["kind"], "id": at["id"]})
		if not res.ok:
			refused = true
			activity.note("%s: %s" % [words, res.error.message], true)
		elif remote:
			activity.note("%s  (sent to the server)" % words)
		else:
			activity.applied(activity.pending(words))
	if refused:
		rebuild_settings()


func _build_settings(into: VBoxContainer) -> void:
	_settings_note = GSEditorStyle.text("No server settings are open to you here.", look.text_faint)
	into.add_child(_settings_note)
	form = GSUiForm.new()
	form.title = "Server settings"
	form.tokens = GSFormTokens.console()
	form.size_flags_vertical = Control.SIZE_EXPAND_FILL
	form.applied.connect(apply_settings)
	into.add_child(form)


func _build_players(into: VBoxContainer) -> void:
	var fields := HBoxContainer.new()
	into.add_child(fields)
	_reason = _entry("Reason", 3.0)
	_duration = _entry("Ban length (0 = permanent)", 1.0)
	fields.add_child(_reason)
	fields.add_child(_duration)
	_manual = HBoxContainer.new()
	into.add_child(_manual)
	roster = GSRosterList.new()
	roster.look = look
	roster.size_flags_vertical = Control.SIZE_EXPAND_FILL
	roster.action.connect(_on_roster_action)
	into.add_child(roster)


func _build_match(into: VBoxContainer) -> void:
	_bots = HBoxContainer.new()
	into.add_child(_bots)
	_bot_count = GSEditorStyle.text("", look.text_dim, 0, look.table_font())
	_map_box = VBoxContainer.new()
	_map_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	into.add_child(_map_box)
	_map_box.add_child(GSEditorStyle.text("MAP", look.header_text, look.font_size - 2))
	maps = GSPickList.new()
	maps.look = look
	maps.placeholder = "Search maps, or type one and press Enter"
	maps.size_flags_vertical = Control.SIZE_EXPAND_FILL
	maps.picked.connect(_on_map_picked)
	_map_box.add_child(maps)
	_map_button = GSEditorStyle.button(look, "Change map", look.accent)
	_map_button.disabled = true
	_map_button.pressed.connect(func() -> void: run_action("changemap", {"map": maps.selected()}))
	_map_box.add_child(_map_button)
	_other = HFlowContainer.new()
	into.add_child(_other)


func _entry(hint: String, stretch: float) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = hint
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	e.size_flags_stretch_ratio = stretch
	return e


func _row_of(id: String) -> Dictionary:
	for r: Dictionary in _rows:
		if str(r.get("id", "")) == id:
			return r
	return {}


## Rebuilds the buttons from the rows; typed text, the search and the picked map stay.
func _refresh_actions() -> void:
	if roster == null:
		return
	var player_actions: Array = []
	_clear(_manual)
	_clear(_other)
	_clear(_bots)
	_bots.add_child(GSEditorStyle.text("BOTS", look.header_text, look.font_size - 2))
	for r: Dictionary in _rows:
		var id: String = str(r.get("id", ""))
		var args: Array = r.get("args", [])
		if args.has(PLAYER_ARG):
			player_actions.append({"id": id, "label": r.get("label", id), "danger": true,
				"enabled": r.get("enabled", true), "help": r.get("help", ""), "bots": id == "kick"})
		elif id.begins_with("bot_"):
			_bots.add_child(_action_button(r))
		elif id != "changemap":
			_other.add_child(_action_button(r))
	var bot_total: int = _players.filter(func(p: Dictionary) -> bool: return bool(p.get("bot", false))).size()
	_bot_count.text = "" if _players.is_empty() else "%d playing" % bot_total
	if _bot_count.get_parent() != null:
		_bot_count.get_parent().remove_child(_bot_count)
	_bots.add_child(_bot_count)
	_bots.visible = _bots.get_child_count() > 2
	_map_box.visible = not _row_of("changemap").is_empty()
	_map_button.disabled = maps.selected() == "" or not bool(_row_of("changemap").get("enabled", true))
	roster.empty_text = "This server sends no player list; name a player above." if _players.is_empty() else "No player matches"
	roster.set_actions(player_actions)
	roster.set_rows(_players)
	if not player_actions.is_empty():
		_name_entry = _entry("Player name", 2.0) if _name_entry == null else _name_entry
		_manual.add_child(_name_entry)
		for a: Dictionary in player_actions:
			var b := GSEditorStyle.button(look, str(a["label"]), look.danger)
			b.name = "manual_%s" % a["id"]
			b.disabled = not bool(a["enabled"])
			b.tooltip_text = str(a["help"])
			b.pressed.connect(_on_manual.bind(str(a["id"])))
			_manual.add_child(b)


## Empties a row, keeping the name box (and what is typed in it).
func _clear(box: Control) -> void:
	for child: Node in box.get_children():
		box.remove_child(child)
		if child != _name_entry and child != _bot_count:
			child.queue_free()


func _action_button(row: Dictionary) -> Button:
	var id: String = str(row.get("id", ""))
	var b := GSEditorStyle.button(look, str(row.get("label", id)))
	b.name = id
	b.disabled = not bool(row.get("enabled", true))
	b.tooltip_text = str(row.get("help", ""))
	b.pressed.connect(run_action.bind(id, {}))
	return b


func _player_args(id: String, who: String) -> Dictionary:
	var args: Dictionary = {}
	for n: Variant in _row_of(id).get("args", []):
		match str(n):
			"target":
				args["target"] = who
			"reason":
				args["reason"] = _reason.text
			"duration":
				args["duration"] = _duration.text if _duration.text != "" else "0"
	return args


func _on_roster_action(id: String, row: Dictionary) -> void:
	run_action(id, _player_args(id, str(row.get("name", ""))))


func _on_manual(id: String) -> void:
	if _name_entry.text.strip_edges() == "":
		activity.note("%s: name a player first" % _row_of(id).get("label", id), true)
		return
	run_action(id, _player_args(id, _name_entry.text))


func _on_map_picked(_id: String) -> void:
	_map_button.disabled = not bool(_row_of("changemap").get("enabled", true))


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for held: Variant in [_name_entry, _bot_count]:
			if held != null and is_instance_valid(held) and (held as Node).get_parent() == null:
				(held as Node).free()
