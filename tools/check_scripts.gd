extends SceneTree
## Static validation: loads every .gd / .tscn / .tres under the given res:// roots and reports
## scripts that fail to compile and scenes that fail to load or instantiate.
## Usage (from tools/validate.sh):
##   godot --headless --path <project> --script res://tools/check_scripts.gd -- [res://dir ...]

var _errors := 0
var _checked := 0


func _initialize() -> void:
	var roots: Array = []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("res://"):
			roots.append(a)
	if roots.is_empty():
		roots = ["res://"]
	var files: Array[String] = []
	for r in roots:
		if r.ends_with(".gd") or r.ends_with(".tscn") or r.ends_with(".tres"):
			files.append(r)
		else:
			_collect(r, files)
	# scripts first, then resources/scenes
	files.sort_custom(func(a: String, b: String) -> bool: return (a.ends_with(".gd") and not b.ends_with(".gd")) or (a.ends_with(".gd") == b.ends_with(".gd") and a < b))
	for f in files:
		_check(f)
	print("CHECK_SUMMARY checked=%d errors=%d" % [_checked, _errors])
	quit(1 if _errors > 0 else 0)


func _collect(dir_path: String, out: Array[String]) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.include_hidden = false
	for sub in d.get_directories():
		if sub.begins_with(".") or sub == "addons":
			continue
		_collect(dir_path.path_join(sub), out)
	for f in d.get_files():
		if f.ends_with(".gd") or f.ends_with(".tscn") or f.ends_with(".tres"):
			out.append(dir_path.path_join(f))


func _check(path: String) -> void:
	_checked += 1
	if path.ends_with(".gd"):
		var s := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE) as GDScript
		if s == null:
			_fail(path, "script failed to load")
		elif not s.can_instantiate() and not _is_static_holder(s):
			_fail(path, "script cannot be instantiated (compile error?)")
		return
	var res := ResourceLoader.load(path)
	if res == null:
		_fail(path, "resource failed to load")
		return
	if res is PackedScene:
		var inst: Node = (res as PackedScene).instantiate()
		if inst == null:
			_fail(path, "scene failed to instantiate")
		else:
			inst.free()


func _is_static_holder(s: GDScript) -> bool:
	# abstract / RefCounted utility classes can still be valid; reload to surface real errors
	return s.reload(true) == OK


func _fail(path: String, why: String) -> void:
	_errors += 1
	printerr("CHECK_FAIL %s : %s" % [path, why])
