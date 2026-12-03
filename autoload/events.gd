extends Node
## Global event bus — autoload `Events` (FROZEN CONTRACT — owned by the Lead).
##
## Every cross-system notification travels through here so subsystems never hold
## hard references to each other. Rules:
##  * Emit with `Events.<signal>.emit(...)`, listen with `Events.<signal>.connect(...)`.
##  * Never add/rename a signal without updating docs/ARCHITECTURE.md (Lead approval).
##  * Payload node references may become invalid next frame: check `is_instance_valid`.
@warning_ignore_start("unused_signal")

# ------------------------------------------------------------------ game flow
signal game_session_started                                   ## gameplay scene ready, player spawned (A1)
signal game_session_ended(victory: bool, stats: Dictionary)   ## A1 shows the result screen
signal pause_changed(paused: bool)                            ## A1
signal quality_changed(preset: int)                           ## Settings: GameConst.QualityPreset (A1)
signal audio_settings_changed                                 ## Settings → Audio (A1 → A8)
signal loading_progress(ratio: float, label: String)          ## World/Game → loading screen

# ------------------------------------------------------------------ disaster timeline (A5)
signal disaster_phase_changed(phase: int, previous: int)      ## GameConst.DisasterPhase
signal sirens_started
signal sirens_stopped
signal lightning_strike(position: Vector3, intensity: float)  ## ground hit point; A8 plays delayed thunder
signal lightning_flash(intensity: float)                      ## sheet lightning (no ground hit)

# ------------------------------------------------------------------ tornado (A4)
signal tornado_spawned(tornado: Node3D)
signal tornado_touchdown(tornado: Node3D)
signal tornado_dissipated(tornado: Node3D)
signal tornado_path_changed(tornado: Node3D, new_heading: Vector3)
signal tornado_size_changed(tornado: Node3D, core_radius: float)

# ------------------------------------------------------------------ destruction (A4)
signal building_damaged(building: Node3D, stage: int)         ## GameConst.DamageStage
signal building_destroyed(building: Node3D)                   ## reached RAZED
signal window_shattered(position: Vector3, normal: Vector3, count: int)
signal debris_spawned(body: RigidBody3D)
signal debris_impact(position: Vector3, impulse: float, material: StringName)
signal prop_detached(prop_id: StringName, position: Vector3)
signal tree_uprooted(position: Vector3)
signal pole_snapped(position: Vector3)
signal power_line_sparked(position: Vector3)

# ------------------------------------------------------------------ world (A2)
signal chunk_loaded(coord: Vector2i)
signal chunk_unloaded(coord: Vector2i)
signal world_ready                                            ## initial area around spawn generated

# ------------------------------------------------------------------ player (A6)
signal player_spawned(player: Node3D)
signal player_health_changed(health: float, max_health: float)
signal player_damaged(amount: float, source: StringName)
signal player_died(cause: StringName)
signal player_knocked_down
signal player_recovered
signal player_entered_vehicle(vehicle: Node3D)
signal player_exited_vehicle(vehicle: Node3D)
signal player_shelter_changed(protection: float)              ## 0 exposed … 1 safe
signal camera_mode_changed(first_person: bool)
signal interaction_available(text: String)                    ## "" = nothing to interact with (HUD hides the button)

# ------------------------------------------------------------------ NPC & traffic (A7)
signal npc_panicked(npc: Node3D)
signal npc_ragdolled(npc: Node3D)
signal npc_died(npc: Node3D)
signal npc_scream(position: Vector3)
signal vehicle_horn(position: Vector3, duration: float)
signal vehicle_abandoned(vehicle: Node3D)
signal vehicle_wrecked(vehicle: Node3D)

# ------------------------------------------------------------------ presentation requests (any → A1/A8)
signal camera_shake(intensity: float, duration: float)
signal hud_message(text: String, duration: float)              ## big banner text on the HUD
