class_name GameConst
extends RefCounted
## Shared constants for every subsystem (FROZEN CONTRACT — owned by the Lead).
## Never hard-code layer numbers, group names or phase ids elsewhere: use these.

# ---------------------------------------------------------------------------
# Graphics presets
# ---------------------------------------------------------------------------
enum QualityPreset { LOW, MEDIUM, HIGH, ULTRA }
const QUALITY_NAMES: Array[String] = ["Низкая", "Средняя", "Высокая", "Ультра"]

# ---------------------------------------------------------------------------
# Disaster timeline (seconds since the gameplay session started)
# ---------------------------------------------------------------------------
enum DisasterPhase {
	CALM,             ## 0..30 s  — sunny, city lives its normal life
	STORM_WARNING,    ## 30 s     — sky blackens, wind, rain, thunder, sirens
	TORNADO_FORMING,  ## 40 s     — EF5 funnel descends on the horizon
	TORNADO_ACTIVE,   ## touchdown → tornado roams and destroys
	DISSIPATING,      ## rope-out
	AFTERMATH,        ## light rain; player alive here = victory
}
const PHASE_NAMES: Array[String] = ["Штиль", "Штормовое предупреждение", "Формирование торнадо", "Торнадо EF5", "Торнадо слабеет", "Последствия"]
const TIME_STORM_START := 30.0
const TIME_TORNADO_FORM := 40.0          ## 10 s after sirens
const TORNADO_FORMATION_DURATION := 12.0 ## funnel descent → touchdown at ~52 s
const TORNADO_ACTIVE_DURATION := 300.0   ## seconds on the ground before rope-out
const TORNADO_DISSIPATE_DURATION := 20.0

# ---------------------------------------------------------------------------
# Destruction
# ---------------------------------------------------------------------------
enum DamageStage { INTACT, WINDOWS_BROKEN, ROOF_TORN, WALLS_COLLAPSED, RAZED }
enum Construction { WOOD_FRAME, BRICK, STEEL_CONCRETE, METAL_SHED }
## Wind speed (m/s) at which each construction type starts to reach each stage.
## Index = DamageStage (1..4). Used by the destruction system as baseline thresholds.
const STAGE_WIND_THRESHOLDS := {
	Construction.WOOD_FRAME:     [0.0, 32.0, 42.0, 55.0, 70.0],
	Construction.BRICK:          [0.0, 36.0, 50.0, 68.0, 85.0],
	Construction.STEEL_CONCRETE: [0.0, 42.0, 65.0, 90.0, 110.0],
	Construction.METAL_SHED:     [0.0, 28.0, 36.0, 46.0, 60.0],
}

# ---------------------------------------------------------------------------
# World
# ---------------------------------------------------------------------------
enum District { DOWNTOWN, COMMERCIAL, RESIDENTIAL, INDUSTRIAL, PARK, RURAL_FARM, FOREST }
const DISTRICT_NAMES: Array[String] = ["Даунтаун", "Торговый район", "Жилой пригород", "Промзона", "Парк", "Фермы", "Лес"]
const CHUNK_SIZE := 128.0            ## metres; one chunk == one city block incl. half of the surrounding roads
const WORLD_CHUNKS := 32             ## world is WORLD_CHUNKS x WORLD_CHUNKS chunks (4096 m x 4096 m)
const WORLD_HALF_EXTENT := CHUNK_SIZE * WORLD_CHUNKS * 0.5
const ROAD_WIDTH := 14.0             ## local street (2 lanes + parking each side); half of it lies in each chunk
const HIGHWAY_WIDTH := 28.0          ## highway corridor (4 lanes + shoulders)
const SIDEWALK_WIDTH := 3.0
const LANE_WIDTH := 3.5
const GROUND_Y := 0.0                ## the plains are flat: ground height is 0 everywhere
const BASEMENT_FLOOR_Y := -3.6

# ---------------------------------------------------------------------------
# Physics layers (bit values). Layer names are also set in project.godot.
# ---------------------------------------------------------------------------
const LAYER_WORLD := 1 << 0      ## ground, roads, foundations, static rubble
const LAYER_BUILDING := 1 << 1   ## building walls/roofs/floors (static, destructible)
const LAYER_PROP := 1 << 2       ## loose rigid props (furniture, bins, signs)
const LAYER_VEHICLE := 1 << 3
const LAYER_PLAYER := 1 << 4
const LAYER_NPC := 1 << 5
const LAYER_DEBRIS := 1 << 6     ## tornado debris / projectiles
const LAYER_TRIGGER := 1 << 7    ## Area3D: shelters, doors, interaction zones
const LAYER_RAGDOLL := 1 << 8

const MASK_STATIC := LAYER_WORLD | LAYER_BUILDING
const MASK_CHARACTER := LAYER_WORLD | LAYER_BUILDING | LAYER_PROP | LAYER_VEHICLE | LAYER_DEBRIS
const MASK_VEHICLE := LAYER_WORLD | LAYER_BUILDING | LAYER_PROP | LAYER_VEHICLE | LAYER_DEBRIS | LAYER_PLAYER | LAYER_NPC
const MASK_DEBRIS := LAYER_WORLD | LAYER_BUILDING | LAYER_PROP | LAYER_VEHICLE | LAYER_DEBRIS | LAYER_PLAYER | LAYER_NPC | LAYER_RAGDOLL
const MASK_RAGDOLL := LAYER_WORLD | LAYER_BUILDING | LAYER_PROP | LAYER_VEHICLE | LAYER_DEBRIS

# ---------------------------------------------------------------------------
# Scene-tree groups
# ---------------------------------------------------------------------------
const GROUP_PLAYER := &"player"
const GROUP_NPC := &"npc"
const GROUP_VEHICLE := &"vehicle"
const GROUP_BUILDING := &"building"
const GROUP_TORNADO := &"tornado"
const GROUP_SHELTER := &"shelter"           ## ShelterZone areas
const GROUP_INTERACTABLE := &"interactable" ## must implement get_interaction_text(actor) / interact(actor)
const GROUP_WIND_BODY := &"wind_body"       ## rigid bodies that receive aerodynamic forces
const GROUP_DEBRIS := &"debris"

# ---------------------------------------------------------------------------
# Surface / sound materials (used by debris_impact, footsteps, VFX)
# ---------------------------------------------------------------------------
const MAT_WOOD := &"wood"
const MAT_METAL := &"metal"
const MAT_GLASS := &"glass"
const MAT_CONCRETE := &"concrete"
const MAT_PLASTIC := &"plastic"
const MAT_PAPER := &"paper"
const MAT_FABRIC := &"fabric"
const MAT_FLESH := &"flesh"
const MAT_FOLIAGE := &"foliage"
const MAT_DIRT := &"dirt"

# ---------------------------------------------------------------------------
# Player / survival
# ---------------------------------------------------------------------------
const PLAYER_MAX_HEALTH := 100.0
const KNOCKDOWN_WIND_SPEED := 30.0   ## m/s effective wind that throws a standing human off their feet
const STAGGER_WIND_SPEED := 18.0     ## m/s wind that makes walking against it hard
const AIR_DENSITY := 1.225           ## kg/m^3
