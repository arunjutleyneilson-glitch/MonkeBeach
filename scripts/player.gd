extends CharacterBody3D
## Player rig.
##
## This node is the "virtual playspace anchor" (A). The real tracked head/hands live in the
## playspace, so  world pose of anything tracked = A * (tracked local pose).
##   * Locomotion: hands are sphere colliders. A hand pushed/dragged against a surface "sticks";
##     the body is moved the opposite way (Gorilla Tag style). Releasing launches you.
##   * Third person: the XROrigin is offset behind/above A, so the camera looks at the monke
##     (whose head/hands mirror your real head/hands) from behind.
##   * Water: buoyancy, drag, swimming strokes with the hands, splashes, underwater tint.
##   * Safety: all body motion is swept (never teleports through geometry), hand motion is
##     swept + overlap-tested, trimesh colliders are double sided, and there is a kill plane +
##     respawn button.

const AvatarScript = preload("res://scripts/avatar.gd")
const SplashScript = preload("res://scripts/splash.gd")
const MenuScript = preload("res://scripts/mod_menu.gd")

# ---- tuning -------------------------------------------------------------------------------
const GRAVITY := 9.8
const WORLD_MASK := 1
const HAND_RADIUS := 0.07
const MAX_HAND_STEP := 0.7          # max body shove per physics frame from hand contact (m)
const JUMP_MULT := 1.15             # launch speed multiplier when letting go of a surface
const MAX_LAUNCH := 8.5
const MIN_LAUNCH := 1.2
const VEL_HISTORY := 6
const SNAP_TURN_DEG := 30.0
const MAX_SPEED := 14.0
const KILL_Y := -60.0

const WATER_DRAG := 2.6             # 1/s at full submersion
const BUOYANCY := 1.12              # >1 floats (head stays above water)
const SWIM_GAIN := 5.0              # hand-stroke thrust
const MAX_SWIM_SPEED := 5.5
const BODY_HALF_HEIGHT := 0.5

const CAM_THIRD := Vector3(0.0, 0.55, 2.6)   # camera offset from the monke, in monke yaw space

# ---- mods ---------------------------------------------------------------------------------
const FLY_SPEED := 9.0              # hold right trigger, fly where you look
const FLY_DRAG := 3.5
const LONG_ARM_SCALE := 2.0         # arm reach multiplier
const PLATFORM_SIZE := Vector3(0.55, 0.05, 0.55)
const PLATFORM_DROP := 0.13         # platform sits this far below the hand (so you can rest on it)
const GRIP_ON := 0.6                # grip pressure that spawns a platform

# ---- set by main.gd -----------------------------------------------------------------------
var xr_active := false
var water_level := -1.0e9
var spawn_position := Vector3.ZERO
var spawn_yaw := 0.0
var third_person := true

# ---- nodes --------------------------------------------------------------------------------
var origin: XROrigin3D
var xr_camera: XRCamera3D
var debug_camera: Camera3D
var head_node: Node3D
var hands: Array[XRController3D] = []
var head_shape: CollisionShape3D
var body_shape: CollisionShape3D
var avatar = null      # avatar.gd instance
var splash = null      # splash.gd instance
var underwater_quad: MeshInstance3D

# ---- tracking state -----------------------------------------------------------------------
var head_local := Transform3D(Basis(), Vector3(0.0, 1.6, 0.0))
var hand_local: Array[Transform3D] = [Transform3D(), Transform3D()]
var prev_local: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var last_hand_world: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var hand_vel: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var touching: Array[bool] = [false, false]
var hand_in_water: Array[bool] = [false, false]
var vel_hist: Array = [[], []]
var _inited := false
var _turn_latched := false
var _gripping := false
var _on_ground := false
var _last_submerge := 0.0

# ---- mod state ----------------------------------------------------------------------------
var menu = null                     # mod_menu.gd instance
var mods: Dictionary = {
    "fly": false, "long_arms": false, "platforms": false,
    "invisible_platforms": false, "sticky_platforms": false}
var platform_bodies: Array = [null, null]
var _stuck := false
var _launch_cd := 0.0

# ---- skins --------------------------------------------------------------------------------
var skins: Array[PackedScene] = []
var skin_index := 0
var color_index := 0
var fur_colors: Array[Color] = [
    Color(1.00, 0.55, 0.15), Color(0.20, 0.75, 0.85), Color(0.95, 0.35, 0.55),
    Color(0.45, 0.85, 0.35), Color(0.60, 0.45, 0.95), Color(0.18, 0.18, 0.20)]

# ---- query helpers ------------------------------------------------------------------------
var _hand_shape := SphereShape3D.new()
var _hq := PhysicsShapeQueryParameters3D.new()

# ---- desktop debug ------------------------------------------------------------------------
var _dbg_pitch := 0.0

func _ready() -> void:
    collision_layer = 2
    collision_mask = WORLD_MASK
    motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
    max_slides = 6

    head_shape = CollisionShape3D.new()
    var hs := SphereShape3D.new()
    hs.radius = 0.17
    head_shape.shape = hs
    add_child(head_shape)

    body_shape = CollisionShape3D.new()
    var cs := CapsuleShape3D.new()
    cs.radius = 0.2
    cs.height = 0.9
    body_shape.shape = cs
    add_child(body_shape)

    origin = XROrigin3D.new()
    origin.name = "XROrigin"
    add_child(origin)
    origin.position = CAM_THIRD if third_person else Vector3.ZERO

    if xr_active:
        xr_camera = XRCamera3D.new()
        xr_camera.name = "XRCamera"
        xr_camera.near = 0.05
        xr_camera.far = 1500.0
        origin.add_child(xr_camera)
        xr_camera.current = true
        head_node = xr_camera
        for side in ["left_hand", "right_hand"]:
            var c := XRController3D.new()
            c.name = "Left" if side == "left_hand" else "Right"
            c.tracker = StringName(side)
            c.pose = &"grip"
            origin.add_child(c)
            hands.append(c)
        hands[0].button_pressed.connect(_on_button.bind(0))
        hands[1].button_pressed.connect(_on_button.bind(1))
    else:
        debug_camera = Camera3D.new()
        debug_camera.name = "DebugCamera"
        debug_camera.near = 0.05
        debug_camera.far = 1500.0
        origin.add_child(debug_camera)
        debug_camera.transform = Transform3D(Basis(), Vector3(0.0, 1.6, 0.0))
        debug_camera.current = true
        head_node = debug_camera

    _hand_shape.radius = HAND_RADIUS
    _hq.shape = _hand_shape
    _hq.collision_mask = WORLD_MASK
    _hq.collide_with_bodies = true
    _hq.collide_with_areas = false
    _hq.margin = 0.01

    _build_underwater_overlay()

    splash = SplashScript.new()
    splash.top_level = true
    add_child(splash)

    avatar = AvatarScript.new()
    avatar.top_level = true       # avatar lives in world space, we pose it every frame
    add_child(avatar)
    for path in ["res://assets/character/monke_normal.glb",
            "res://assets/character/monke_lava.glb",
            "res://assets/character/monke_stone.glb"]:
        var ps: PackedScene = load(path)
        if ps != null:
            skins.append(ps)
    _apply_skin()

    menu = MenuScript.new()
    menu.top_level = true
    add_child(menu)
    menu.mod_toggled.connect(_on_mod_toggled)

func _build_underwater_overlay() -> void:
    underwater_quad = MeshInstance3D.new()
    var q := QuadMesh.new()
    q.size = Vector2(3.0, 3.0)
    var m := StandardMaterial3D.new()
    m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    m.albedo_color = Color(0.08, 0.38, 0.62, 0.55)
    m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    m.no_depth_test = true
    m.cull_mode = BaseMaterial3D.CULL_DISABLED
    m.render_priority = 100
    q.material = m
    underwater_quad.mesh = q
    underwater_quad.position = Vector3(0.0, 0.0, -0.12)
    underwater_quad.visible = false
    underwater_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    head_node.add_child(underwater_quad)

func _apply_skin() -> void:
    if skins.is_empty():
        return
    var tint: Color = fur_colors[color_index] if skin_index == 0 else Color.WHITE
    avatar.load_skin(skins[skin_index], tint)

func _on_button(button_name: String, hand: int) -> void:
    if hand == 1:
        if button_name == "ax_button":          # A: next skin
            skin_index = (skin_index + 1) % maxi(skins.size(), 1)
            _apply_skin()
        elif button_name == "by_button":        # B: next fur colour
            color_index = (color_index + 1) % fur_colors.size()
            _apply_skin()
        elif button_name == "primary_click":    # right stick click: first / third person
            toggle_view()
    else:
        if button_name == "ax_button":                                    # left X: mod menu
            menu.set_open(not menu.is_open())
        elif button_name == "menu_button" or button_name == "by_button":  # left menu / Y: respawn
            respawn()

func toggle_view() -> void:
    third_person = not third_person
    origin.position = CAM_THIRD if third_person else Vector3.ZERO

# ---- mods ---------------------------------------------------------------------------------
func _on_mod_toggled(id: String, enabled: bool) -> void:
    mods[id] = enabled
    if id == "long_arms":
        _reset_hand_anchors()
        for i in 2:
            prev_local[i] = _eff_hand(i).origin
    if id == "fly" and enabled:
        _stuck = false
    _haptic(1, 0.5)

## Hand pose in playspace, with the Long Arms reach multiplier applied around the shoulders.
func _eff_hand(i: int) -> Transform3D:
    var t: Transform3D = hand_local[i]
    if mods["long_arms"]:
        var pivot: Vector3 = head_local.origin + Vector3(0.0, -0.2, 0.0)
        t.origin = pivot + (t.origin - pivot) * LONG_ARM_SCALE
    return t

func _fly_move(delta: float) -> void:
    var thrust := false
    var dir := Vector3.ZERO
    if xr_active:
        if hands[1].get_float("trigger") > 0.4:
            thrust = true
            dir = (global_transform.basis * head_local.basis) * Vector3(0.0, 0.0, -1.0)
    else:
        var b: Basis = global_transform.basis * debug_camera.transform.basis
        if Input.is_key_pressed(KEY_W): dir -= b.z
        if Input.is_key_pressed(KEY_S): dir += b.z
        if Input.is_key_pressed(KEY_A): dir -= b.x
        if Input.is_key_pressed(KEY_D): dir += b.x
        if Input.is_key_pressed(KEY_SPACE): dir += Vector3.UP
        if Input.is_key_pressed(KEY_SHIFT): dir -= Vector3.UP
        thrust = dir.length() > 0.01
    if thrust:
        velocity = velocity.lerp(dir.normalized() * FLY_SPEED, 1.0 - exp(-6.0 * delta))
    else:
        velocity *= maxf(0.0, 1.0 - FLY_DRAG * delta)

func _update_platforms() -> void:
    var enabled: bool = mods["platforms"] or mods["invisible_platforms"] or mods["sticky_platforms"]
    for i in 2:
        var grip := 0.0
        if enabled:
            if xr_active:
                grip = hands[i].get_float("grip")
            elif Input.is_key_pressed(KEY_Q if i == 0 else KEY_E):
                grip = 1.0
        if enabled and grip > GRIP_ON:
            if platform_bodies[i] == null:
                platform_bodies[i] = _spawn_platform(i)
        elif platform_bodies[i] != null:
            platform_bodies[i].queue_free()
            platform_bodies[i] = null

func _spawn_platform(i: int) -> StaticBody3D:
    var hxf: Transform3D = global_transform * _eff_hand(i)
    var f: Vector3 = -hxf.basis.z
    f.y = 0.0
    var yaw := 0.0
    if f.length() > 0.1:
        yaw = atan2(-f.x, -f.z)
    var body := StaticBody3D.new()
    body.collision_layer = 1
    body.collision_mask = 0
    var cs := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = PLATFORM_SIZE
    cs.shape = box
    body.add_child(cs)
    var mi := MeshInstance3D.new()
    var bm := BoxMesh.new()
    bm.size = PLATFORM_SIZE
    mi.mesh = bm
    var m := StandardMaterial3D.new()
    m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    m.albedo_color = Color(0.30, 0.90, 0.35) if mods["sticky_platforms"] else Color(0.35, 0.55, 0.95)
    mi.material_override = m
    mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    mi.visible = not mods["invisible_platforms"]
    body.add_child(mi)
    if mods["sticky_platforms"]:
        body.set_meta("sticky", true)
    var world: Node = get_parent()          # Main sits at the origin, so local == world
    world.add_child(body)
    body.transform = Transform3D(Basis(Vector3.UP, yaw), hxf.origin - Vector3(0.0, PLATFORM_DROP, 0.0))
    return body

func _update_menu(delta: float) -> void:
    if not menu.is_open():
        return
    var cam_space: Transform3D = origin.global_transform    # where you actually see your hands
    var head_w: Vector3 = head_node.global_position
    var pos: Vector3 = (cam_space * hand_local[0]).origin + Vector3(0.0, 0.24, 0.0)
    var z: Vector3 = (head_w - pos).normalized()
    var x: Vector3 = Vector3.UP.cross(z)
    if x.length() < 0.01:
        x = Vector3.RIGHT
    x = x.normalized()
    var y: Vector3 = z.cross(x)
    menu.global_transform = Transform3D(Basis(x, y, z), pos)
    var tip: Vector3 = (cam_space * hand_local[1]) * Vector3(0.0, 0.0, -0.08)
    menu.update_poke(tip, delta)

# ---- tracking -----------------------------------------------------------------------------
func _sample_tracking() -> void:
    if xr_active:
        head_local = xr_camera.transform
        for i in 2:
            if hands[i].get_has_tracking_data():
                hand_local[i] = hands[i].transform
    else:
        head_local = debug_camera.transform
        _fake_hands()

func _fake_hands() -> void:
    var t: float = Time.get_ticks_msec() / 1000.0
    var moving: float = clampf(Vector2(velocity.x, velocity.z).length() / 3.0, 0.0, 1.0)
    var swing: float = sin(t * 6.0) * 0.22 * moving
    var tilt := Basis(Vector3.RIGHT, deg_to_rad(-50.0))
    hand_local[0] = Transform3D(tilt, Vector3(-0.24, 1.12, -0.28 + swing))
    hand_local[1] = Transform3D(tilt, Vector3(0.24, 1.12, -0.28 - swing))

# ---- main loop ----------------------------------------------------------------------------
func _physics_process(delta: float) -> void:
    if delta <= 0.0:
        return
    _sample_tracking()
    if not _inited:
        _inited = true
        _reset_hand_anchors()
        for i in 2:
            prev_local[i] = _eff_hand(i).origin

    # Colliders follow the real head position inside the playspace.
    head_shape.position = head_local.origin
    body_shape.position = head_local.origin + Vector3(0.0, -0.30, 0.0)

    _gripping = false
    _launch_cd = maxf(0.0, _launch_cd - delta)
    var flying: bool = mods["fly"]
    if xr_active:
        _handle_turning()
        _hand_locomotion(delta)
    elif not flying:
        _desktop_move(delta)
    _update_platforms()

    if flying:
        _fly_move(delta)                  # no gravity, no buoyancy
    else:
        if not _gripping and not _stuck:
            velocity.y -= GRAVITY * delta
        _water_forces(delta)
    velocity = velocity.limit_length(MAX_SPEED)

    move_and_slide()

    _on_ground = false
    _stuck = false
    for k in get_slide_collision_count():
        var col := get_slide_collision(k)
        if col.get_normal().y > 0.55:
            _on_ground = true
        var obj: Object = col.get_collider()
        if obj != null and obj.has_meta("sticky") and _launch_cd <= 0.0 and not flying:
            _stuck = true                 # sticky platform: cling to it
    if _stuck:
        velocity = Vector3.ZERO
    elif _on_ground and not flying:
        var f: float = pow(0.03, delta)   # ground friction
        velocity.x *= f
        velocity.z *= f

    _safety_check()

func _process(delta: float) -> void:
    _sample_tracking()
    var a: Transform3D = global_transform
    var arm_scale: float = LONG_ARM_SCALE if mods["long_arms"] else 1.0
    avatar.apply_pose(delta, a * head_local, a * _eff_hand(0), a * _eff_hand(1), arm_scale)
    _update_menu(delta)
    underwater_quad.visible = head_node.global_position.y < water_level
    if not xr_active:
        debug_camera.transform = Transform3D(Basis(Vector3.RIGHT, _dbg_pitch), Vector3(0.0, 1.6, 0.0))
        if Input.is_key_pressed(KEY_R):
            respawn()

# ---- locomotion ---------------------------------------------------------------------------
func _handle_turning() -> void:
    var stick: Vector2 = hands[1].get_vector2("primary")
    if absf(stick.x) > 0.7:
        if not _turn_latched:
            _turn_latched = true
            turn_about_head(-signf(stick.x) * deg_to_rad(SNAP_TURN_DEG))
    elif absf(stick.x) < 0.3:
        _turn_latched = false

func turn_about_head(angle: float) -> void:
    var pivot: Vector3 = global_transform * head_local.origin
    var t: Transform3D = global_transform
    t.origin = pivot + (t.origin - pivot).rotated(Vector3.UP, angle)
    t.basis = Basis(Vector3.UP, angle) * t.basis
    global_transform = t
    _reset_hand_anchors()

func _reset_hand_anchors() -> void:
    for i in 2:
        last_hand_world[i] = global_transform * _eff_hand(i).origin
        touching[i] = false
        vel_hist[i].clear()

func _hand_hits(from: Vector3, to: Vector3) -> bool:
    var space := get_world_3d().direct_space_state
    _hq.transform = Transform3D(Basis(), to)
    _hq.motion = Vector3.ZERO
    if not space.intersect_shape(_hq, 1).is_empty():
        return true
    var motion: Vector3 = to - from
    if motion.length() > 0.002:
        _hq.transform = Transform3D(Basis(), from)
        _hq.motion = motion
        var r: PackedFloat32Array = space.cast_motion(_hq)
        _hq.motion = Vector3.ZERO
        if r.size() >= 2 and r[0] < 1.0:
            return true
    return false

func _hand_locomotion(delta: float) -> void:
    var a: Transform3D = global_transform
    var push := Vector3.ZERO
    var any_touch := false
    var released_vel := Vector3.ZERO
    var released_count := 0

    for i in 2:
        var c_local: Vector3 = _eff_hand(i).origin
        var desired: Vector3 = a * c_local
        var v_phys: Vector3 = (a.basis * (c_local - prev_local[i])) / delta
        prev_local[i] = c_local
        hand_vel[i] = v_phys
        vel_hist[i].append(v_phys)
        if vel_hist[i].size() > VEL_HISTORY:
            vel_hist[i].pop_front()

        if _hand_hits(last_hand_world[i], desired):
            push += last_hand_world[i] - desired        # hand stays put, body moves instead
            any_touch = true
            if not touching[i]:
                touching[i] = true
                _haptic(i, 0.45)
        elif touching[i]:
            touching[i] = false
            var avg := Vector3.ZERO
            for v in vel_hist[i]:
                avg += v
            if vel_hist[i].size() > 0:
                avg /= float(vel_hist[i].size())
            released_vel += avg
            released_count += 1

    if any_touch:
        _gripping = true
        velocity = Vector3.ZERO
        if push.length() > MAX_HAND_STEP:
            push = push.normalized() * MAX_HAND_STEP
        move_and_collide(push)
    elif released_count > 0:
        var launch: Vector3 = -(released_vel / float(released_count)) * JUMP_MULT
        if launch.length() >= MIN_LAUNCH:
            velocity = launch.limit_length(MAX_LAUNCH)
            _launch_cd = 0.3

    a = global_transform
    for i in 2:
        if not touching[i]:
            last_hand_world[i] = a * _eff_hand(i).origin

func _haptic(i: int, amp: float) -> void:
    if xr_active:
        hands[i].trigger_haptic_pulse("haptic", 0.0, amp, 0.07, 0.0)

# ---- desktop debug controls (no headset) --------------------------------------------------
func _unhandled_input(event: InputEvent) -> void:
    if xr_active:
        return
    if event is InputEventMouseButton and event.pressed:
        Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
    elif event is InputEventKey and event.pressed and not event.echo:
        match event.keycode:
            KEY_ESCAPE:
                Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
            KEY_V:
                toggle_view()
            KEY_M:
                menu.set_open(not menu.is_open())
            KEY_1: menu.toggle_index(0)
            KEY_2: menu.toggle_index(1)
            KEY_3: menu.toggle_index(2)
            KEY_4: menu.toggle_index(3)
            KEY_5: menu.toggle_index(4)
            KEY_X:
                skin_index = (skin_index + 1) % maxi(skins.size(), 1)
                _apply_skin()
            KEY_C:
                color_index = (color_index + 1) % fur_colors.size()
                _apply_skin()
    elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
        turn_about_head(-event.relative.x * 0.003)
        _dbg_pitch = clampf(_dbg_pitch - event.relative.y * 0.003, -1.3, 1.3)

func _desktop_move(delta: float) -> void:
    var dir := Vector3.ZERO
    var b: Basis = global_transform.basis
    if Input.is_key_pressed(KEY_W): dir -= b.z
    if Input.is_key_pressed(KEY_S): dir += b.z
    if Input.is_key_pressed(KEY_A): dir -= b.x
    if Input.is_key_pressed(KEY_D): dir += b.x
    dir.y = 0.0
    if dir.length() > 0.0:
        dir = dir.normalized()
    var speed: float = 4.0 if _last_submerge < 0.2 else 2.2
    var k: float = 1.0 - exp(-10.0 * delta)
    velocity.x = lerpf(velocity.x, dir.x * speed, k)
    velocity.z = lerpf(velocity.z, dir.z * speed, k)
    if Input.is_key_pressed(KEY_SPACE):
        if _on_ground:
            velocity.y = 5.0
            _launch_cd = 0.3
        elif _last_submerge > 0.3:
            velocity.y = minf(velocity.y + 18.0 * delta, 3.0)

# ---- water --------------------------------------------------------------------------------
func _water_forces(delta: float) -> void:
    if water_level < -1.0e8:
        return
    var head_w: Vector3 = global_transform * head_local.origin
    var centre_y: float = head_w.y - 0.30
    var f: float = clampf((water_level - (centre_y - BODY_HALF_HEIGHT)) / (2.0 * BODY_HALF_HEIGHT), 0.0, 1.0)

    # Body entering / leaving the water.
    if (f > 0.05) != (_last_submerge > 0.05) and absf(velocity.y) > 1.4:
        splash.burst(Vector3(head_w.x, water_level, head_w.z), absf(velocity.y) * 0.35)
    _last_submerge = f

    if f > 0.0:
        velocity.y += GRAVITY * BUOYANCY * f * delta
        velocity *= maxf(0.0, 1.0 - WATER_DRAG * f * delta)

    # Hands: splash + swim strokes (only when not gripping a surface).
    if xr_active:
        for i in 2:
            var hw: Vector3 = global_transform * _eff_hand(i).origin
            var wet: bool = hw.y < water_level
            if wet != hand_in_water[i]:
                hand_in_water[i] = wet
                if hand_vel[i].length() > 0.9:
                    splash.burst(Vector3(hw.x, water_level, hw.z), hand_vel[i].length() * 0.5)
                    _haptic(i, 0.25)
            if wet and not touching[i]:
                velocity += -hand_vel[i] * SWIM_GAIN * delta
        if f > 0.0 and velocity.length() > MAX_SWIM_SPEED and not _gripping:
            velocity = velocity.limit_length(maxf(MAX_SWIM_SPEED, velocity.length() * 0.97))

# ---- safety / respawn ---------------------------------------------------------------------
func _safety_check() -> void:
    var p: Vector3 = global_position
    if p.y < KILL_Y or not p.is_finite():
        respawn()

func respawn() -> void:
    global_transform = Transform3D(Basis(Vector3.UP, spawn_yaw), spawn_position)
    velocity = Vector3.ZERO
    _reset_hand_anchors()
    for i in 2:
        prev_local[i] = _eff_hand(i).origin
