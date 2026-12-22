extends Node3D

## One marker of the spawn editor: thin outlines in its colour, a faint fill and a name above, faded by the camera's distance. Built by GSWorkbenchSpawnEditor.

const RING_STEPS := 24

## Half of the box the marker fills, about [member centre]: the fade measures to its surface, so a large zone does not fade while the camera stands in it.
var extent := Vector3(0.4, 0.9, 0.4)
var centre := Vector3(0.0, 0.9, 0.0)
## What the last [method fade] applied, 0 (hidden) to 1.
var strength := 1.0

## [material or label, its alpha at full strength] pairs.
var _faded: Array = []


## Line segments, two points each.
func lines(points: PackedVector3Array, color: Color, alpha: float) -> MeshInstance3D:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return solid(mesh, Vector3.ZERO, color, alpha)


func solid(mesh: Mesh, at: Vector3, color: Color, alpha: float) -> MeshInstance3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color, alpha)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = at
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_faded.append([m, alpha])
	return mi


func name_tag(text: String, height: float, color: Color, alpha: float) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position.y = height
	label.pixel_size = 0.005
	label.outline_size = 10
	label.modulate = Color(color, alpha)
	label.outline_modulate = Color(GSUiTheme.CONSOLE_BACKGROUND, alpha)
	add_child(label)
	_faded.append([label, alpha])
	return label


## Full strength up to [param from] metres of [param eye], gone at [param to]; [param to] 0 never fades.
func fade(eye: Vector3, from: float, to: float) -> void:
	var now := 1.0
	if to > 0.0:
		var local := transform.affine_inverse() * eye - centre
		var away := local.distance_to(local.clamp(-extent, extent))
		now = clampf((to - away) / maxf(to - from, 0.001), 0.0, 1.0)
	if is_equal_approx(now, strength):
		return
	strength = now
	visible = now > 0.0
	for pair: Array in _faded:
		var alpha: float = float(pair[1]) * now
		if pair[0] is Label3D:
			var label := pair[0] as Label3D
			label.modulate.a = alpha
			label.outline_modulate.a = alpha
		else:
			(pair[0] as StandardMaterial3D).albedo_color.a = alpha


static func ring(radius: float, height: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in RING_STEPS:
		for k: int in [i, i + 1]:
			var a := TAU * float(k) / float(RING_STEPS)
			out.append(Vector3(cos(a) * radius, height, sin(a) * radius))
	return out


## The twelve edges of a box.
static func box_edges(box: AABB) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in 8:
		for bit: int in [1, 2, 4]:
			if i & bit == 0:
				out.append(box.get_endpoint(i))
				out.append(box.get_endpoint(i | bit))
	return out
