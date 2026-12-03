class_name PropCatalog
extends RefCounted
## Catalogue of every placeable / physical object id (FROZEN CONTRACT — owned by the Lead).
##
## * Agent 3 (Assets) MUST provide a detailed mesh + collision shape for every id below.
## * Agent 2 (World) places them (MultiMesh while dormant, real bodies when needed).
## * Agent 4 (Destruction/Pools) turns them into rigid bodies when the wind exceeds `wind`.
##
## Fields:
##   cat    : category (&"street", &"nature", &"interior", &"debris", &"farm")
##   mass   : kg
##   size   : approximate bounding box (metres, x = width, y = height, z = depth), pivot at bottom centre
##   cd     : aerodynamic drag coefficient
##   wind   : wind speed (m/s) needed to tear the object loose / topple it (anchored strength)
##   mat    : surface material (GameConst.MAT_*), drives impact sounds and VFX
##   anchored: true = bolted/rooted (bends or snaps before flying), false = loose (rolls & slides early)

const CAT_STREET := &"street"
const CAT_NATURE := &"nature"
const CAT_INTERIOR := &"interior"
const CAT_DEBRIS := &"debris"
const CAT_FARM := &"farm"

const DATA := {
	# ---------------- street furniture ----------------
	&"trash_can":       {"cat": CAT_STREET, "mass": 15.0,  "size": Vector3(0.6, 1.0, 0.6),  "cd": 1.0, "wind": 17.0, "mat": &"plastic",  "anchored": false},
	&"dumpster":        {"cat": CAT_STREET, "mass": 300.0, "size": Vector3(2.0, 1.4, 1.2),  "cd": 1.1, "wind": 46.0, "mat": &"metal",    "anchored": false},
	&"bench":           {"cat": CAT_STREET, "mass": 40.0,  "size": Vector3(1.8, 0.9, 0.6),  "cd": 1.2, "wind": 32.0, "mat": &"wood",     "anchored": true},
	&"street_lamp":     {"cat": CAT_STREET, "mass": 150.0, "size": Vector3(0.4, 7.0, 1.6),  "cd": 0.9, "wind": 58.0, "mat": &"metal",    "anchored": true},
	&"traffic_light":   {"cat": CAT_STREET, "mass": 120.0, "size": Vector3(0.5, 6.0, 3.5),  "cd": 1.0, "wind": 54.0, "mat": &"metal",    "anchored": true},
	&"stop_sign":       {"cat": CAT_STREET, "mass": 12.0,  "size": Vector3(0.8, 2.5, 0.1),  "cd": 1.2, "wind": 30.0, "mat": &"metal",    "anchored": true},
	&"road_sign":       {"cat": CAT_STREET, "mass": 20.0,  "size": Vector3(1.2, 2.8, 0.1),  "cd": 1.2, "wind": 30.0, "mat": &"metal",    "anchored": true},
	&"fire_hydrant":    {"cat": CAT_STREET, "mass": 80.0,  "size": Vector3(0.4, 0.8, 0.4),  "cd": 0.8, "wind": 120.0, "mat": &"metal",   "anchored": true},
	&"mailbox":         {"cat": CAT_STREET, "mass": 40.0,  "size": Vector3(0.5, 1.2, 0.5),  "cd": 1.0, "wind": 38.0, "mat": &"metal",    "anchored": true},
	&"newspaper_box":   {"cat": CAT_STREET, "mass": 25.0,  "size": Vector3(0.5, 1.1, 0.5),  "cd": 1.0, "wind": 25.0, "mat": &"metal",    "anchored": false},
	&"billboard":       {"cat": CAT_STREET, "mass": 600.0, "size": Vector3(8.0, 10.0, 0.6), "cd": 1.3, "wind": 48.0, "mat": &"metal",    "anchored": true},
	&"bus_stop":        {"cat": CAT_STREET, "mass": 250.0, "size": Vector3(4.0, 2.6, 1.6),  "cd": 1.2, "wind": 42.0, "mat": &"metal",    "anchored": true},
	&"cardboard_box":   {"cat": CAT_STREET, "mass": 2.0,   "size": Vector3(0.5, 0.4, 0.4),  "cd": 1.1, "wind": 7.0,  "mat": &"paper",    "anchored": false},
	&"fence_segment":   {"cat": CAT_STREET, "mass": 25.0,  "size": Vector3(2.5, 1.2, 0.1),  "cd": 1.2, "wind": 26.0, "mat": &"wood",     "anchored": true},
	&"flower_bed":      {"cat": CAT_STREET, "mass": 200.0, "size": Vector3(2.0, 0.5, 1.0),  "cd": 1.0, "wind": 90.0, "mat": &"dirt",     "anchored": true},
	&"bicycle":         {"cat": CAT_STREET, "mass": 14.0,  "size": Vector3(0.5, 1.0, 1.7),  "cd": 0.9, "wind": 15.0, "mat": &"metal",    "anchored": false},
	&"shopping_cart":   {"cat": CAT_STREET, "mass": 20.0,  "size": Vector3(0.6, 1.0, 1.0),  "cd": 0.9, "wind": 13.0, "mat": &"metal",    "anchored": false},
	&"traffic_cone":    {"cat": CAT_STREET, "mass": 3.0,   "size": Vector3(0.4, 0.7, 0.4),  "cd": 0.9, "wind": 10.0, "mat": &"plastic",  "anchored": false},
	&"road_barrier":    {"cat": CAT_STREET, "mass": 60.0,  "size": Vector3(2.0, 1.0, 0.5),  "cd": 1.1, "wind": 34.0, "mat": &"plastic",  "anchored": false},
	&"power_pole":      {"cat": CAT_STREET, "mass": 500.0, "size": Vector3(2.2, 10.0, 0.4), "cd": 0.9, "wind": 52.0, "mat": &"wood",     "anchored": true},
	&"picnic_table":    {"cat": CAT_STREET, "mass": 60.0,  "size": Vector3(2.0, 0.8, 1.6),  "cd": 1.2, "wind": 34.0, "mat": &"wood",     "anchored": false},
	&"vending_machine": {"cat": CAT_STREET, "mass": 300.0, "size": Vector3(1.0, 1.9, 0.8),  "cd": 1.1, "wind": 50.0, "mat": &"metal",    "anchored": false},
	&"gas_pump":        {"cat": CAT_STREET, "mass": 250.0, "size": Vector3(0.8, 1.8, 0.6),  "cd": 1.0, "wind": 62.0, "mat": &"metal",    "anchored": true},
	&"pallet":          {"cat": CAT_STREET, "mass": 20.0,  "size": Vector3(1.2, 0.15, 1.0), "cd": 1.1, "wind": 18.0, "mat": &"wood",     "anchored": false},
	&"barrel":          {"cat": CAT_STREET, "mass": 25.0,  "size": Vector3(0.6, 0.9, 0.6),  "cd": 0.9, "wind": 20.0, "mat": &"metal",    "anchored": false},
	&"tire":            {"cat": CAT_STREET, "mass": 10.0,  "size": Vector3(0.7, 0.7, 0.25), "cd": 0.9, "wind": 16.0, "mat": &"plastic",  "anchored": false},
	&"bbq_grill":       {"cat": CAT_STREET, "mass": 30.0,  "size": Vector3(0.9, 1.1, 0.6),  "cd": 1.0, "wind": 22.0, "mat": &"metal",    "anchored": false},
	&"lawn_chair":      {"cat": CAT_STREET, "mass": 4.0,   "size": Vector3(0.6, 0.8, 0.6),  "cd": 1.2, "wind": 11.0, "mat": &"plastic",  "anchored": false},
	&"siren_pole":      {"cat": CAT_STREET, "mass": 400.0, "size": Vector3(1.2, 12.0, 1.2), "cd": 0.9, "wind": 72.0, "mat": &"metal",    "anchored": true},
	&"parking_meter":   {"cat": CAT_STREET, "mass": 18.0,  "size": Vector3(0.3, 1.4, 0.3),  "cd": 0.9, "wind": 48.0, "mat": &"metal",    "anchored": true},
	&"puddle":          {"cat": CAT_STREET, "mass": 0.0,   "size": Vector3(2.0, 0.01, 1.5), "cd": 0.0, "wind": 9999.0, "mat": &"dirt",   "anchored": true},
	# ---------------- nature ----------------
	&"tree_deciduous":  {"cat": CAT_NATURE, "mass": 1500.0, "size": Vector3(6.0, 9.0, 6.0), "cd": 0.6, "wind": 58.0, "mat": &"wood",     "anchored": true},
	&"tree_pine":       {"cat": CAT_NATURE, "mass": 1000.0, "size": Vector3(4.0, 12.0, 4.0), "cd": 0.6, "wind": 52.0, "mat": &"wood",    "anchored": true},
	&"bush":            {"cat": CAT_NATURE, "mass": 40.0,  "size": Vector3(1.5, 1.2, 1.5),  "cd": 0.8, "wind": 42.0, "mat": &"foliage",  "anchored": true},
	&"branch":          {"cat": CAT_NATURE, "mass": 4.0,   "size": Vector3(0.3, 0.3, 2.0),  "cd": 1.0, "wind": 11.0, "mat": &"wood",     "anchored": false},
	&"leaf_pile":       {"cat": CAT_NATURE, "mass": 0.0,   "size": Vector3(1.2, 0.1, 1.2),  "cd": 0.0, "wind": 9999.0, "mat": &"foliage", "anchored": true},
	&"rock":            {"cat": CAT_NATURE, "mass": 400.0, "size": Vector3(1.2, 0.8, 1.0),  "cd": 0.8, "wind": 150.0, "mat": &"concrete", "anchored": true},
	# ---------------- farm ----------------
	&"hay_bale":        {"cat": CAT_FARM,   "mass": 250.0, "size": Vector3(1.6, 1.2, 1.6),  "cd": 1.0, "wind": 40.0, "mat": &"foliage",  "anchored": false},
	&"silo":            {"cat": CAT_FARM,   "mass": 8000.0, "size": Vector3(5.0, 14.0, 5.0), "cd": 0.8, "wind": 75.0, "mat": &"metal",   "anchored": true},
	&"water_tank":      {"cat": CAT_FARM,   "mass": 900.0, "size": Vector3(2.5, 3.0, 2.5),  "cd": 0.8, "wind": 55.0, "mat": &"metal",    "anchored": false},
	&"tractor":         {"cat": CAT_FARM,   "mass": 4000.0, "size": Vector3(2.2, 2.8, 4.0), "cd": 0.9, "wind": 70.0, "mat": &"metal",    "anchored": false},
	# ---------------- interior ----------------
	&"sofa":            {"cat": CAT_INTERIOR, "mass": 60.0, "size": Vector3(2.0, 0.9, 0.9),  "cd": 1.1, "wind": 34.0, "mat": &"fabric",  "anchored": false},
	&"armchair":        {"cat": CAT_INTERIOR, "mass": 30.0, "size": Vector3(0.9, 0.9, 0.9),  "cd": 1.1, "wind": 28.0, "mat": &"fabric",  "anchored": false},
	&"table":           {"cat": CAT_INTERIOR, "mass": 30.0, "size": Vector3(1.6, 0.75, 0.9), "cd": 1.2, "wind": 30.0, "mat": &"wood",    "anchored": false},
	&"chair":           {"cat": CAT_INTERIOR, "mass": 6.0,  "size": Vector3(0.5, 0.9, 0.5),  "cd": 1.2, "wind": 16.0, "mat": &"wood",    "anchored": false},
	&"tv":              {"cat": CAT_INTERIOR, "mass": 15.0, "size": Vector3(1.1, 0.7, 0.1),  "cd": 1.1, "wind": 24.0, "mat": &"glass",   "anchored": false},
	&"lamp":            {"cat": CAT_INTERIOR, "mass": 4.0,  "size": Vector3(0.4, 1.6, 0.4),  "cd": 1.0, "wind": 15.0, "mat": &"metal",   "anchored": false},
	&"painting":        {"cat": CAT_INTERIOR, "mass": 3.0,  "size": Vector3(0.9, 0.6, 0.05), "cd": 1.2, "wind": 14.0, "mat": &"wood",    "anchored": true},
	&"fridge":          {"cat": CAT_INTERIOR, "mass": 80.0, "size": Vector3(0.8, 1.8, 0.7),  "cd": 1.0, "wind": 45.0, "mat": &"metal",   "anchored": false},
	&"kitchen_counter": {"cat": CAT_INTERIOR, "mass": 100.0, "size": Vector3(2.0, 0.9, 0.6), "cd": 1.0, "wind": 52.0, "mat": &"wood",    "anchored": true},
	&"stove":           {"cat": CAT_INTERIOR, "mass": 60.0, "size": Vector3(0.7, 0.9, 0.6),  "cd": 1.0, "wind": 44.0, "mat": &"metal",   "anchored": false},
	&"bookshelf":       {"cat": CAT_INTERIOR, "mass": 50.0, "size": Vector3(1.0, 2.0, 0.35), "cd": 1.1, "wind": 36.0, "mat": &"wood",    "anchored": false},
	&"books":           {"cat": CAT_INTERIOR, "mass": 2.0,  "size": Vector3(0.3, 0.25, 0.2), "cd": 1.0, "wind": 9.0,  "mat": &"paper",   "anchored": false},
	&"rug":             {"cat": CAT_INTERIOR, "mass": 5.0,  "size": Vector3(2.0, 0.02, 3.0), "cd": 1.3, "wind": 20.0, "mat": &"fabric",  "anchored": false},
	&"bed":             {"cat": CAT_INTERIOR, "mass": 70.0, "size": Vector3(1.6, 0.6, 2.0),  "cd": 1.1, "wind": 40.0, "mat": &"fabric",  "anchored": false},
	&"wardrobe":        {"cat": CAT_INTERIOR, "mass": 70.0, "size": Vector3(1.2, 2.1, 0.6),  "cd": 1.1, "wind": 40.0, "mat": &"wood",    "anchored": false},
	&"door":            {"cat": CAT_INTERIOR, "mass": 20.0, "size": Vector3(0.9, 2.1, 0.05), "cd": 1.2, "wind": 30.0, "mat": &"wood",    "anchored": true},
	&"washing_machine": {"cat": CAT_INTERIOR, "mass": 70.0, "size": Vector3(0.6, 0.85, 0.6), "cd": 1.0, "wind": 46.0, "mat": &"metal",   "anchored": false},
	&"plant_pot":       {"cat": CAT_INTERIOR, "mass": 8.0,  "size": Vector3(0.4, 0.9, 0.4),  "cd": 1.0, "wind": 16.0, "mat": &"foliage", "anchored": false},
	&"desk":            {"cat": CAT_INTERIOR, "mass": 35.0, "size": Vector3(1.4, 0.75, 0.7), "cd": 1.1, "wind": 32.0, "mat": &"wood",    "anchored": false},
	&"office_chair":    {"cat": CAT_INTERIOR, "mass": 12.0, "size": Vector3(0.6, 1.1, 0.6),  "cd": 1.1, "wind": 18.0, "mat": &"plastic", "anchored": false},
	&"computer":        {"cat": CAT_INTERIOR, "mass": 8.0,  "size": Vector3(0.6, 0.5, 0.3),  "cd": 1.0, "wind": 17.0, "mat": &"plastic", "anchored": false},
	&"kitchenware":     {"cat": CAT_INTERIOR, "mass": 1.0,  "size": Vector3(0.3, 0.2, 0.3),  "cd": 1.0, "wind": 9.0,  "mat": &"metal",   "anchored": false},
	&"stairs":          {"cat": CAT_INTERIOR, "mass": 400.0, "size": Vector3(1.0, 3.0, 3.5), "cd": 1.0, "wind": 80.0, "mat": &"wood",    "anchored": true},
	&"shop_shelf":      {"cat": CAT_INTERIOR, "mass": 60.0, "size": Vector3(2.0, 1.8, 0.5),  "cd": 1.1, "wind": 38.0, "mat": &"metal",   "anchored": false},
	# ---------------- debris (produced by destruction; never placed by the world) ----------------
	&"plank":           {"cat": CAT_DEBRIS, "mass": 12.0,  "size": Vector3(0.2, 0.05, 3.0), "cd": 1.2, "wind": 0.0, "mat": &"wood",      "anchored": false},
	&"beam":            {"cat": CAT_DEBRIS, "mass": 120.0, "size": Vector3(0.3, 0.3, 5.0),  "cd": 1.0, "wind": 0.0, "mat": &"wood",      "anchored": false},
	&"steel_beam":      {"cat": CAT_DEBRIS, "mass": 300.0, "size": Vector3(0.3, 0.4, 6.0),  "cd": 1.0, "wind": 0.0, "mat": &"metal",     "anchored": false},
	&"brick_chunk":     {"cat": CAT_DEBRIS, "mass": 15.0,  "size": Vector3(0.5, 0.3, 0.4),  "cd": 1.0, "wind": 0.0, "mat": &"concrete",  "anchored": false},
	&"concrete_chunk":  {"cat": CAT_DEBRIS, "mass": 120.0, "size": Vector3(1.2, 0.6, 0.9),  "cd": 1.0, "wind": 0.0, "mat": &"concrete",  "anchored": false},
	&"metal_sheet":     {"cat": CAT_DEBRIS, "mass": 18.0,  "size": Vector3(2.0, 0.02, 1.2), "cd": 1.3, "wind": 0.0, "mat": &"metal",     "anchored": false},
	&"roof_panel":      {"cat": CAT_DEBRIS, "mass": 40.0,  "size": Vector3(3.0, 0.1, 2.0),  "cd": 1.3, "wind": 0.0, "mat": &"wood",      "anchored": false},
	&"wall_panel":      {"cat": CAT_DEBRIS, "mass": 150.0, "size": Vector3(3.0, 2.5, 0.2),  "cd": 1.2, "wind": 0.0, "mat": &"wood",      "anchored": false},
	&"tree_trunk":      {"cat": CAT_DEBRIS, "mass": 600.0, "size": Vector3(0.6, 0.6, 7.0),  "cd": 0.8, "wind": 0.0, "mat": &"wood",      "anchored": false},
	&"car_wreck":       {"cat": CAT_DEBRIS, "mass": 1300.0, "size": Vector3(1.8, 1.3, 4.3), "cd": 0.9, "wind": 0.0, "mat": &"metal",     "anchored": false},
	&"rubble_pile":     {"cat": CAT_DEBRIS, "mass": 0.0,   "size": Vector3(8.0, 1.5, 8.0),  "cd": 0.0, "wind": 9999.0, "mat": &"concrete", "anchored": true},
}

## Props that are pure decoration (never become physical bodies).
const DECAL_ONLY := [&"puddle", &"leaf_pile", &"rubble_pile"]


static func has(id: StringName) -> bool:
	return DATA.has(id)


static func get_info(id: StringName) -> Dictionary:
	return DATA.get(id, {})


static func get_mass(id: StringName) -> float:
	return float(DATA.get(id, {}).get("mass", 10.0))


static func get_size(id: StringName) -> Vector3:
	return DATA.get(id, {}).get("size", Vector3.ONE)


static func get_drag_cd(id: StringName) -> float:
	return float(DATA.get(id, {}).get("cd", 1.0))


static func get_wind_threshold(id: StringName) -> float:
	return float(DATA.get(id, {}).get("wind", 9999.0))


static func get_material(id: StringName) -> StringName:
	return DATA.get(id, {}).get("mat", &"concrete")


static func is_anchored(id: StringName) -> bool:
	return bool(DATA.get(id, {}).get("anchored", false))


static func is_physical(id: StringName) -> bool:
	return DATA.has(id) and not DECAL_ONLY.has(id) and get_mass(id) > 0.0


## Frontal area used for drag (largest face of the bounding box), m^2.
static func get_frontal_area(id: StringName) -> float:
	var s := get_size(id)
	return maxf(s.x * s.y, maxf(s.z * s.y, s.x * s.z))


static func ids_in_category(cat: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in DATA:
		if DATA[id]["cat"] == cat:
			out.append(id)
	return out
