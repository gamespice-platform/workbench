extends SceneTree

## Renders the spawn authoring gizmos over a floor to docs/spawn-editor.png (dev only).
## Run: xvfb-run -a godot --path . --resolution 1280x800 --script tools/spawn_shot.gd

const BASE := "user://workbench_spawn_shot"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var s := GSProfileSet.create("gs_spawn", "demo", "spawn", [GSProfileSet.field("points", "dict", {})])
	s.roots = PackedStringArray([BASE])
	var api := GSWorkbenchApi.new()
	api.runtime.save_root = BASE
	api.add_set(s)
	var world := Node3D.new()
	root.add_child(world)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60, 60)
	floor_mesh.mesh = plane
	world.add_child(floor_mesh)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 1.7, 30)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-60, 30, 0)
	world.add_child(light)
	var ed := GSWorkbenchSpawnEditor.new()
	world.add_child(ed)
	ed.api = api
	ed.actor = GSWorkbenchApi.TOKEN_ACTOR
	ed.map_id = "demo_map"
	ed.camera = cam
	ed.load_points([])
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 14:
		var id := ed.add_point(Vector3(rng.randf_range(-24, 24), 0, rng.randf_range(-24, 24)), rng.randf() * TAU, ["", "1", "2"][i % 3])
		if i == 5:
			ed.edit(id, "enabled", false)
	# Near ones, so a frame from eye height shows each kind close up, fading and gone.
	ed.add_point(Vector3(-6, 0, 20), 0.6, "1", "flag")
	ed.select(ed.add_point(Vector3(-2, 0, 23), 0.3, "2"))
	# Weapon points and zones are editors of their own kind.
	for extra: Array in [["weapon_spawn", Vector3(2, 0, 22)], ["map_zone", Vector3(8, 0, 14)]]:
		var set_of := GSProfileSet.create("gs_spawn", "demo", str(extra[0]), [GSProfileSet.field("points", "dict", {})])
		set_of.roots = PackedStringArray([BASE])
		api.add_set(set_of)
		var other := GSWorkbenchSpawnEditor.new()
		other.profile_kind = str(extra[0])
		other.place_weapon = "rifle"
		other.place_zone = "bomb_site"
		other.place_size = Vector3(4, 3, 4)
		world.add_child(other)
		other.api = api
		other.actor = GSWorkbenchApi.TOKEN_ACTOR
		other.map_id = "demo_map"
		other.camera = cam
		other.load_points([])
		other.add_point(extra[1] as Vector3)
		other.select("")
	await process_frame
	await process_frame
	await process_frame
	root.get_texture().get_image().save_png(ProjectSettings.globalize_path("res://docs/spawn-editor.png"))
	quit(0)
