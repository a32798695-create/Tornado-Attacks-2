class_name RagdollPool
extends RefCounted
## Global budget for simulated humanoid ragdolls — `Settings.q(&"max_ragdolls")` (re-read on every
## request, so quality changes apply immediately; call `enforce_budget()` to shrink at once).
##
## Static registry (no autoload needed): every HumanoidRig asks `request()` before it builds
## physics bodies. When the budget is full the pool FREEZES a victim — the oldest / farthest /
## already-settled ragdoll of lower or equal priority — which bakes its pose into the skeleton and
## frees its rigid bodies (it stays on the ground as a static body). Frozen corpses are capped too:
## beyond `budget * FROZEN_FACTOR` the oldest one is RECYCLED (its owner gets `ragdoll_recycled`
## and decides: get up, or despawn).
## A request that finds no acceptable victim is denied; the rig then plays an animated knockdown.

const FROZEN_FACTOR := 3
## Ragdolls still flying faster than this (m/s) close to the focus are not frozen mid-air.
const AIRBORNE_SPEED := 3.0
const AIRBORNE_PROTECT_DIST := 35.0

# untyped on purpose: a static Array[HumanoidRig] would keep the scripts alive at exit (leak)
static var _active: Array = []
static var _frozen: Array = []
static var denied_count: int = 0
static var evicted_count: int = 0
static var recycled_count: int = 0
static var peak_active: int = 0


static func get_budget() -> int:
	return maxi(int(Settings.q(&"max_ragdolls")), 1)


static func get_active_count() -> int:
	_prune()
	return _active.size()


static func get_frozen_count() -> int:
	_prune()
	return _frozen.size()


static func get_stats() -> Dictionary:
	_prune()
	return {"active": _active.size(), "frozen": _frozen.size(), "budget": get_budget(), "peak": peak_active,
		"denied": denied_count, "evicted": evicted_count, "recycled": recycled_count}


static func reset_stats() -> void:
	denied_count = 0
	evicted_count = 0
	recycled_count = 0
	peak_active = 0


## Asks for a simulation slot. May freeze another ragdoll to make room.
static func request(rig: HumanoidRig) -> bool:
	_prune()
	_frozen.erase(rig)
	if _active.has(rig):
		return true
	var budget := get_budget()
	var guard := 0
	while _active.size() >= budget and guard < 64:
		guard += 1
		var victim := _pick_victim(rig)
		if victim == null:
			denied_count += 1
			return false
		evicted_count += 1
		victim.freeze_ragdoll()
		_active.erase(victim)
	_active.append(rig)
	peak_active = maxi(peak_active, _active.size())
	return true


## The rig stopped simulating (got up, froze or was removed).
static func release(rig: HumanoidRig) -> void:
	_active.erase(rig)


## The rig keeps a baked (frozen) ragdoll pose; counts towards the corpse cap.
static func add_frozen(rig: HumanoidRig) -> void:
	_active.erase(rig)
	if not _frozen.has(rig):
		_frozen.append(rig)
	_prune()
	var cap := get_budget() * FROZEN_FACTOR
	while _frozen.size() > cap:
		var old: HumanoidRig = _frozen.pop_front()
		recycled_count += 1
		old.recycle_ragdoll()


## Forget the rig entirely (it left the tree or stopped being a ragdoll).
static func forget(rig: HumanoidRig) -> void:
	_active.erase(rig)
	_frozen.erase(rig)


## Shrinks the active set to the current budget (e.g. after a quality change).
static func enforce_budget() -> void:
	_prune()
	var budget := get_budget()
	var guard := 0
	while _active.size() > budget and guard < 64:
		guard += 1
		var victim := _pick_victim(null)
		if victim == null:
			victim = _active[0]
		evicted_count += 1
		victim.freeze_ragdoll()
		_active.erase(victim)


static func _pick_victim(requester: HumanoidRig) -> HumanoidRig:
	var focus := Vector3.ZERO
	if is_instance_valid(GameState.focus_node):
		focus = GameState.focus_node.global_position
	var req_prio := requester.ragdoll_priority if requester != null else 1 << 20
	var best: HumanoidRig = null
	var best_score := -INF
	for item in _active:
		var r := item as HumanoidRig
		if r == null or r == requester or r.ragdoll_priority > req_prio:
			continue
		var d := r.get_ragdoll_position().distance_to(focus)
		var lower := r.ragdoll_priority < req_prio
		if not lower and not r.is_ragdoll_settled() and r.get_ragdoll_speed() > AIRBORNE_SPEED and d < AIRBORNE_PROTECT_DIST:
			continue
		var score := d * 0.05 + r.get_ragdoll_age() * 0.3
		if r.is_ragdoll_settled():
			score += 100.0
		if lower:
			score += 1000.0
		if score > best_score:
			best_score = score
			best = r
	return best


static func _prune() -> void:
	for i in range(_active.size() - 1, -1, -1):
		if not is_instance_valid(_active[i]):
			_active.remove_at(i)
	for i in range(_frozen.size() - 1, -1, -1):
		if not is_instance_valid(_frozen[i]):
			_frozen.remove_at(i)
