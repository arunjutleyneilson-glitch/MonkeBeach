extends SceneTree
## Run once in CI (headless) so the default OpenXR action map (Quest Touch controller bindings,
## trigger/grip/thumbstick/buttons/haptics) exists as res://openxr_action_map.tres.
func _init() -> void:
    var map := OpenXRActionMap.new()
    map.create_default_action_sets()
    var err: int = ResourceSaver.save(map, "res://openxr_action_map.tres")
    print("openxr_action_map.tres saved, error code = ", err)
    quit()
