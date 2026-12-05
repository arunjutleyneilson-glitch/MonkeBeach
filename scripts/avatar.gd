extends Node3D
## The monke. Head follows the headset, hands follow the controllers, arms are solved with
## simple two-bone IK on the skeleton from the converted Gorilla Tag rig.
##
## Skeleton space notes (see tools/blend_to_glb.py): the monke faces -Z, its LEFT arm is on -X,
## all bones have identity rest rotation, so a bone's global rotation == its pose rotation chain.

const NECK_TO_HEAD := Vector3(0.0, 0.145, 0.0)  # Head bone origin -> centre of head (rest pose)
const WRIST_BACK := 0.06                        # palm centre -> wrist, along the hand (metres)
const BONES := ["Main", "Head",
    "UpperArm_L", "LowerArm_L", "Wrist_L",
    "UpperArm_R", "LowerArm_R", "Wrist_R"]

var skeleton: Skeleton3D = null
var model: Node = null
var idx: Dictionary = {}
var rest: Dictionary = {}
var ready_to_pose := false
var yaw := 0.0
var hand_rot := Basis()
var name_label: Label3D = null

func _ready() -> void:
    hand_rot = Basis(Vector3.RIGHT, PI * 0.5)   # fingers (-Y in rest pose) -> controller forward (-Z)
    name_label = Label3D.new()
    name_label.text = "MONKE"
    name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
    name_label.pixel_size = 0.0035
    name_label.font_size = 56
    name_label.outline_size = 14
    name_label.position = Vector3(0.0, 0.85, 0.0)
    name_label.no_depth_test = false
    add_child(name_label)

func set_player_name(n: String) -> void:
    if name_label:
        name_label.text = n

func load_skin(scene: PackedScene, fur_color: Color) -> void:
    ready_to_pose = false
    if model != null:
        remove_child(model)
        model.queue_free()
        model = null
        skeleton = null
    if scene == null:
        push_error("Avatar: monke scene is null")
        return
    model = scene.instantiate()
    add_child(model)
    skeleton = _find_skeleton(model)
    if skeleton == null:
        push_error("Avatar: no Skeleton3D found in monke model")
        return
    idx.clear()
    rest.clear()
    for n in BONES:
        var i: int = skeleton.find_bone(n)
        if i < 0:
            push_error("Avatar: bone '%s' not found" % n)
            return
        idx[n] = i
        rest[n] = skeleton.get_bone_global_rest(i).origin
    ready_to_pose = true
    _tint_fur(model, fur_color)

func _find_skeleton(n: Node) -> Skeleton3D:
    if n is Skeleton3D:
        return n
    for c in n.get_children():
        var r: Skeleton3D = _find_skeleton(c)
        if r != null:
            return r
    return null

func _tint_fur(n: Node, color: Color) -> void:
    if n is MeshInstance3D:
        var mi: MeshInstance3D = n
        if mi.mesh != null:
            for s in mi.mesh.get_surface_count():
                var m: Material = mi.mesh.surface_get_material(s)
                if m != null and m is BaseMaterial3D and m.resource_name.to_lower().contains("fur"):
                    var dup: BaseMaterial3D = m.duplicate()
                    dup.albedo_color = color
                    mi.set_surface_override_material(s, dup)
    for c in n.get_children():
        _tint_fur(c, color)

## head_xf / l_xf / r_xf are WORLD transforms of the tracked head and the two controllers.
func apply_pose(delta: float, head_xf: Transform3D, l_xf: Transform3D, r_xf: Transform3D, arm_scale: float = 1.0) -> void:
    if not ready_to_pose:
        return
    # Torso yaw follows where the head is looking (smoothed).
    var fwd: Vector3 = -head_xf.basis.z
    fwd.y = 0.0
    if fwd.length() > 0.25:
        var target: float = atan2(-fwd.x, -fwd.z)
        yaw = lerp_angle(yaw, target, 1.0 - exp(-10.0 * delta))
    var torso := Basis(Vector3.UP, yaw)

    # Head bone.
    var head_rel: Basis = torso.inverse() * head_xf.basis
    var q_head: Quaternion = head_rel.orthonormalized().get_rotation_quaternion()
    skeleton.set_bone_pose_rotation(idx["Head"], q_head)

    # Put the avatar so the centre of its head sits exactly on the tracked head position.
    var centre_local: Vector3 = rest["Head"] + head_rel * NECK_TO_HEAD
    global_transform = Transform3D(torso, head_xf.origin - torso * centre_local)

    _solve_arm("L", l_xf, arm_scale)
    _solve_arm("R", r_xf, arm_scale)

func _solve_arm(side: String, xf: Transform3D, arm_scale: float) -> void:
    var inv: Transform3D = skeleton.global_transform.affine_inverse()
    var s_rest: Vector3 = rest["UpperArm_" + side]
    var e_rest: Vector3 = rest["LowerArm_" + side]
    var w_rest: Vector3 = rest["Wrist_" + side]

    var wrist_world: Vector3 = xf.origin + xf.basis * Vector3(0.0, 0.0, WRIST_BACK)
    var t: Vector3 = inv * wrist_world

    # Long arms: the upper arm bone is scaled uniformly (lower arm inherits it), the wrist
    # cancels it so the hand keeps its size. Uniform scales commute with rotations -> no shear.
    var l1: float = s_rest.distance_to(e_rest) * arm_scale
    var l2: float = e_rest.distance_to(w_rest) * arm_scale
    var to_t: Vector3 = t - s_rest
    var d_raw: float = to_t.length()
    var dir: Vector3 = to_t / maxf(d_raw, 0.0001)
    var d: float = clampf(d_raw, absf(l1 - l2) + 0.01, l1 + l2 - 0.005)

    var a: float = (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
    var h: float = sqrt(maxf(l1 * l1 - a * a, 0.0))

    # Elbow points out to the side, slightly down and back.
    var out_sign: float = -1.0 if side == "L" else 1.0
    var pole := Vector3(out_sign * 0.6, -0.25, 0.55)
    pole = pole - dir * pole.dot(dir)
    if pole.length() < 0.001:
        pole = Vector3(0.0, 0.0, 1.0)
    pole = pole.normalized()

    var elbow: Vector3 = s_rest + dir * a + pole * h
    var wrist: Vector3 = s_rest + dir * d

    var q1 := Quaternion((e_rest - s_rest).normalized(), (elbow - s_rest).normalized())
    var q2 := Quaternion((w_rest - e_rest).normalized(), (wrist - elbow).normalized())
    var hand_b: Basis = (inv.basis * xf.basis * hand_rot).orthonormalized()
    var q3: Quaternion = hand_b.get_rotation_quaternion()

    skeleton.set_bone_pose_scale(idx["UpperArm_" + side], Vector3.ONE * arm_scale)
    skeleton.set_bone_pose_scale(idx["LowerArm_" + side], Vector3.ONE)
    skeleton.set_bone_pose_scale(idx["Wrist_" + side], Vector3.ONE / arm_scale)
    skeleton.set_bone_pose_rotation(idx["UpperArm_" + side], q1)
    skeleton.set_bone_pose_rotation(idx["LowerArm_" + side], q1.inverse() * q2)
    skeleton.set_bone_pose_rotation(idx["Wrist_" + side], q2.inverse() * q3)
