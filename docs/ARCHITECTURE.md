# Tornado Attacks — архитектура проекта

Godot **4.7-stable**, GDScript (строгая типизация), мобильная горизонтальная ориентация
(`sensor_landscape`), физика **Jolt**, рендер **Mobile** (Low/Medium) / **Forward+** (High/Ultra).
Ни одного импортированного ассета: все меши, материалы, текстуры, звуки и частицы
генерируются кодом → APK маленький, мир бесконечно варьируется сидом.

---

## 1. Структура папок и владельцы

| Путь | Владелец | Содержимое |
|---|---|---|
| `project.godot`, `core/`, `autoload/events.gd`, `docs/`, `tools/` | **Lead** | замороженные контракты, сборка, валидация |
| `autoload/settings.gd`, `autoload/game_state.gd`, `autoload/player_input.gd`, `ui/`, `game/`, `export_presets.cfg` | **Agent 1** Core / Menu / Graphics / HUD | |
| `autoload/world_index.gd`, `world/` | **Agent 2** World streaming / Interiors / Dressing | |
| `autoload/assets.gd`, `art/` (`art/shaders/`, `art/meshes/`, `art/materials/`, `art/tornado/`) | **Agent 3** 3D assets & shaders | |
| `autoload/pools.gd`, `destruction/`, `tornado/` | **Agent 4** Destruction & EF5 physics | |
| `autoload/wind.gd`, `autoload/disaster.gd`, `weather/` | **Agent 5** Weather & timeline | |
| `actors/player/`, `vehicles/` | **Agent 6** Player & vehicles | |
| `ai/` | **Agent 7** NPC & traffic AI | |
| `autoload/audio.gd`, `audio/`, `vfx/`, `optimization/` | **Agent 8** Audio / VFX / Optimization | |
| `tools/tests/<agent>_*.tscn` | каждый агент — свои тестовые сцены | |

Правило: агент пишет **только** в свои пути. Изменение контракта → файл-запрос
`docs/requests/agentN.md`, Lead вносит правку.

```
res://
├── project.godot            icon.svg            export_presets.cfg (A1)
├── autoload/                синглтоны (см. §3)
├── core/                    GameConst, PropCatalog, CityLayout, Aero, ShelterZone (Lead)
├── game/                    game.tscn — сборка геймплейной сцены (A1)
├── ui/                      main_menu/, settings/, hud/, loading/, pause/, result/, common/ (A1)
├── world/                   streamer, chunks, roads, buildings, interiors, props, far LOD (A2)
├── art/                     генераторы мешей, материалы, shaders/, tornado/ (A3)
├── destruction/  tornado/   торнадо, разрушения, обломки (A4)
├── weather/                 небо, дождь, молнии, освещение (A5)
├── actors/player/ vehicles/ игрок, камера, машины (A6)
├── ai/                      humanoid rig + ragdoll, пешеходы, трафик (A7)
├── audio/ vfx/ optimization/  синтез звука, частицы, профилирование (A8)
├── tools/                   validate.sh, screenshot.sh, check_scripts.gd, tests/
└── docs/                    ARCHITECTURE.md, requests/
```

---

## 2. Схема взаимодействия

```
                    ┌──────────────────── Events (шина сигналов, Lead) ────────────────────┐
                    │                                                                        │
  Disaster (A5) ──phase_changed/sirens──►  TornadoDirector(A4)  NPCDirector(A7)  SoundDirector(A8)  HUD(A1)
      │ мастер-часы 0/30/40/52 с                  │ спавн/путь/ширина
      ▼                                           ▼
  WeatherSystem (A5) ──set_ambient()──►   Wind (A5)  ◄──register_source()── Tornado (A4)
   небо/дождь/молнии/свет                  get_wind(pos)  ── shader globals (wind_*, tornado_*)
                                              ▲   ▲   ▲   ▲
             ┌────────────────────────────────┘   │   │   └──────────────┐
      Pools (A4): обломки/пропсы          Player/Vehicle (A6)   Pedestrian/AIDriver (A7)
      Aero.apply_wind в одном цикле       снос, падение, рэгдолл   паника, рэгдолл
             ▲
   DestructionManager (A4) ──set_damage_stage()──► Building (A2) ──► WorldIndex (A2) состояние разрушений
             │  ◄── get_buildings_in_radius / get_prop_fields_in_radius ── WorldIndex
             └── PropField.detach(i) → Pools.spawn_prop(id)   (MultiMesh → RigidBody по порогу ветра)

  Assets (A3): все меши/материалы/шейдеры ◄── World(A2), Pools(A4), Vehicle(A6), HumanoidRig(A7), Menu(A1)
  Settings (A1): Settings.q(&"key") ◄── все; Events.quality_changed → пересчёт
  Audio (A8): play_3d / play_attached ◄── все;  VFXDirector(A8) слушает Events
```

**Принципы**
1. **Слабая связность**: подсистемы общаются через `Events` и Autoload-API; прямые ссылки — только
   через группы (`GameConst.GROUP_*`) и duck-typing методов, описанных ниже.
2. **Один источник истины**: время катастрофы — только `Disaster`; ветер — только `Wind.get_wind()`;
   качество — только `Settings.q()`; состояние разрушения — `WorldIndex.building_states`.
3. **Дешёвое по умолчанию, дорогое по требованию**: пропсы спят в `MultiMesh` (`PropField`) и
   превращаются в `RigidBody3D` из пула, только когда ветер превышает их порог (`PropCatalog.wind`).
4. **Бюджеты от пресета**: `max_debris`, `max_ragdolls`, `npc_count`, `traffic_count`, `chunk_radius`…
5. **Детерминизм мира**: `CityLayout` + сид → любой чанк восстанавливается после выгрузки,
   разрушения применяются из `WorldIndex.building_states`.

---

## 3. Autoload-синглтоны (порядок загрузки = порядок в таблице)

| Имя | Файл | Владелец | Ключевой API |
|---|---|---|---|
| `Events` | autoload/events.gd | Lead | все сигналы (см. файл) |
| `Settings` | autoload/settings.gd | A1 | `q(key)`, `set_preset(p)`, `apply_viewport/environment/directional_light/camera`, `needs_restart()`, громкости/чувствительность |
| `GameState` | autoload/game_state.gd | A1 | `start_new_game()`, `go_to_main_menu()`, `set_paused()`, `end_session(victory)`, `player`, `focus_node`, `active_camera`, `stats`, debug-аргументы |
| `PlayerInput` | autoload/player_input.gd | A1 | `get_move_vector()`, `get_steer()`, `get_throttle()`, `consume_look_delta()`, `press_action()`, `context` |
| `Assets` | autoload/assets.gd | A3 | `get_mesh(id, variant)`, `get_mesh_lod(id, lod)`, `build_vehicle_wreck(type, color)`, `get_collision_shape(id)`, `get_collision_transform(id)`, `get_material(id)`, `build_building(spec)`, `build_vehicle(type, color)`, `build_humanoid(seed)`, `instantiate_tornado_visual()`, `add_box()` |
| `WorldIndex` | autoload/world_index.gd | A2 | `get_buildings_in_radius`, `get_protection_at`, `find_nearest_shelter`, `get_prop_fields_in_radius`, `building_states`, `loaded_chunks` |
| `Wind` | autoload/wind.gd | A5 | `get_wind(pos)`, `get_ambient_wind`, `set_ambient(dir, speed, gusts)`, `register_source/unregister_source`, `get_nearest_source`, `storm_intensity` |
| `Disaster` | autoload/disaster.gd | A5 | `start_session()`, `phase`, `elapsed`, `get_phase_progress()`, `force_phase()`, `time_scale` |
| `Pools` | autoload/pools.gd | A4 | `spawn_prop`, `spawn_debris`, `release`, `get_active_count`, `get_budget`, `wake_in_radius`, `clear_all` |
| `Audio` | autoload/audio.gd | A8 | `play_3d`, `play_attached`, `play_2d`, `play_ui`, `register_stream`, `set_muffle` |

Базовые версии всех синглтонов написаны Lead'ом и **работают**; владельцы расширяют их,
не ломая публичный API.

### Глобальные uniform'ы шейдеров (`project.godot [shader_globals]`)
| uniform | тип | пишет |
|---|---|---|
| `wind_direction`, `wind_speed`, `wind_strength` (0..1) | vec3/float | Wind (A5) |
| `tornado_position`, `tornado_radius`, `tornado_intensity` | vec3/float | Wind (A5) по зарегистрированному торнадо |
| `storm_intensity`, `rain_intensity`, `wetness`, `lightning_flash` | float | WeatherSystem (A5) |

В шейдере: `global uniform vec3 wind_direction;` и т.д.

---

## 4. Контракты сцен и классов

### Сборка геймплейной сцены — `res://game/game.tscn` (A1)
`game.gd` инстанцирует подсистемы **по путям во время выполнения** (поэтому нет жёстких
зависимостей между агентами):

| Узел | Сцена | Класс | Владелец |
|---|---|---|---|
| WeatherSystem | `res://weather/weather_system.tscn` | `WeatherSystem` | A5 |
| WorldStreamer | `res://world/world_streamer.tscn` | `WorldStreamer` | A2 |
| DestructionManager | `res://destruction/destruction_manager.tscn` | `DestructionManager` | A4 |
| TornadoDirector | `res://tornado/tornado_director.tscn` | `TornadoDirector` | A4 |
| NPCDirector | `res://ai/npc_director.tscn` | `NPCDirector` | A7 |
| TrafficDirector | `res://ai/traffic_director.tscn` | `TrafficDirector` | A7 |
| SoundDirector | `res://audio/sound_director.tscn` | `SoundDirector` | A8 |
| VFXDirector | `res://vfx/vfx_director.tscn` | `VFXDirector` | A8 |
| PerfMonitor | `res://optimization/perf_monitor.tscn` | `PerfMonitor` | A8 |
| Player | `res://actors/player/player.tscn` | `Player` | A6 |
| CameraRig | `res://actors/player/camera_rig.tscn` | `CameraRig` | A6 |
| HUD | `res://ui/hud/hud.tscn` | `HUD` (CanvasLayer) | A1 |

Последовательность старта: `WorldStreamer.load_initial_area(spawn)` → сигнал `initial_load_finished`
(+`Events.world_ready`) → спавн `Player` в `CityLayout.get_player_spawn()` → `Events.player_spawned`
→ `Events.game_session_started` → `Disaster.start_session()`.

Сцены, поддерживающие **меню-режим** (`@export var menu_mode := false`): `WeatherSystem`
(сразу шторм, частые молнии), `WorldStreamer` (малый радиус вокруг камеры меню, без физики),
`TornadoDirector` (далёкий кинематографичный EF5 на горизонте без разрушений),
`SoundDirector`, `VFXDirector` (летящий мусор/листья). Фон меню `res://ui/main_menu/menu_background.tscn` (A1)
собирает их и камеру `CityLayout.get_menu_camera_transform()`.

### `WorldStreamer` (A2)
`@export menu_mode`, `signal initial_load_finished`, `set_focus(node)`,
`load_initial_area(center: Vector3)` (асинхронно, тайм-слайсинг, `Events.loading_progress`).
Чанк 128 м = квартал; радиус `Settings.q(&"chunk_radius")`; дальний LOD — силуэты зданий одним MultiMesh.

### `Building` (A2) — `res://world/buildings/building.gd`, группа `building`
```
var uid: String; var construction: int; var style: StringName
var footprint: Vector2; var height: float; var floors: int
var damage_stage: int        # GameConst.DamageStage
var integrity: float         # 1 → 0, пишет A4
var parts: Dictionary        # результат Assets.build_building(spec)
func get_center() -> Vector3
func get_world_aabb() -> AABB
func get_window_world_transforms() -> Array[Transform3D]
func get_interior_props() -> Array[Dictionary]    # [{id, transform (world)}] — мебель внутри
func take_interior_props() -> Array[Dictionary]   # забрать (удаляет статичные копии)
func set_damage_stage(stage: int) -> void         # переключает визуал/коллизии, сохраняет в WorldIndex
signal stage_changed(old_stage: int, new_stage: int)
# Узлы по фиксированным именам: Foundation, Walls, Windows, Roof, Floors, Interior, Basement?, Shelters, Rubble?
```
Стадии: 1 — `Windows` скрыты; 2 — нет `Roof`, `Interior` пуст; 3 — нет `Walls`/`Floors`, появилась
статичная куча `Rubble`; 4 RAZED — только `Foundation` + `Rubble`. Подвал (`Basement` + `ShelterZone`
c `is_basement = true`) **переживает** все стадии. Вход в дом — физически через дверной проём; в подвал —
интерактивный люк (телепорт вниз/вверх).

### `PropField` (A2) — спящие пропсы на MultiMesh
```
func get_bounds_world() -> AABB
func query_radius(center: Vector3, radius: float) -> Array[Dictionary]  # [{index, id, transform}] только неотсоединённые
func detach(index: int) -> Dictionary                                   # прячет инстанс, возвращает {id, transform}
func get_prop_count() -> int
```
Регистрация: `WorldIndex.register_prop_field(self)`.

### Интерактивные объекты (группа `interactable`)
`func get_interaction_text(actor: Node3D) -> String` (рус.) и `func interact(actor: Node3D) -> void`.
Двери, люки подвалов (A2), машины (A6). Игрок ищет ближайший в 2.5 м, шлёт `Events.interaction_available(text)`.

### Урон от обломков (duck-typing)
`func apply_debris_hit(impulse: float, position: Vector3, velocity: Vector3) -> void` — реализуют
`Player`, `Pedestrian`, `Vehicle`. Вызывает `Pools` (A4) при контакте обломка.

### Источник ветра — `Tornado` (A4), группа `tornado`
`sample_wind(pos) -> Vector3`, `get_influence_radius()`, `get_core_radius()`, `get_intensity()`,
`get_velocity() -> Vector3`, `get_ef_rating() -> int`. Модель: вихрь Рэнкина (тангенциальная
скорость), радиальный приток (inflow на сотни метров), восходящий поток в ядре.
Визуал — `Assets.instantiate_tornado_visual()` (A3, `res://art/tornado/tornado_visual.tscn`):
`set_core_radius(r)`, `set_intensity(i)`, `set_formation(f)`, `set_layers(n)`, `set_ground_debris(on)`.

### `Player` (A6) — `CharacterBody3D`, группа `player`
`health`, `apply_debris_hit()`, `is_in_vehicle()`, `current_vehicle`, `is_knocked_down()`,
`get_protection()`. Снос ветром: эффективный ветер = `Wind.get_wind(pos) * (1 - WorldIndex.get_protection_at(pos))`;
> `GameConst.KNOCKDOWN_WIND_SPEED` → рэгдолл/кувырок с уроном об препятствия.

### `Vehicle` (A6) — `VehicleBody3D` (**перед = +Z**), группы `vehicle`, `interactable`
`@export vehicle_type: StringName`, `@export paint_color: Color`, `@export parked: bool`,
`set_controls(throttle, steer, brake, handbrake)`, `enter(driver) -> bool`, `exit() -> Vector3`,
`has_driver()`, `driver`, `is_drivable()`, `set_lights(on)`, `honk(duration)`, `apply_debris_hit()`,
`wreck()`, `is_wrecked()`, `get_speed_kmh()`, `get_seat_transform() -> Transform3D` (мировая поза водителя).
Используется игроком и ИИ (A7) одинаково. Водитель сам прячет/усаживает своё тело по `get_seat_transform()`.
Внешний вид — `VehicleDressing`: фары, стоп-сигналы и полицейская «люстра» — это смоделированные A3
поверхности кузова (`light_surfaces`), которые включаются instance-uniform'ами `lights_on` / `brake_on` /
`siren_on` на MeshInstance кузова. Вид от первого лица использует детальный салон Assets; поверх
него ставится только щиток приборов (`art/shaders/vehicle_gauges.gdshader`, точка `cluster_face`):
стрелки спидометра и тахометра получают `speed_frac` / `rpm_frac`.

### `HumanoidRig` (A7) — `res://ai/humanoid/humanoid_rig.tscn`
Процедурная анимация без скелета (части тела из `Assets.build_humanoid`) + физический рэгдолл
(RigidBody3D-части + шарниры, лимит `max_ragdolls`):
`setup(seed)`, `set_locomotion(speed, grounded)`, `set_pose(&"idle"|&"walk"|&"run"|&"sit"|&"cower"|&"look_up"|&"phone"|&"drive"|&"fall"|&"crouch")`,
`start_ragdoll(impulse, at)`, `is_ragdoll()`, `stop_ragdoll()`, `get_ragdoll_position()`.
Используется и пешеходами (A7), и игроком (A6).

---

## 5. Таймлайн катастрофы

| t | Фаза (`GameConst.DisasterPhase`) | Что происходит |
|---|---|---|
| 0–30 с | `CALM` | солнце, трафик, пешеходы; ветер 2–4 м/с |
| 30 с | `STORM_WARNING` | небо чернеет за ~8 с, ливень, гром, фоновый ветер 14–22 м/с, фронты порывов до ~30; **сирены** по всему городу; лёгкие пропсы начинают катиться |
| 40 с | `TORNADO_FORMING` | на горизонте (≈1.5–2 км) из wall cloud опускается воронка (12 с) |
| 52 с | `TORNADO_ACTIVE` | касание земли, EF5: ядро 40→150 м, Vmax 90→135 м/с, смена курса/ширины. Фон шторма 18–28 м/с только пошатывает (порог 18), с ног сбивает приток торнадо примерно с 350 м (порог 30) |
| +300 с | `DISSIPATING` | «верёвочная» стадия, ослабление |
| +20 с | `AFTERMATH` | игрок жив → победа (`GameState.end_session(true)`) |

---

## 6. Пресеты графики (`Settings.PRESETS`)

| Ключ | Low | Medium | High | Ultra |
|---|---|---|---|---|
| renderer | mobile | mobile | forward_plus* | forward_plus* |
| render_scale | 0.6 | 0.75 | 0.9 | 1.0 |
| texture_size (процедурные) | 256 | 512 | 1024 | 2048 |
| mipmap_bias / anisotropy | +1 / off | +0.5 / 2x | 0 / 4x | −0.25 / 16x |
| динамические тени / размер / дистанция | нет | 1024 / 60 м | 2048 / 140 м | 4096 / 260 м (мягкие) |
| объёмный туман | нет | нет | да | да (128) |
| SSR (мокрый асфальт) / SSAO | нет | нет | SSAO | SSR + SSAO |
| LOD threshold / дальность | 4.0 / 380 м | 2.0 / 650 м | 1.0 / 1100 м | 0.5 / 1900 м |
| чанков вокруг | 1 | 2 | 3 | 4 |
| плотность мелких пропсов | 30 % | 60 % | 85 % | 100 % |
| частицы / капли дождя | 25 % / 1500 | 50 % / 4000 | 80 % / 9000 | 100 % / 16000 |
| лимит физ. обломков | **50** | 120 | 220 | 400 |
| рэгдоллы / NPC / машины | 4 / 10 / 6 | 8 / 20 / 10 | 14 / 34 / 16 | 24 / 50 / 24 |
| тики физики | 30 (+интерполяция) | 60 | 60 | 60 |

\* Объёмный туман, SSR и SSAO существуют только в Forward+. Рендерер меняется лишь при старте:
`Settings` пишет `user://renderer_override.cfg` (подключён через
`application/config/project_settings_override`), UI предлагает перезапуск.

---

## 7. Идентификаторы (контракт)

**Пропсы** — `core/prop_catalog.gd` (`PropCatalog.DATA`): масса, габарит, Cd, порог ветра, материал.

**Материалы** (`Assets.get_material(id)`): `asphalt, asphalt_wet, road_marking, sidewalk, concrete,
brick_red, brick_brown, siding_white, siding_blue, siding_yellow, wood, wood_dark, roof_shingle,
roof_metal, glass, glass_office, metal_painted, metal_bare, plastic_green, plastic_orange, grass,
dirt, foliage, bark, fabric, skin, cloth, rubber, car_paint, headlight, taillight, rubble,
interior_wall, floor_wood`.

**Звуки** (`Audio.play_*`, синтезирует A8):
`ui_click, ui_back, ui_toggle, wind_loop, wind_gust, rain_loop, rain_roof_loop, tornado_roar_loop,
tornado_debris_loop, siren_loop, thunder_near, thunder_far, glass_shatter, metal_impact, wood_impact,
wood_crack, concrete_impact, plastic_impact, debris_small, building_collapse, tree_crack, power_spark,
transformer_explode, car_horn, car_engine_loop, car_door, car_crash, car_alarm_loop, footstep_concrete,
footstep_grass, footstep_wood, player_hurt, npc_scream, npc_shout, body_impact, wiper, heartbeat_loop,
emergency_alert, birds_loop, city_ambience_loop`.

**Типы машин**: `sedan, hatchback, suv, pickup, van, bus, police`.

---

## 8. Правила кода

* GDScript 2.0, **статическая типизация везде**, табы, `class_name` для переиспользуемых классов.
* **Никаких `# TODO`, заглушек и пустых функций** — каждая функция полностью реализована.
* Никаких внешних ассетов/загрузок: всё процедурно. Тексты для игрока — на русском.
* Мобильная производительность: без аллокаций в горячих циклах, без `get_nodes_in_group()` каждый
  кадр по большим группам, MultiMesh для повторяющейся геометрии, тайм-слайсинг генерации,
  `visibility_range` для LOD, бюджеты из `Settings`.
* `.tscn` пишутся вручную в `format=3` минимальными (корень + скрипт), дочерние узлы строятся кодом —
  меньше хрупкости.
* API Godot 4.7 сверять с `/opt/godot-docs/doc/classes/<Class>.xml` (дамп реального движка).
* Статичные `MultiMeshInstance3D` создаются с `physics_interpolation_mode = OFF`. Интерполяция в
  проекте включена глобально. Интерполируемый MultiMesh держит три CPU-копии буфера, а при
  `instance_count = 0` Godot 4.7 обновляет несуществующий GPU-буфер («Buffer argument is not a
  valid buffer»).
* Типизированный массив нельзя инициализировать тернарником из литералов: результат —
  нетипизированный `Array`, и это ошибка во время выполнения. Используйте `.assign()`.
* Packed-массивы копируются при чтении из словаря: `(d[k] as PackedInt32Array).append(x)` меняет
  копию. Изменённый массив нужно записать обратно.
* Только-редакторные API (например, `RenderingServer.global_shader_parameter_get`) во время игры
  запрещены. Состояние погоды читается с узла группы `weather_system` (`rain_amount`, `hail_amount`).
* Меши на потоках `WorkerThreadPool` безопасны в Vulkan (RD), но не в headless-рендерере-заглушке.
  В headless задачи генерации выполняются синхронно.
* Статические кэши с объектами освобождаются при выходе через `static func release_cache()`
  (список в `GameState.STATIC_CACHE_SCRIPTS`) или в `_exit_tree` своего директора.

## 9. Проверка

```
tools/validate.sh                              # компиляция всех скриптов/сцен в реальном Godot 4.7
tools/validate.sh res://world                  # только свои папки
tools/validate.sh --run res://game/game.tscn 900   # прогон сцены headless N кадров
tools/screenshot.sh res://ui/main_menu/main_menu.tscn /abs/out.png 120 mobile 1280x720
tools/screenshot.sh res://game/game.tscn /abs/out.png 300 forward_plus 1280x720 -- --phase=3
```
`screenshot.sh` рендерит настоящим Vulkan (lavapipe) под Xvfb. Отладочные аргументы после `--`:
`--screenshot=`, `--frames=`, `--phase=N`, `--time-scale=X`, `--preset=N`, `--touch`,
`--menu=settings` (см. `GameState`), `--benchmark` (прогон пресетов, `optimization/benchmark.gd`),
`--face-tornado` (камера игрока смотрит на ближайший торнадо, `CameraRig.look_toward()`).
Бюджеты и профилирование на устройствах — [`optimization/MOBILE_PERFORMANCE.md`](../optimization/MOBILE_PERFORMANCE.md).
Дополнения к контрактам от модулей — `docs/requests/*.md`.
