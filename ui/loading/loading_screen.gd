extends Control
## Loading screen between the main menu and gameplay: loads `res://game/game.tscn` on a worker
## thread (ResourceLoader.load_threaded_request) while showing progress and survival tips,
## then switches with `change_scene_to_packed`. The game scene continues the same bar
## (world generation) with an identical LoadingView, so the hand-off is seamless.

const MIN_TIME := 0.9
const RANGE_END := 0.25

var _view: LoadingView
var _elapsed: float = 0.0
var _requested: bool = false
var _done: bool = false
var _failed: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = UITheme.get_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().paused = false
	GameState.mode = GameState.Mode.LOADING
	PlayerInput.context = PlayerInput.Context.MENU
	_view = LoadingView.new()
	add_child(_view)
	_view.set_range(0.0, RANGE_END)
	_view.set_status("Загрузка ресурсов…")
	var err := ResourceLoader.load_threaded_request(GameState.SCENE_GAME, "PackedScene", true)
	if err != OK:
		push_warning("LoadingScreen: threaded load request failed (%d), loading synchronously" % err)
	else:
		_requested = true


func _process(delta: float) -> void:
	if _done or _failed:
		return
	_elapsed += delta
	if not _requested:
		_finish(load(GameState.SCENE_GAME) as PackedScene)
		return
	var progress: Array = []
	var status := ResourceLoader.load_threaded_get_status(GameState.SCENE_GAME, progress)
	match status:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			if not progress.is_empty():
				_view.set_progress(float(progress[0]))
		ResourceLoader.THREAD_LOAD_LOADED:
			_view.set_progress(1.0, "Подготовка города…")
			if _elapsed >= MIN_TIME:
				_finish(ResourceLoader.load_threaded_get(GameState.SCENE_GAME) as PackedScene)
		_:
			_fail()


func _finish(packed: PackedScene) -> void:
	if packed == null:
		_fail()
		return
	_done = true
	get_tree().change_scene_to_packed(packed)


func _fail() -> void:
	_failed = true
	_view.set_status("Не удалось загрузить игру")
	var back := UIButton.create("В меню", &"home", UIButton.Kind.PRIMARY, 420.0)
	back.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	back.pressed.connect(GameState.go_to_main_menu)
	add_child(back)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and _failed:
		GameState.go_to_main_menu()
