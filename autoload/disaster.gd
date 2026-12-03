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
##
## Robustness rules:
##  * The clock only advances while `running` and not `hold`; the node is PAUSABLE, so pausing the
##    tree (GameState.set_paused) freezes the catastrophe as well.
##  * One frame never advances the clock by more than MAX_FRAME_STEP real seconds, so a loading
##    hitch or an app resume cannot skip a phase; several due phases are still entered in order.
##  * `force_phase()` replays every intermediate phase forward (listeners such as the tornado
##    director see FORMING before ACTIVE) and supports jumping backwards (debug). While it runs,
##    `is_forcing` is true so presentation systems can snap instead of easing.
##  * Sirens are active exactly from STORM_WARNING until AFTERMATH, whatever path led there.

## Longest real-time step (s) the clock accepts in one frame.
const MAX_FRAME_STEP := 0.25

var phase: int = GameConst.DisasterPhase.CALM
var running: bool = false
## Seconds since the session started.
var elapsed: float = 0.0
## Seconds since the current phase began.
var phase_time: float = 0.0
## Debug multiplier (e.g. 4.0 to skip the calm quickly). Only touch from debug tools. Clamped 0..100.
var time_scale: float = 1.0:
	set(value):
		time_scale = clampf(value, 0.0, 100.0)
var sirens_active: bool = false
## Freezes the clock without ending the session (cutscenes, tutorials, debug).
var hold: bool = false
## True while force_phase() is replaying transitions (lets listeners snap instead of easing).
var is_forcing: bool = false

var _phase_start_times: Array[float] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_build_schedule()


func _build_schedule() -> void:
	var touchdown := GameConst.TIME_TORNADO_FORM + GameConst.TORNADO_FORMATION_DURATION
	var dissipate := touchdown + GameConst.TORNADO_ACTIVE_DURATION
	_phase_start_times.clear()
	_phase_start_times.resize(GameConst.DisasterPhase.AFTERMATH + 1)
	_phase_start_times[GameConst.DisasterPhase.CALM] = 0.0
	_phase_start_times[GameConst.DisasterPhase.STORM_WARNING] = GameConst.TIME_STORM_START
	_phase_start_times[GameConst.DisasterPhase.TORNADO_FORMING] = GameConst.TIME_TORNADO_FORM
	_phase_start_times[GameConst.DisasterPhase.TORNADO_ACTIVE] = touchdown
	_phase_start_times[GameConst.DisasterPhase.DISSIPATING] = dissipate
	_phase_start_times[GameConst.DisasterPhase.AFTERMATH] = dissipate + GameConst.TORNADO_DISSIPATE_DURATION


## Called by the game scene (Agent 1) once the world and player are ready.
func start_session() -> void:
	elapsed = 0.0
	phase_time = 0.0
	running = true
	hold = false
	is_forcing = false
	var prev := phase
	phase = GameConst.DisasterPhase.CALM
	GameState.session_time = 0.0
	_sync_sirens()
	Events.disaster_phase_changed.emit(phase, prev)


## Stops the clock and the sirens. With `reset_phase` (default, original behaviour) the timeline
## returns to CALM and listeners are told so; pass false to freeze the current look (result screen).
func stop_session(reset_phase: bool = true) -> void:
	running = false
	hold = false
	if sirens_active:
		sirens_active = false
		Events.sirens_stopped.emit()
	if reset_phase and phase != GameConst.DisasterPhase.CALM:
		var prev := phase
		phase = GameConst.DisasterPhase.CALM
		elapsed = 0.0
		phase_time = 0.0
		Events.disaster_phase_changed.emit(phase, prev)


## Freeze / resume the clock without touching the tree pause.
func set_hold(on: bool) -> void:
	hold = on


func _process(delta: float) -> void:
	if not running or hold:
		return
	var dt := minf(delta, MAX_FRAME_STEP) * time_scale
	if dt <= 0.0:
		return
	elapsed += dt
	phase_time += dt
	GameState.session_time = elapsed
	while phase < GameConst.DisasterPhase.AFTERMATH and elapsed >= _phase_start_times[phase + 1]:
		_enter_phase(phase + 1)


func _enter_phase(new_phase: int) -> void:
	var prev := phase
	phase = new_phase
	phase_time = maxf(elapsed - get_phase_start(new_phase), 0.0)
	Events.disaster_phase_changed.emit(phase, prev)
	_sync_sirens()


## Sirens wail from STORM_WARNING until AFTERMATH; emits start/stop only on real changes.
func _sync_sirens() -> void:
	var want := phase >= GameConst.DisasterPhase.STORM_WARNING and phase < GameConst.DisasterPhase.AFTERMATH
	if want == sirens_active:
		return
	sirens_active = want
	if want:
		Events.sirens_started.emit()
	else:
		Events.sirens_stopped.emit()


## Debug / tests: jump straight to a phase (keeps the schedule consistent).
## Forward jumps replay every intermediate phase in order; backward jumps go there directly.
## Starts the clock if no session is running (test scenes).
func force_phase(target: int) -> void:
	target = clampi(target, GameConst.DisasterPhase.CALM, GameConst.DisasterPhase.AFTERMATH)
	running = true
	is_forcing = true
	if target < phase:
		var prev := phase
		phase = target
		elapsed = get_phase_start(target)
		phase_time = 0.0
		Events.disaster_phase_changed.emit(phase, prev)
		_sync_sirens()
	else:
		while phase < target:
			elapsed = get_phase_start(phase + 1)
			_enter_phase(phase + 1)
	elapsed = maxf(elapsed, get_phase_start(target))
	phase_time = elapsed - get_phase_start(target)
	GameState.session_time = elapsed
	is_forcing = false


func get_phase_start(p: int) -> float:
	if p < 0 or p >= _phase_start_times.size():
		return 0.0
	return _phase_start_times[p]


func time_until_phase(p: int) -> float:
	return maxf(get_phase_start(p) - elapsed, 0.0)


## 0..1 progress through the current phase (1 for the open-ended AFTERMATH).
func get_phase_progress() -> float:
	if phase >= GameConst.DisasterPhase.AFTERMATH:
		return 1.0
	var start := get_phase_start(phase)
	var end := get_phase_start(phase + 1)
	return clampf((elapsed - start) / maxf(end - start, 0.001), 0.0, 1.0)


## Russian display name of `p` (default: the current phase).
func get_phase_name(p: int = -1) -> String:
	var idx := phase if p < 0 else p
	return GameConst.PHASE_NAMES[clampi(idx, 0, GameConst.PHASE_NAMES.size() - 1)]


## Seconds since the storm began (negative during CALM).
func get_storm_time() -> float:
	return elapsed - GameConst.TIME_STORM_START


func is_storm() -> bool:
	return phase >= GameConst.DisasterPhase.STORM_WARNING


## True while a tornado exists (forming, on the ground or roping out).
func is_tornado_phase() -> bool:
	return phase >= GameConst.DisasterPhase.TORNADO_FORMING and phase <= GameConst.DisasterPhase.DISSIPATING
