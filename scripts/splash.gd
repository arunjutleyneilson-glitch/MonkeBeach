extends Node3D
## Small pool of one-shot particle bursts used for water splashes.

const POOL_SIZE := 8
var _pool: Array = []
var _next := 0

func _ready() -> void:
    var mesh := SphereMesh.new()
    mesh.radius = 0.5
    mesh.height = 1.0
    mesh.radial_segments = 6
    mesh.rings = 3
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_color = Color(0.85, 0.95, 1.0, 0.85)
    mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    mesh.material = mat
    for i in POOL_SIZE:
        var p := CPUParticles3D.new()
        p.mesh = mesh
        p.one_shot = true
        p.emitting = false
        p.amount = 28
        p.lifetime = 0.75
        p.explosiveness = 1.0
        p.direction = Vector3.UP
        p.spread = 38.0
        p.gravity = Vector3(0.0, -9.8, 0.0)
        p.initial_velocity_min = 1.2
        p.initial_velocity_max = 3.2
        p.scale_amount_min = 0.03
        p.scale_amount_max = 0.07
        p.top_level = true
        add_child(p)
        _pool.append(p)

func burst(pos: Vector3, strength: float = 1.0) -> void:
    if _pool.is_empty():
        return
    var p: CPUParticles3D = _pool[_next]
    _next = (_next + 1) % _pool.size()
    p.global_position = pos
    var s: float = clampf(strength, 0.4, 2.0)
    p.initial_velocity_min = 1.0 * s
    p.initial_velocity_max = 3.0 * s
    p.restart()
    p.emitting = true
