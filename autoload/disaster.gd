extends Node
## Autoload `Disaster` — the master clock of the catastrophe (single source of truth).
## OWNER: Agent 5 (Weather & Timeline).
##
##   0 s   CALM            sunny city life
##   30 s  STORM_WARNING   sky turns black, wind/rain/thunder, sirens start (Events.sirens_started)
##   40 s  TORNADO_FORMING funnel descends on the horizon (Agent 4 spawns the tornado)
##   52 s  TORNADO_ACTIVE  touchdown
##   +300  DISSIPATING     rope-out
##   +20   AFTERMATH       player alive → victory (GameState ends the session)
##
## Everybody reacts to `Events.disaster_phase_changed`; nobody keeps their own timeline clock.

var phase: int = GameConst.DisasterPhase.CALM
var running: bool = false
## Seconds since the session started.
var elapsed: float = 0.0
## Seconds since the current phase began.
var phase_time: float = 0.0
## Debug multiplier (e.g. 4.0 to skip the calm quickly). Only touch from debug tools.
var time_scale: float = 1.0
var sirens_active: bool = false

var _phase_start_times := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_build_schedule()


func _build_schedule() -> void:
	var touchdown := GameConst.TIME_TORNADO_FORM + GameConst.TORNADO_FORMATION_DURATION
	var dissipate := touchdown + GameConst.TORNADO_ACTIVE_DURATION
	_phase_start_times = {
		GameConst.DisasterPhase.CALM: 0.0,
		GameConst.DisasterPhase.STORM_WARNING: GameConst.TIME_STORM_START,
		GameConst.DisasterPhase.TORNADO_FORMING: GameConst.TIME_TORNADO_FORM,
		GameConst.DisasterPhase.TORNADO_ACTIVE: touchdown,
		GameConst.DisasterPhase.DISSIPATING: dissipate,
		GameConst.DisasterPhase.AFTERMATH: dissipate + GameConst.TORNADO_DISSIPATE_DURATION,
	}


## Called by the game scene (Agent 1) once the world and player are ready.
func start_session() -> void:
	elapsed = 0.0
	phase_time = 0.0
	running = true
	var prev := phase
	phase = GameConst.DisasterPhase.CALM
	sirens_active = false
	Events.disaster_phase_changed.emit(phase, prev)


func stop_session() -> void:
	running = false
	if sirens_active:
		sirens_active = false
		Events.sirens_stopped.emit()
	phase = GameConst.DisasterPhase.CALM


func _process(delta: float) -> void:
	if not running:
		return
	var dt := delta * time_scale
	elapsed += dt
	phase_time += dt
	GameState.session_time = elapsed
	var next := phase + 1
	if next <= GameConst.DisasterPhase.AFTERMATH and elapsed >= float(_phase_start_times[next]):
		_enter_phase(next)


func _enter_phase(new_phase: int) -> void:
	var prev := phase
	phase = new_phase
	phase_time = 0.0
	Events.disaster_phase_changed.emit(phase, prev)
	match phase:
		GameConst.DisasterPhase.STORM_WARNING:
			sirens_active = true
			Events.sirens_started.emit()
		GameConst.DisasterPhase.AFTERMATH:
			if sirens_active:
				sirens_active = false
				Events.sirens_stopped.emit()


## Debug / tests: jump straight to a phase (keeps the schedule consistent).
func force_phase(target: int) -> void:
	elapsed = float(_phase_start_times.get(target, elapsed))
	while phase < target:
		_enter_phase(phase + 1)


func get_phase_start(p: int) -> float:
	return float(_phase_start_times.get(p, 0.0))


func time_until_phase(p: int) -> float:
	return maxf(get_phase_start(p) - elapsed, 0.0)


## 0..1 progress through the current phase (1 for the open-ended AFTERMATH).
func get_phase_progress() -> float:
	if phase >= GameConst.DisasterPhase.AFTERMATH:
		return 1.0
	var start := get_phase_start(phase)
	var end := get_phase_start(phase + 1)
	return clampf((elapsed - start) / maxf(end - start, 0.001), 0.0, 1.0)


func is_storm() -> bool:
	return phase >= GameConst.DisasterPhase.STORM_WARNING
