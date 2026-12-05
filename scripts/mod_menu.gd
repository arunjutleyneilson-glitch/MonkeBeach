extends Node3D
## Classic Gorilla-Tag-style mod menu: a dark floating panel with grey buttons that turn red
## when enabled. Hovers above the left hand; you press buttons by poking them with the
## right-hand fingertip (a small white dot is shown while the menu is open).

signal mod_toggled(id: String, enabled: bool)

const ITEMS := [
    {"id": "fly", "label": "Fly"},
    {"id": "long_arms", "label": "Long Arms"},
    {"id": "platforms", "label": "Platforms"},
    {"id": "invisible_platforms", "label": "Invisible Platforms"},
    {"id": "sticky_platforms", "label": "Sticky Platforms"},
]

const PANEL_W := 0.38
const PANEL_H := 0.40
const BTN_W := 0.34
const BTN_H := 0.05
const ROW_TOP := 0.098
const ROW_STEP := 0.062

const COL_PANEL := Color(0.04, 0.04, 0.06)
const COL_TRIM := Color(0.55, 0.20, 0.85)
const COL_OFF := Color(0.18, 0.18, 0.21)
const COL_HOVER := Color(0.30, 0.30, 0.36)
const COL_ON := Color(0.82, 0.10, 0.12)

var states: Dictionary = {}
var _mats: Array = []
var _inside: Array = []
var _cooldown := 0.0
var cursor: MeshInstance3D = null

func _ready() -> void:
    for it in ITEMS:
        states[it["id"]] = false
        _inside.append(false)

    # purple trim (slightly bigger box behind) + dark panel
    var trim := _box(Vector3(PANEL_W + 0.012, PANEL_H + 0.012, 0.008), COL_TRIM)
    trim.position = Vector3(0.0, 0.0, -0.004)
    add_child(trim)
    var panel := _box(Vector3(PANEL_W, PANEL_H, 0.010), COL_PANEL)
    add_child(panel)

    add_child(_label("MONKE MOD MENU", Vector3(0.0, 0.168, 0.0125), 56, 0.00055, Color(0.85, 0.55, 1.0)))
    add_child(_label("poke with right finger  -  X closes", Vector3(0.0, -0.182, 0.0125), 36, 0.00045, Color(0.65, 0.65, 0.70)))

    for i in ITEMS.size():
        var b := _box(Vector3(BTN_W, BTN_H, 0.012), COL_OFF)
        b.position = Vector3(0.0, _row_y(i), 0.011)
        add_child(b)
        _mats.append(b.material_override)
        add_child(_label(ITEMS[i]["label"], Vector3(0.0, _row_y(i), 0.0185), 48, 0.0005, Color.WHITE))

    cursor = MeshInstance3D.new()
    var sm := SphereMesh.new()
    sm.radius = 0.012
    sm.height = 0.024
    sm.radial_segments = 8
    sm.rings = 4
    cursor.mesh = sm
    cursor.material_override = _mat(Color(1.0, 1.0, 1.0))
    cursor.top_level = true
    add_child(cursor)

    set_open(false)

func _row_y(i: int) -> float:
    return ROW_TOP - float(i) * ROW_STEP

func _mat(c: Color) -> StandardMaterial3D:
    var m := StandardMaterial3D.new()
    m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    m.albedo_color = c
    return m

func _box(size: Vector3, c: Color) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    var bm := BoxMesh.new()
    bm.size = size
    mi.mesh = bm
    mi.material_override = _mat(c)
    mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    return mi

func _label(text: String, pos: Vector3, font_size: int, pixel: float, c: Color) -> Label3D:
    var l := Label3D.new()
    l.text = text
    l.font_size = font_size
    l.pixel_size = pixel
    l.modulate = c
    l.outline_size = 0
    l.position = pos
    l.shaded = false
    return l

func set_open(v: bool) -> void:
    visible = v
    if cursor != null:
        cursor.visible = v

func is_open() -> bool:
    return visible

func set_state(id: String, on: bool) -> void:
    if not states.has(id):
        return
    states[id] = on
    _refresh_colors(-1)
    mod_toggled.emit(id, on)

func toggle_index(i: int) -> void:
    if i < 0 or i >= ITEMS.size():
        return
    var id: String = ITEMS[i]["id"]
    set_state(id, not bool(states[id]))

func _refresh_colors(hover: int) -> void:
    for i in ITEMS.size():
        var on: bool = states[ITEMS[i]["id"]]
        var c: Color = COL_ON if on else COL_OFF
        if i == hover:
            c = c.lightened(0.25) if on else COL_HOVER
        (_mats[i] as StandardMaterial3D).albedo_color = c

## Called every frame while open with the fingertip position in world space.
func update_poke(tip_world: Vector3, delta: float) -> void:
    if not visible:
        return
    _cooldown = maxf(0.0, _cooldown - delta)
    cursor.global_position = tip_world
    var local: Vector3 = global_transform.affine_inverse() * tip_world
    var hover := -1
    for i in ITEMS.size():
        var in_rect: bool = absf(local.x) < BTN_W * 0.5 and absf(local.y - _row_y(i)) < BTN_H * 0.5
        var near: bool = in_rect and local.z > -0.05 and local.z < 0.10
        var pressed: bool = in_rect and local.z > -0.05 and local.z < 0.04
        if near:
            hover = i
        if pressed and not _inside[i] and _cooldown <= 0.0:
            _cooldown = 0.35
            toggle_index(i)
        _inside[i] = pressed
    _refresh_colors(hover)
