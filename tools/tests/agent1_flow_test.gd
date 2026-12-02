extends Node
## Agent 1 flow test (headless): main menu → loading screen → game → pause/resume → forced
## victory → result screen → back to the main menu. Prints RUN_LOG lines; quits when done.
##   godot --headless --path . res://tools/tests/agent1_flow_test.tscn


class Driver:
	extends Node

	var step: int = 0
	var t: float = 0.0

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		get_tree().change_scene_to_file(GameState.SCENE_MAIN_MENU)

	func _process(delta: float) -> void:
		t += delta
		match step:
			0:
				if t > 1.0:
					print("RUN_LOG menu scene=%s" % get_tree().current_scene.name)
					GameState.start_new_game()
					_next()
			1:
				if GameState.mode == GameState.Mode.PLAYING and t > 0.5:
					print("RUN_LOG playing scene=%s context=%d camera=%s" % [get_tree().current_scene.name, PlayerInput.context, get_viewport().get_camera_3d()])
					GameState.set_paused(true)
					_next()
				elif t > 60.0:
					print("RUN_LOG FAIL never reached PLAYING (mode=%d)" % GameState.mode)
					get_tree().quit(1)
			2:
				if t > 0.5:
					print("RUN_LOG paused=%s" % get_tree().paused)
					GameState.set_paused(false)
					Events.hud_message.emit("Тестовое сообщение", 1.0)
					Events.sirens_started.emit()
					Events.player_health_changed.emit(40.0, 100.0)
					Events.player_damaged.emit(30.0, &"debris")
					_next()
			3:
				if t > 1.0:
					Disaster.force_phase(GameConst.DisasterPhase.AFTERMATH)
					_next()
			4:
				if t > 2.5:
					var result := get_tree().current_scene.find_child("ResultScreen", true, false) as Control
					print("RUN_LOG result mode=%d visible=%s victory=%s stats=%s" % [GameState.mode, result != null and result.visible, GameState.last_victory, GameState.stats])
					GameState.go_to_main_menu()
					_next()
			5:
				if t > 1.0:
					print("RUN_LOG back in menu scene=%s mode=%d" % [get_tree().current_scene.name, GameState.mode])
					print("RUN_LOG flow test done")
					get_tree().quit(0)

	func _next() -> void:
		step += 1
		t = 0.0


func _ready() -> void:
	get_tree().root.add_child.call_deferred(Driver.new())
