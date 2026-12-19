extends Node3D
## Sets up a run: generates the world, spawns the player, wires the HUD. The game logic lives in
## the hidden 2D `Logic` layer (World, Objects with the players and buildings); everything
## you see is 3D: terrain chunks, sun, camera and the stop-gap views. A run starts new, or from
## `GameSession.pending_load` (a save); this node also writes saves and owns the pause menu.

@export var world_seed := 0  # 0 = random each run

@onready var world: World = $Logic/World
@onready var objects: Node2D = $Logic/Objects
@onready var hud = $HUD

var gen: WorldGen
var camera: CameraRig
var light: WorldLight
var views: StopgapViews
var meadow: MeadowScatter
var forage_view: ForageView
var juice: Juice
var status_lamps: StatusLamps
var pause_menu: PauseMenu
var goals: GoalTracker
var stats: Stats


func _process(_delta: float) -> void:
	light.set_daylight(GameClock.daylight())
	if camera.player != null:
		var focus := Space.to_3d(camera.player.global_position)
		light.set_clouds(GameClock.elapsed, Vector2(focus.x, focus.z))
	var sky := Weather.haze_now()
	light.set_haze(sky.color, sky.strength)


func _ready() -> void:
	var save := GameSession.pending_load
	GameSession.pending_load = {}
	GameSession.menu_open = false
	GameClock.elapsed = 0.0
	GameClock.set_speed_index(1)
	var s := int(save.world.seed) if not save.is_empty() else (world_seed if world_seed != 0 else randi())
	gen = WorldGen.new().generate(s)
	world.objects_parent = objects
	world.build(gen)
	if save.is_empty():
		world.place_building("crash_pod", gen.spawn_cell)  # a save already holds the pod
	else:
		world.restore(save.world)
		GameClock.sync_day()
	$Terrain.add_child(world.terrain_view)
	light = WorldLight.new()
	add_child(light)
	views = StopgapViews.new()
	add_child(views)
	views.setup(world, world.terrain_view)
	meadow = MeadowScatter.new()
	add_child(meadow)
	meadow.setup(world, world.terrain_view, views.yard)
	forage_view = ForageView.new()
	add_child(forage_view)
	forage_view.setup(world, world.terrain_view)
	juice = Juice.new()
	add_child(juice)
	juice.setup(world, world.terrain_view)
	hud.juice = juice
	var p1 := _spawn_players(save)
	stats = Stats.new()
	stats.name = "Stats"
	add_child(stats)
	stats.setup(world)
	world.stats = stats
	if not save.is_empty():
		stats.from_save(save.world.get("stats", {}))  # an old save has none: the buffers start empty
	goals = GoalTracker.new()
	goals.name = "Goals"
	add_child(goals)
	goals.setup(world)
	world.goals = goals
	if save.is_empty():
		goals.refresh()
	else:
		goals.from_save(save.world.get("goals", {}))  # an old save has none: starts empty, builds tick quietly
	hud.set_goals(goals)
	hud.set_stats(stats)
	camera = CameraRig.new()
	camera.player = p1
	camera.terrain = world.terrain_view
	var rect := world.map_rect()
	camera.limit = Rect2(Space.to_3d(rect.position).x, Space.to_3d(rect.position).z,
		rect.size.x * Space.PX_TO_M, rect.size.y * Space.PX_TO_M)
	add_child(camera)
	status_lamps = StatusLamps.new()
	status_lamps.name = "StatusLamps"
	add_child(status_lamps)
	status_lamps.setup(world, world.terrain_view, camera)
	hud.status_lamps = status_lamps
	var weather_fx := WeatherFx.new()
	weather_fx.name = "WeatherFx"
	weather_fx.camera = camera
	weather_fx.terrain = world.terrain_view
	add_child(weather_fx)
	p1.travel.arrived.connect(camera.snap_to_target)
	var beacon_fade := BeaconFade.new()  # player 1 only: the shared camera follows player 1
	beacon_fade.name = "BeaconFade"
	beacon_fade.travel = p1.travel
	add_child(beacon_fade)
	var ambience := Ambience.new()
	ambience.name = "Ambience"
	ambience.world = world
	ambience.player = p1
	ambience.camera = camera
	add_child(ambience)
	var music := Music.new()
	music.name = "Music"
	add_child(music)
	pause_menu = PauseMenu.new()
	pause_menu.main = self
	add_child(pause_menu)
	GameClock.day_started.connect(_on_day_started)
	print("World seed: ", s)


## Player 1 (chosen on the character select screen) or every player in the save. Returns player 1.
func _spawn_players(save: Dictionary) -> Player:
	var saved: Array = save.get("players", [])
	if saved.is_empty():
		var c1 := GameSession.character_for(1)
		return spawn_player(1, c1.suit, c1.accent)
	var first: Player = null
	for i in saved.size():
		var pd: Dictionary = saved[i]
		GameSession.set_character(i + 1, str(pd.get("character", Characters.PRESETS[0].id)))
		var c := GameSession.character_for(i + 1)
		var p := spawn_player(i + 1, c.suit, c.accent)
		p.from_save(pd)
		if first == null:
			first = p
	return first


func spawn_player(index: int, suit: Color, accent: Color) -> Player:
	var p := Player.new()
	p.name = "Player%d" % index
	p.player_index = index
	p.suit_color = suit
	p.accent_color = accent
	p.world = world
	p.add_to_group("players")
	p.global_position = world.center_of(gen.spawn_cell + Vector2i(0, 1)) + Vector2((index - 1) * 40, 8)
	objects.add_child(p)
	hud.add_player(p)
	if views != null:
		views.add_player(p)
	return p


func _unhandled_input(event: InputEvent) -> void:
	if GameSession.menu_open:
		return
	if event.is_action_pressed("quick_save"):
		autosave()
	elif event.is_action_pressed("quick_load"):
		if SaveSystem.read(SaveSystem.AUTOSAVE).is_empty():
			hud.show_message("No quick save yet")
		else:
			load_slot(SaveSystem.AUTOSAVE)


func _on_day_started(_day: int) -> void:
	autosave()


# --- Saving and loading -------------------------------------------------------

## The whole run as JSON-safe data: the world, every player and the line the slot list shows.
func save_data() -> Dictionary:
	var list: Array[Dictionary] = []
	var players := get_tree().get_nodes_in_group("players")
	players.sort_custom(func(a: Player, b: Player) -> bool: return a.player_index < b.player_index)
	for p: Player in players:
		list.append(p.to_save())
	return {"world": world.snapshot(), "players": list, "summary": {"day": GameClock.day_number(),
		"minutes": GameClock.minutes_of_day(), "buildings": world.buildings.size(),
		"settlers": world.colony.settlers.size()}}


## Writes the run into `slot` and tells the player.
func save_to(slot: int) -> bool:
	var ok := SaveSystem.write(slot, save_data()) == OK
	hud.show_message("Saved" if ok else "Could not save")
	return ok


## Saves into the autosave slot (also used by F5, dawn and quitting).
func autosave() -> bool:
	return save_to(SaveSystem.AUTOSAVE)


## Starts over from `d` (a SaveSystem.read result) by reloading the scene.
func load_data(d: Dictionary) -> void:
	GameSession.pending_load = d
	get_tree().reload_current_scene()


## Loads a slot, or says it can't.
func load_slot(slot: int) -> void:
	var d := SaveSystem.read(slot)
	if d.is_empty():
		hud.show_message("Nothing to load")
		return
	load_data(d)
