class_name InteriorFurnisher
extends RefCounted
## Fills a building's `interior_slots` (from Assets.build_building) with furniture prop ids.
## Pure data + thread-safe: returns [{id: StringName, xform: Transform3D}] in BUILDING space.
##
## Slot contract (Assets): {transform: Transform3D (room centre on the floor), room: StringName,
## size: Vector2 (x = width, y = depth)}. Room-local +Z points to the building front.
## Furniture keeps clear of the front door corridor and the basement hatch (`keep_clear`).

const MAX_PER_ROOM := 40


class Room:
	var xf: Transform3D
	var half: Vector2
	var placed: Array[Rect2] = []
	var keep_clear: Array[Vector3] = []   # room-local points with clearance radius 1.15 m
	var out: Array[Dictionary]
	var count := 0
	var budget := 0

	## Places `id` with its footprint centred at room-local (x, z), rotated by yaw; y = height.
	func put(id: StringName, x: float, z: float, yaw: float, y := 0.0, check := true) -> bool:
		if count >= budget:
			return false
		var size := PropCatalog.get_size(id)
		var swap := absf(sin(yaw)) > 0.7
		var hx := (size.z if swap else size.x) * 0.5
		var hz := (size.x if swap else size.z) * 0.5
		if absf(x) + hx > half.x + 0.05 or absf(z) + hz > half.y + 0.05:
			return false
		var r := Rect2(x - hx, z - hz, hx * 2.0, hz * 2.0)
		if check and y < 0.3:
			for p in placed:
				if p.intersects(r):
					return false
			for k in keep_clear:
				var closest := Vector2(clampf(k.x, r.position.x, r.end.x), clampf(k.z, r.position.y, r.end.y))
				if closest.distance_to(Vector2(k.x, k.z)) < 1.15:
					return false
		if y < 0.3:
			placed.append(r)
		out.append({"id": id, "xform": xf * Transform3D(Basis(Vector3.UP, yaw), Vector3(x, y, z))})
		count += 1
		return true


## slots: Assets interior_slots; door: building-space door transform; keep_clear: building-space points.
## density: 0..1 multiplier of optional clutter; cap: max props for the whole building.
static func furnish(slots: Array, door: Transform3D, keep_clear: Array[Vector3], rng: RandomNumberGenerator, density: float, cap: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sorted := slots.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a["transform"] as Transform3D).origin.y < (b["transform"] as Transform3D).origin.y)
	var door_clear := door.origin - door.basis.z * 1.2
	for slot: Dictionary in sorted:
		if out.size() >= cap:
			break
		var room := Room.new()
		room.xf = slot.get("transform", Transform3D.IDENTITY)
		var sz: Vector2 = slot.get("size", Vector2(4.0, 4.0))
		room.half = sz * 0.5
		room.out = out
		room.budget = mini(MAX_PER_ROOM, cap - out.size())
		var inv := room.xf.affine_inverse()
		var clear_points: Array[Vector3] = [door_clear, door.origin - door.basis.z * 2.4]
		clear_points.append_array(keep_clear)
		for p in clear_points:
			var lp := inv * p
			if absf(lp.y) < 1.5:
				room.keep_clear.append(lp)
		var kind := StringName(slot.get("room", &"living"))
		match kind:
			&"living", &"lobby", &"hall":
				_living(room, rng, density)
			&"kitchen", &"dining":
				_kitchen(room, rng, density)
			&"bedroom":
				_bedroom(room, rng, density)
			&"office":
				_office(room, rng, density)
			&"shop", &"store":
				_shop(room, rng, density)
			&"storage", &"garage", &"barn", &"warehouse":
				_storage(room, rng, density)
			&"bathroom", &"laundry":
				_laundry(room, rng, density)
			_:
				_generic(room, rng, density)
	return out


static func _living(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	var hx := r.half.x
	var hz := r.half.y
	r.put(&"sofa", 0.0, -hz + 0.55, 0.0)
	r.put(&"rug", 0.0, -hz + 2.3, 0.0)
	if not r.put(&"tv", -hx + 0.12, -hz + 2.0, PI * 0.5, 0.55):
		r.put(&"tv", 0.0, hz - 0.12, PI, 0.55)
	r.put(&"armchair", hx - 0.6, -hz + 1.6, -PI * 0.5)
	r.put(&"lamp", -hx + 0.35, -hz + 0.35, 0.0)
	r.put(&"painting", rng.randf_range(-0.5, 0.5), -hz + 0.03, 0.0, 1.45, false)
	if rng.randf() < 0.5 + 0.4 * dens:
		r.put(&"bookshelf", hx - 0.25, hz - 1.2, -PI * 0.5)
	if rng.randf() < dens:
		r.put(&"plant_pot", hx - 0.3, -hz + 0.3, 0.0)
	if rng.randf() < dens:
		r.put(&"books", hx - 0.6, hz - 0.6, rng.randf() * TAU)
	if rng.randf() < 0.6 * dens:
		r.put(&"table", 0.0, 0.4, 0.0)


static func _kitchen(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	var hx := r.half.x
	var hz := r.half.y
	var cx := -hx + 1.05
	if r.put(&"kitchen_counter", cx, -hz + 0.32, 0.0):
		r.put(&"kitchenware", cx - 0.5, -hz + 0.3, rng.randf() * TAU, 0.9, false)
		if rng.randf() < dens:
			r.put(&"kitchenware", cx + 0.45, -hz + 0.3, rng.randf() * TAU, 0.9, false)
	r.put(&"stove", cx + 1.4, -hz + 0.32, 0.0)
	r.put(&"fridge", hx - 0.45, -hz + 0.4, 0.0)
	if r.put(&"table", 0.0, 0.3, 0.0):
		r.put(&"chair", -0.45, -0.35, 0.0, 0.0, false)
		r.put(&"chair", 0.45, -0.35, 0.0, 0.0, false)
		r.put(&"chair", -0.45, 0.95, PI, 0.0, false)
		if rng.randf() < 0.7:
			r.put(&"chair", 0.45, 0.95, PI, 0.0, false)
		if rng.randf() < dens:
			r.put(&"kitchenware", 0.2, 0.3, 0.0, 0.76, false)
	if rng.randf() < 0.5:
		r.put(&"washing_machine", hx - 0.35, hz - 0.9, -PI * 0.5)
	if rng.randf() < dens:
		r.put(&"plant_pot", -hx + 0.3, hz - 0.4, 0.0)


static func _bedroom(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	var hx := r.half.x
	var hz := r.half.y
	r.put(&"bed", rng.randf_range(-0.4, 0.4), -hz + 1.02, 0.0)
	r.put(&"wardrobe", hx - 0.32, -hz + 1.0, -PI * 0.5)
	r.put(&"lamp", -hx + 0.3, -hz + 0.3, 0.0)
	r.put(&"rug", 0.0, 0.6, 0.0)
	r.put(&"painting", 0.0, -hz + 0.03, 0.0, 1.6, false)
	if rng.randf() < 0.5:
		r.put(&"desk", -hx + 0.75, hz - 0.5, PI)
		r.put(&"chair", -hx + 0.75, hz - 1.15, 0.0)
	if rng.randf() < dens:
		r.put(&"books", hx - 0.4, hz - 0.4, rng.randf() * TAU)
	if rng.randf() < dens:
		r.put(&"plant_pot", hx - 0.3, hz - 1.0, 0.0)


static func _office(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	var hx := r.half.x
	var hz := r.half.y
	var cols := clampi(floori((hx * 2.0 - 1.0) / 2.6), 1, 6)
	var rows := clampi(floori((hz * 2.0 - 1.5) / 2.8), 1, 5)
	for ix in cols:
		for iz in rows:
			var x := -hx + 1.3 + ix * ((hx * 2.0 - 2.6) / maxf(cols - 1, 1))
			var z := -hz + 1.0 + iz * 2.8
			if r.put(&"desk", x, z, 0.0):
				r.put(&"computer", x + rng.randf_range(-0.3, 0.3), z - 0.1, 0.0, 0.75, false)
				r.put(&"office_chair", x, z + 0.75, PI, 0.0, false)
	if rng.randf() < 0.6 + 0.4 * dens:
		r.put(&"bookshelf", -hx + 0.2, hz - 1.0, PI * 0.5)
	if rng.randf() < dens:
		r.put(&"plant_pot", hx - 0.3, hz - 0.3, 0.0)
	if rng.randf() < dens:
		r.put(&"plant_pot", -hx + 0.3, -hz + 0.3, 0.0)


static func _shop(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	var hx := r.half.x
	var hz := r.half.y
	r.put(&"kitchen_counter", hx - 1.3, hz - 1.6, PI)
	var rows := clampi(floori((hz * 2.0 - 3.5) / 2.2), 1, 6)
	for iz in rows:
		var z := -hz + 0.8 + iz * 2.2
		var x := -hx + 1.3
		while x < hx - 1.3:
			r.put(&"shop_shelf", x, z, 0.0)
			x += 2.6
	if rng.randf() < dens:
		r.put(&"cardboard_box", -hx + 0.4, hz - 0.5, rng.randf() * TAU)
	if rng.randf() < dens:
		r.put(&"plant_pot", -hx + 0.3, hz - 1.2, 0.0)


static func _storage(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	var hx := r.half.x
	var hz := r.half.y
	var x := -hx + 1.1
	while x < hx - 1.1:
		r.put(&"shop_shelf", x, -hz + 0.3, 0.0)
		x += 2.3
	var n := int(3 + 6 * dens)
	for i in n:
		var id: StringName = [&"cardboard_box", &"barrel", &"pallet", &"cardboard_box", &"tire"][rng.randi() % 5]
		r.put(id, rng.randf_range(-hx + 0.6, hx - 0.6), rng.randf_range(-hz + 1.2, hz - 0.6), rng.randf() * TAU)


static func _laundry(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	r.put(&"washing_machine", -r.half.x + 0.35, -r.half.y + 0.35, 0.0)
	if rng.randf() < dens:
		r.put(&"plant_pot", r.half.x - 0.3, -r.half.y + 0.3, 0.0)


static func _generic(r: Room, rng: RandomNumberGenerator, dens: float) -> void:
	if r.put(&"table", 0.0, 0.0, 0.0):
		r.put(&"chair", -0.45, -0.7, 0.0, 0.0, false)
		r.put(&"chair", 0.45, 0.7, PI, 0.0, false)
	r.put(&"lamp", -r.half.x + 0.3, -r.half.y + 0.3, 0.0)
	if rng.randf() < dens:
		r.put(&"bookshelf", r.half.x - 0.2, 0.0, -PI * 0.5)
