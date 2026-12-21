class_name GSWorkbenchStyle
extends RefCounted

## The workbench's look: the Console theme ([method GSUiTheme.console]) over GameSpice UI's [GSFormTokens].
## Pure styling, no behaviour; a game menu (the Playlot spawn menu) can call [method apply] to share the language.
## Colours come from the theme only; the headless selftest fails on a literal one anywhere in this addon.

const BG := GSUiTheme.CONSOLE_BACKGROUND
const ACCENT := GSUiTheme.CONSOLE_ACCENT
const TEXT := GSUiTheme.CONSOLE_TEXT
const TEXT_DIM := GSUiTheme.CONSOLE_TEXT_DIM
const TEXT_FAINT := GSUiTheme.CONSOLE_TEXT_FAINT
const DANGER := GSUiTheme.CONSOLE_DANGER
const GOOD := GSUiTheme.CONSOLE_GOOD
## Corner radii shared with the Playlot spawn menu (PlaylotMenuStyle reads these).
const RADIUS := 8
const CARD_RADIUS := 12


## Re-colours [param t] (a GSFormTokens) as the console look, in place, and returns it.
static func apply(t: Object) -> Object:
	t.call("chrome_from", GSUiTheme.console())
	t.set("font_title", 24)
	return t


## A rounded card; [param glow] tints the border with the accent.
static func card(t: Object, glow := false, pad := 16) -> StyleBoxFlat:
	var edge: Color = Color(ACCENT, 0.35) if glow else t.get("border")
	var b: StyleBoxFlat = t.call("box", t.get("card"), CARD_RADIUS, edge, 1, 2)
	b.set_content_margin_all(pad)
	return b


## A small rounded pill background tinted with [param color].
static func pill(color: Color, fill_alpha := 0.16) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = Color(color, fill_alpha)
	b.border_color = Color(color, 0.45)
	b.set_border_width_all(1)
	b.set_corner_radius_all(99)
	b.anti_aliasing = true
	b.content_margin_left = 12
	b.content_margin_right = 12
	b.content_margin_top = 4
	b.content_margin_bottom = 4
	return b


## The accent brand badge.
static func badge(letter: String, size := 40) -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(size, size)
	var sb := StyleBoxFlat.new()
	sb.bg_color = ACCENT
	sb.set_corner_radius_all(RADIUS)
	sb.anti_aliasing = true
	sb.border_color = Color(TEXT, 0.25)
	sb.set_border_width_all(1)
	p.add_theme_stylebox_override("panel", sb)
	var l := Label.new()
	l.text = letter
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", int(size * 0.5))
	l.add_theme_color_override("font_color", GSUiTheme.console().text_on_accent)
	p.add_child(l)
	return p


## Gives a button a hover lift: a quick scale around its centre.
static func lift(b: Button) -> void:
	b.resized.connect(func() -> void: b.pivot_offset = b.size * 0.5)
	b.mouse_entered.connect(func() -> void: _scale_to(b, Vector2(1.04, 1.04)))
	b.mouse_exited.connect(func() -> void: _scale_to(b, Vector2.ONE))


static func _scale_to(b: Control, to: Vector2) -> void:
	if not b.is_inside_tree():
		return
	var tw := b.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(b, "scale", to, 0.12)
