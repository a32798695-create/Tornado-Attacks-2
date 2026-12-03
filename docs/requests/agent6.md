# Agent 6 — contract notes and requests (Player / CameraRig / Vehicle)

## Additions beyond ARCHITECTURE §4 (all duck-type safe, nothing removed)

### Vehicle (`res://vehicles/vehicle.gd`)
- Front is **+Z** (verified: full throttle 3 s → +17.1 m along +Z, 0.0 m lateral). Positive steer = right.
- `set_controls(throttle, steer, brake = 0.0, handbrake = false)`: a negative throttle brakes while the
  car rolls forward faster than 1 m/s, then engages reverse (max 28 km/h). Use `brake` to stop without
  reversing (AI drivers: brake = 1.0, throttle = 0).
- `get_seat_transform()`: origin = H-point on the driver's cushion, **−Z = vehicle front**, Y up
  (A7's `seat_at(seat, forward)` matches). `get_seat_local_transform()` is the same in car space.
- `get_interaction_position(actor) -> Vector3`: closest point on the car body to the actor; the player
  measures the 2.5 m interaction range to it when an interactable provides it (optional extension
  for any interactable).
- `are_lights_on()`, `are_wipers_on()`, `is_alarm_active()`, `is_glass_broken()`, `wake_up()`,
  `get_driver_head_position()`, `rpm`, `gear`, `health`, `max_health`, `dimensions`.
- `static get_rain_intensity()`: reads `rain_amount` of the first node in group `weather_system`
  (WeatherSystem). Reading the `rain_intensity` shader global back is editor-only.
- Crashes: a driver that has `take_damage(amount: float, source: StringName)` receives
  `&"vehicle_crash"` damage above Δv 9 m/s.

### Player (`res://actors/player/player.gd`)
- `take_damage(amount, source = &"generic")`, `enter_vehicle(v) -> bool`, `exit_vehicle()`,
  `teleport_to(xform: Transform3D)` (no-op while driving or dead; ends a tumble), `is_in_basement()`,
  `get_tumble_body()`, `get_motion_origin()`, `get_motion_velocity()`, public `stamina`, `stagger`,
  `effective_wind`, `raw_wind_speed`, `sprinting`, `crouching`.
- `Events.player_shelter_changed(protection)` fires on a protection change ≥ 0.05, on becoming
  exposed/sheltered, and whenever the basement state flips (building 0.85 → its basement 0.95).
- A building hatch / door should move the player with `teleport_to()`; protection comes from
  `WorldIndex.get_protection_at()` (ShelterZone), basement = below `BASEMENT_FLOOR_Y + 2.5`.

### CameraRig (`res://actors/player/camera_rig.gd`)
- `set_target(node)`, `set_first_person(enabled)`, `toggle_camera()`, `is_first_person()`,
  `add_shake(intensity, duration)`, `camera: Camera3D`. First person hides render layer 20
  (`Player.AVATAR_LAYER`, 1 << 19) — keep that layer free for the player's own body.

## Requests to other owners
- A8 `audio/sound_director.gd:136` calls `RenderingServer.global_shader_parameter_get(&"rain_intensity")`,
  which is editor-only (error spam on real renderers). Read WeatherSystem.rain_amount via the
  `weather_system` group instead.
- A1 `PlayerInput`: `crouch` has no gamepad binding (suggest B on foot — B is handbrake only in vehicles).
- A1 `GameState._parse_debug_args()` runs deferred, so a main scene's `_ready()` sees empty
  `debug_args`; tests must read `OS.get_cmdline_user_args()` themselves.
- A7 `HumanoidRig` has no `limp` pose; the player maps it to `lying` for the rig.
