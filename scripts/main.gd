extends Node3D
## Builds the whole game at runtime: XR setup, sky/light, the Beach map (materials, solid
## colliders, water) and the player.

const PlayerScript = preload("res://scripts/player.gd")

const MAP_PATH := "res://assets/map/Beach.fbx"
const ATLAS0 := "res://assets/map/BeachTextureAtlas-mat0-_MainTex-atlas-0.png"
const ATLAS1 := "res://assets/map/BeachTextureAtlas-mat1-_MainTex-atlas-0.png"
const WATER_TEX := "res://assets/map/waterTexA.png"
const WATER_SHADER := "res://scripts/water.gdshader"

# Measured from Beach.fbx (metres, world space). Used only as a starting guess:
# the real floor is found with a ray cast at start-up.
const DEFAULT_WATER_LEVEL := -14.02
const SPAWN_XZ := Vector2(57.0, -21.0)
const SPAWN_FLOOR_GUESS := -11.15

var xr_active := false
var xr_interface: XRInterface = null
var water_level := DEFAULT_WATER_LEVEL
var map_ok := false
var land_aabb := AABB()
var player = null

func _ready() -> void:
    _setup_xr()
    _setup_environment()
    _load_map()
    if not xr_active:
        _build_desktop_help()
    # Let the physics server register the new static colliders before we cast rays / spawn.
    await get_tree().physics_frame
    await get_tree().physics_frame
    _spawn_player()

# ---- XR -----------------------------------------------------------------------------------
func _setup_xr() -> void:
    xr_interface = XRServer.find_interface("OpenXR")
    if xr_interface != null and xr_interface.is_initialized():
        print("OpenXR initialised - VR mode")
        DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
        get_viewport().use_xr = true
        xr_active = true
        # Match the physics tick to the headset refresh rate -> smooth movement.
        var rate: float = xr_interface.get_display_refresh_rate()
        if rate > 1.0:
            Engine.physics_ticks_per_second = int(round(rate))
    else:
        print("No OpenXR headset found - desktop debug mode (WASD + mouse)")

# ---- environment --------------------------------------------------------------------------
func _setup_environment() -> void:
    var env := Environment.new()
    env.background_mode = Environment.BG_SKY
    var sky := Sky.new()
    sky.sky_material = ProceduralSkyMaterial.new()
    env.sky = sky
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.74, 0.80, 0.90)
    env.ambient_light_energy = 0.85
    var we := WorldEnvironment.new()
    we.environment = env
    add_child(we)

    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-55.0, 40.0, 0.0)
    sun.light_energy = 1.1
    sun.shadow_enabled = false
    add_child(sun)

# ---- map ----------------------------------------------------------------------------------
func _load_map() -> void:
    var packed = load(MAP_PATH)
    if packed == null or not (packed is PackedScene):
        push_error("Could not load the map: " + MAP_PATH)
        _build_fallback_world()
        return
    var map_root: Node3D = (packed as PackedScene).instantiate() as Node3D
    add_child(map_root)

    var meshes: Array = []
    _collect_meshes(map_root, meshes)
    if meshes.is_empty():
        push_error("Map contains no meshes")
        _build_fallback_world()
        return

    # Safety net: if the importer left the file's centimetres un-converted, fix the scale.
    var all_box: AABB = _world_aabb(meshes)
    if maxf(all_box.size.x, all_box.size.z) > 800.0:
        print("Map looks 100x too large - applying 0.01 scale")
        map_root.scale = Vector3.ONE * 0.01

    var tex0: Texture2D = load(ATLAS0)
    var tex1: Texture2D = load(ATLAS1)
    var water_mat: Material = _make_water_material(false)
    var fall_mat: Material = _make_water_material(true)

    var found_water := false
    var land_first := true
    for mi: MeshInstance3D in meshes:
        var kind: String = _classify(mi)
        mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        if kind == "water":
            for s in mi.mesh.get_surface_count():
                mi.set_surface_override_material(s, water_mat)
            var wa: AABB = mi.global_transform * mi.get_aabb()
            water_level = wa.position.y + wa.size.y * 0.5
            found_water = true
        elif kind == "fall":
            for s in mi.mesh.get_surface_count():
                mi.set_surface_override_material(s, fall_mat)
        else:
            _style_land(mi, tex0, tex1)
            _add_trimesh(mi)
            var la: AABB = mi.global_transform * mi.get_aabb()
            land_aabb = la if land_first else land_aabb.merge(la)
            land_first = false
    if not found_water:
        water_level = DEFAULT_WATER_LEVEL
    map_ok = true
    print("Map ready. water level = %.2f m, land bounds = %s" % [water_level, str(land_aabb)])

func _collect_meshes(n: Node, out: Array) -> void:
    if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
        out.append(n)
    for c in n.get_children():
        _collect_meshes(c, out)

func _world_aabb(meshes: Array) -> AABB:
    var box := AABB()
    var first := true
    for mi: MeshInstance3D in meshes:
        var wa: AABB = mi.global_transform * mi.get_aabb()
        box = wa if first else box.merge(wa)
        first = false
    return box

func _classify(mi: MeshInstance3D) -> String:
    var nm: String = String(mi.name).to_lower()
    var wet_material := false
    for s in mi.mesh.get_surface_count():
        var m: Material = mi.mesh.surface_get_material(s)
        if m != null and m.resource_name.to_lower().contains("water"):
            wet_material = true
    var wa: AABB = mi.global_transform * mi.get_aabb()
    var flat_and_huge: bool = wa.size.y < 0.3 and maxf(wa.size.x, wa.size.z) > 150.0
    if nm.contains("waterfall") or nm.contains("stream"):
        return "fall"
    if nm.contains("waterplane") or flat_and_huge:
        return "water"
    if wet_material:
        return "fall"
    return "land"

func _style_land(mi: MeshInstance3D, tex0: Texture2D, tex1: Texture2D) -> void:
    for s in mi.mesh.get_surface_count():
        var src: Material = mi.mesh.surface_get_material(s)
        var mname: String = src.resource_name.to_lower() if src != null else ""
        var use_second: bool = mname.contains("mat1") or (not mname.contains("mat0") and s == 1)
        var m := StandardMaterial3D.new()
        m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
        m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
        m.roughness = 1.0
        if use_second:
            m.albedo_texture = tex1
            m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
            m.alpha_scissor_threshold = 0.5
            m.cull_mode = BaseMaterial3D.CULL_DISABLED
        else:
            m.albedo_texture = tex0
        mi.set_surface_override_material(s, m)

## World-space, double-sided trimesh collider: robust to any import scale/rotation and
## stops anything (body, hands) from slipping through thin or one-sided geometry.
func _add_trimesh(mi: MeshInstance3D) -> void:
    var faces: PackedVector3Array = mi.mesh.get_faces()
    if faces.is_empty():
        return
    faces = mi.global_transform * faces
    var shape := ConcavePolygonShape3D.new()
    shape.set_faces(faces)
    shape.backface_collision = true
    var body := StaticBody3D.new()
    body.name = String(mi.name) + "_Collider"
    body.collision_layer = 1
    body.collision_mask = 0
    var cs := CollisionShape3D.new()
    cs.shape = shape
    body.add_child(cs)
    add_child(body)

func _make_water_material(waterfall: bool) -> Material:
    var tex: Texture2D = load(WATER_TEX)
    var shader: Shader = load(WATER_SHADER)
    if shader != null:
        var sm := ShaderMaterial.new()
        sm.shader = shader
        sm.set_shader_parameter("water_tex", tex)
        sm.set_shader_parameter("waterfall", waterfall)
        if waterfall:
            sm.set_shader_parameter("tint", Color(0.85, 0.95, 1.0, 0.8))
        return sm
    var m := StandardMaterial3D.new()
    m.albedo_texture = tex
    m.albedo_color = Color(0.7, 0.9, 1.0, 0.7)
    m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    m.cull_mode = BaseMaterial3D.CULL_DISABLED
    return m

func _build_fallback_world() -> void:
    push_warning("Using fallback ground so the game is still playable.")
    var body := StaticBody3D.new()
    body.collision_layer = 1
    var cs := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(400.0, 2.0, 400.0)
    cs.shape = box
    body.add_child(cs)
    body.position = Vector3(0.0, -1.0, 0.0)
    add_child(body)
    var mi := MeshInstance3D.new()
    var bm := BoxMesh.new()
    bm.size = box.size
    mi.mesh = bm
    mi.position = body.position
    add_child(mi)
    water_level = -1.0e9

# ---- player -------------------------------------------------------------------------------
func _find_floor(xz: Vector2, top_y: float, bottom_y: float) -> Variant:
    var space := get_world_3d().direct_space_state
    var q := PhysicsRayQueryParameters3D.create(
        Vector3(xz.x, top_y, xz.y), Vector3(xz.x, bottom_y, xz.y), 1)
    var r: Dictionary = space.intersect_ray(q)
    if r.is_empty():
        return null
    return r

func _pick_spawn() -> Vector3:
    if not map_ok:
        return Vector3(0.0, 1.0, 0.0)
    # 1) the spot measured from the model
    for off in [Vector2(0, 0), Vector2(3, 0), Vector2(-3, 0), Vector2(0, 3), Vector2(0, -3),
            Vector2(6, 6), Vector2(-6, -6), Vector2(6, -6), Vector2(-6, 6)]:
        var r = _find_floor(SPAWN_XZ + off, SPAWN_FLOOR_GUESS + 3.0, SPAWN_FLOOR_GUESS - 6.0)
        if r != null and r["position"].y > water_level + 0.2 and r["normal"].y > 0.75:
            return r["position"] + Vector3(0.0, 1.0, 0.0)
    # 2) scan the whole island for open ground above the water line
    var step := 6.0
    var x := land_aabb.position.x
    while x < land_aabb.end.x:
        var z := land_aabb.position.z
        while z < land_aabb.end.z:
            var r2 = _find_floor(Vector2(x, z), water_level + 6.0, water_level - 1.0)
            if r2 != null and r2["position"].y > water_level + 0.3 and r2["normal"].y > 0.8:
                return r2["position"] + Vector3(0.0, 1.0, 0.0)
            z += step
        x += step
    # 3) last resort: above the middle of the land
    var c: Vector3 = land_aabb.get_center()
    return Vector3(c.x, water_level + 6.0, c.z)

func _spawn_player() -> void:
    var spawn: Vector3 = _pick_spawn()
    print("Spawning at ", spawn)
    player = PlayerScript.new()
    player.xr_active = xr_active
    player.water_level = water_level
    player.spawn_position = spawn
    player.spawn_yaw = 0.0
    player.position = spawn
    add_child(player)

# ---- desktop help overlay -----------------------------------------------------------------
func _build_desktop_help() -> void:
    var layer := CanvasLayer.new()
    var label := Label.new()
    label.text = "DESKTOP TEST MODE (no headset)\nClick = capture mouse   Esc = release\nWASD move   Space jump / swim up   R respawn\nV first/third person   X skin   C fur colour\nM mod menu   1-5 toggle mods (Fly, Long Arms, Platforms, Invisible, Sticky)\nHold Q / E = left / right platform   Fly: WASD + Space/Shift"
    label.position = Vector2(12.0, 10.0)
    layer.add_child(label)
    add_child(layer)
