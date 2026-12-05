# Monke Beach (VR)

Gorilla-Tag-style VR game for Meta Quest, built with **Godot 4.6** (OpenXR, Compatibility renderer).

* Your **arms are your legs**: push or pull on any surface with a hand, the monke moves the opposite way. Let go while swinging to launch yourself.
* **Third-person view**: the camera floats behind/above the monke; its head and hands mirror yours.
* **Water physics**: buoyancy, drag, splashes, underwater tint, and swimming by stroking with your hands under water.
* **Collision safety**: body movement is swept, hands are swept + overlap tested, map colliders are double-sided, plus a kill plane that respawns you.

## Get the APK with GitHub (no Unity licence, no local install)

1. Create a new GitHub repository and push **all** files of this project to it (keep the `.github` folder - easiest with `git` or GitHub Desktop; the web uploader often skips hidden folders).
2. Open the **Actions** tab. The **Build Quest APK** workflow starts on push (or press *Run workflow*).
3. When it is green, open the run and download the artifact **MonkeBeach-quest-apk**.
4. Sideload `MonkeBeach.apk` to the headset (SideQuest, or `adb install MonkeBeach.apk`). It appears under *Unknown Sources* in the Quest library.

## Controls (Quest)

| Input | Action |
|---|---|
| Hand against surface + move | push / pull yourself |
| Right thumbstick left/right | snap turn |
| Right stick click | toggle third / first person |
| Right **A** | next skin (Normal, Lava, Stone) |
| Right **B** | next fur colour |
| Left menu or **Y** | respawn |

## Mod menu

Press **left X** to open the menu above your left hand, then **poke a button with your right fingertip** (a white dot shows where it is). Enabled mods turn red.

| Mod | What it does |
|---|---|
| Fly | Hold the **right trigger** to fly where you are looking. Let go to hover. |
| Long Arms | Doubles your reach (and the monke's arms stretch to match). Change `LONG_ARM_SCALE` in `player.gd`. |
| Platforms | Hold a **grip** to drop a solid platform under that hand; release to remove it. |
| Invisible Platforms | Same, but the platform cannot be seen. |
| Sticky Platforms | Platforms (green) that your body clings to. |

Desktop test mode: **M** opens the menu, **1-5** toggle the mods, hold **Q / E** for the left / right platform, and with Fly on use WASD + Space / Shift.

## Test on desktop (no headset)

Open the folder in Godot 4.6 and press Play. WASD, mouse (click to capture), Space = jump/swim up, V view, X skin, C colour, R respawn.

## Project layout

* `scripts/main.gd` - builds XR, sky, the map (materials, colliders, water level), spawns the player
* `scripts/player.gd` - locomotion, water physics, camera rig, respawn (all tuning constants at the top)
* `scripts/mod_menu.gd` - the floating mod menu
* `scripts/avatar.gd` - skinned monke + arm IK driven by headset/controllers
* `scripts/water.gdshader`, `scripts/splash.gd` - water look and splash particles
* `assets/map` - Beach.fbx + textures; `assets/character` - monke `.glb` files
* `tools/blend_to_glb.py` - how the `.blend` rigs were converted (no Blender needed)
* `.github/workflows/build-apk.yml`, `export_presets.cfg` - the APK build

## If something goes wrong

* **Build fails**: open the failed step in Actions and send me the red lines.
* **App opens as a flat window on Quest instead of VR**: install the *Godot OpenXR Vendors* plugin (AssetLib) and enable Meta Quest in the export preset's XR features.
* **Controllers do nothing**: the workflow generates `openxr_action_map.tres`; if that step failed, open the project in Godot once (Project Settings > XR > OpenXR > Action Map) so it is created and commit it.
* **Third person feels uncomfortable**: right stick click switches to first person, or change `CAM_THIRD` in `player.gd`.

## Credits / licences

Monke rig and textures: Gorilla Tag rig pack, Creative Commons 3.0 (`assets/character/LICENSE.txt`) - give attribution and check the share-alike terms if you release the game.
