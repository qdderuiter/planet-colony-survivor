extends Node
## Saves a screenshot of the game after a few seconds. Needs a display (not --headless):
##   godot --path . res://tests/screenshot.tscn -- out=/tmp/shot.png seed=42 zoom=1.25
## Optional: char=<preset id> to play as that colonist, walk=<left|right|up|down>,
## mine=<left|right|up|down> to swing at the nearest deposit from that side.
## help=1 opens the H help panel. pause=1 opens the pause menu (Esc).
## paused=1 gives no input and stops the clock without a menu, e.g. with region=shore.
## region=<plains|jungle|highlands|shore> to start in the busiest spot of that region.
## wind_strength=<metres> to preview foliage motion (day 0.03, dust storm 0.08).
## at=<x>,<y> stands the player on that cell. picked=1 picks every wild plant on screen first.
## ghost=<building id> starts placing it in front of the player (ghost_bad=1: on water, rot=<0..3>).
## fish=1 stands at the nearest lake shore with a rod and casts, so the float is on the water.
## drag=<n> (with ghost) drag-places a row of n buildings to the right, then leaves the ghost after the row.
## settlers=<n> (with demo=1) adds a habitat with n settlers; at night they are indoors and the windows glow.
## card=settler|visitor (with settlers=<n>) opens the settler card of the first settler, or of a new visitor waiting in the yard.
## marks=<n> (with settlers=<n>) has a prospector mark n deposits, for the HUD deposit list.
## work=1 (with settlers=<n>) opens the Work panel.
## home=cottage|lodge (with settlers=<n>) upgrades that habitat; bed=1 puts a bed upgrade in the lodge; face=1 stands
## the player at its left wall so the upgrade hint shows.
## spire=<0..1> (with demo=1) adds the Signal spire, fully stocked and charged that far (1 = signal sent).
## turbine=1 (with demo=1) adds a wind turbine beside the player; on a revision without the building it adds nothing.
## buddy=1 gives the player the buddy bot; on a revision without it this adds nothing.
## beacon=1 (with demo=1) adds two waypoint beacons beside the player; on a revision without the building it adds nothing.
## drill_full=1 (with demo=1) fills the demo drill to capacity: the beacon lights and the "Output full" tag shows.
## face_drill=1 (with demo=1) stands the player beside the demo drill, facing it, so its tag and card show.
## drill_mk=<2|3> (with demo=1) upgrades the demo drill to that tier.
## goals=<n> marks the first n goals done; log=1 opens the colony log (L); toast=<n> shows the toast of goal n finishing.
## stats=<items|power|colony> opens the G stats panel after a made-up day and a half of production (item=<id> selects an item).
## build_menu=1 opens the build dock (tab=<gather|make|power|base> focuses that group; build_all=1 lists every building).
## handoff=1 (with demo=1) adds a full drill, a smelter and a crate in a row, and a smelter ghost beside the crate.
## xray=0 turns the see-through colonist outline off.
## behind=1 (with colony=1) stands the player right behind the silo, hidden by it from the camera.
## names=1 turns "always show names" on for the shot (not saved).
## colony=1 builds the reference colony (docs/art-direction/reference.png) round the crash pod, on the paused
## game at noon (elapsed defaults to NOON_ELAPSED): silo near 57% of the width, the player left of it, two solar
## panels and a battery in front, the drone hub behind. clean=1 hides the HUD (every CanvasLayer), name tags and
## the build ghost right before the capture; everything else is identical to the HUD-on shot.
## perf=1 also writes <out>.json beside the PNG: Performance/RenderingServer monitors (draw calls, primitives, memory),
## the average frame time over the last frames (lavapipe is software: only compare runs on the same machine) and scene counts.
## zooms=1.25,2.0 captures each zoom in one launch (out=a.png -> a_z1.25.png, a_z2.0.png); clean=both saves the
## HUD shot and a "_clean" one. Together they replace four launches with one: Godot boot and world setup run once.
## tests/capture_colony.sh renders the four comparison shots (zoom 1.25 and 2.0, HUD and clean) plus meta.json.

## Reference colony layout, in cells relative to the crash pod's cell: [building, rotation, anchor offset].
## Only buildings that exist in the build menu.
const COLONY_LAYOUT: Array = [
	["silo", 0, Vector2i(-5, 1)],
	["drone_hub", 0, Vector2i(-4, -1)],
	["smelter", 0, Vector2i(-3, 0)],
	["solar", 0, Vector2i(-3, 2)],
	["solar", 0, Vector2i(-2, 2)],
	["battery", 0, Vector2i(-1, 2)],
	["crate", 0, Vector2i(-7, 2)],
	["burner_gen", 1, Vector2i(-6, 3)],
]
const TURBINE_OFFSET := Vector2i(-5, -1)  # cells from the demo drill: left of the player, clear of the base
const BEACON_OFFSETS: Array[Vector2i] = [Vector2i(-4, 1), Vector2i(1, -2)]  # cells from the demo drill
## Where the player stands, in cells from the centre of the crash pod's cell (just left of the silo).
const TOAST_HOLD := 1.5  # seconds left on a toast that is fully faded in (HUD.TOAST_SECONDS is 2.5)
const COLONY_PLAYER := Vector2(-5.9, 1.6)
const COLONY_SLACK := 2  # cells a building may move from its listed anchor when that is blocked
const HANDOFF_WIDTH := 7  # cells the handoff=1 row needs, ghost included
const BEHIND_GAP := 0.4  # cells north of a building's top edge where behind=1 puts the player
const PICK_RADIUS := 12.0  # cells around the player that picked=1 strips
const NOON_ELAPSED := 126.0  # game seconds: (0.5 - GameClock.START_TIME) * DAY_LENGTH
const ZOOM_SETTLE_FRAMES := 3  # frames after a zoom change before capturing (shadows and LODs catch up)

var args := {}


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			args[kv[0]] = kv[1]
	if args.has("char"):  # preset id, e.g. char=juno
		GameSession.set_character(1, args.char)
	if args.has("wind_strength"):
		RenderingServer.global_shader_parameter_set("wind_strength", float(args.wind_strength))
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = int(args.get("seed", "42"))
	add_child(main)
	await get_tree().process_frame
	var cam: CameraRig = main.camera
	cam.base_zoom = float(args.get("zoom", "1.25"))
	if args.get("players", "1") == "2":  # players=2 adds a second colonist, for the co-op HUD
		var second := GameSession.character_for(2)
		main.spawn_player(2, second.suit, second.accent)
	var colony: bool = args.get("colony", "0") == "1"
	GameSettings.always_names = args.get("names", "0") == "1"
	if args.get("xray", "1") == "0":  # xray=0 drops the see-through colonist outline, for before/after shots
		for mi in ModelLoader.mesh_instances(main):
			mi.material_overlay = null
	GameClock.elapsed = float(args.get("elapsed", str(NOON_ELAPSED) if colony else "0"))
	if args.has("region"):
		_go_to_region(main, args.region)
	if args.has("at"):  # at=x,y: stand on this cell, e.g. beside a wild plant
		var xy: PackedStringArray = args.at.split(",")
		main.get_node("Logic/Objects/Player1").global_position = main.world.center_of(Vector2i(int(xy[0]), int(xy[1])))
	if args.get("picked", "0") == "1":
		_pick_nearby(main)
	if args.get("vein", "0") == "1":  # vein=1: a vein extractor in the nearest iron vein
		_zone_demo(main, "vein_extractor", "vein", "iron")
	elif args.get("dome", "0") == "1":  # dome=1: a grow dome in the nearest fertile zone
		_zone_demo(main, "grow_dome", "fertile", "")
	elif colony:  # no input: the paused scene stays identical between shots
		var placed := place_colony(main.world, main.get_node("Logic/Objects/Player1"))
		if args.get("behind", "0") == "1":  # behind=1: the player stands right behind (screen-above) the silo
			_stand_behind(main.world, main.get_node("Logic/Objects/Player1"), placed, "silo")
		GameClock.set_speed_index(0)
	elif args.get("paused", "0") == "1":
		GameClock.set_speed_index(0)
	elif args.get("demo", "0") == "1":
		_demo_base(main)
	elif args.get("demo", "0") == "pump":  # a shore pump at the nearest lake edge
		_demo_pump(main)
	elif args.get("fish", "0") == "1":
		_demo_fishing(main)
	elif args.has("mine"):  # mine=right|left|up|down: stand next to the nearest deposit and mine it
		_stand_by_deposit(main, args.mine)
		Input.action_press("p1_use")
	elif args.has("walk"):  # walk=right, walk=down ... holds that direction
		Input.action_press("p1_" + args.walk)
	elif args.get("build_menu", "0") == "1" or args.has("ghost") or args.has("pickups") or args.has("at"):
		pass  # no input: the panel, ghost or pickup scatter is set up below
	else:
		Input.action_press("p1_use")
	if args.get("zones", "0") == "1":  # zones=1 shows the zone overlay and names
		main.world.terrain_view.zone_overlay_user = true
	if args.has("goals"):
		_mark_goals(main, int(args.goals))
	if args.get("log", "0") == "1":
		main.get_node("Logic/Objects/Player1").log_open = true
	if args.has("stats"):
		_demo_stats(main, str(args.stats), str(args.get("item", "iron_plate")))
	if args.get("help", "0") == "1":  # help=1 opens the H help panel
		main.hud._help.visible = true
	if args.get("pause", "0") == "1":
		main.pause_menu.open()
	if args.get("build_menu", "0") == "1":
		_open_build_menu(main)
	if args.has("ghost"):
		_start_ghost(main, args.ghost)
	if args.get("handoff", "0") == "1":
		_demo_hand_off(main)
	if args.has("pickups"):
		_spawn_test_pickups(main, int(args.pickups))
	_demo_gear(main)
	if args.get("buddy", "0") == "1" and main.get_node("Logic/Objects/Player1").has_method("add_buddy"):
		main.get_node("Logic/Objects/Player1").add_buddy()
	cam.snap_to_target()
	if args.has("weather"):  # weather=<event id> [weather_at=<hours after its start, negative = before>]
		_set_weather(args.weather, float(args.get("weather_at", "4")))
	var frame_total := 0.0
	var frame_n := 0
	var frames := int(args.get("frames", "90"))
	for i in frames:
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		if i >= frames / 2:  # the second half: loading and first-use stalls are over
			frame_total += float(Time.get_ticks_usec() - t0) / 1000.0
			frame_n += 1
	if args.has("toast"):  # shown last, because toasts run on real time and slow frames would expire it
		var g: Dictionary = Goals.GOALS[int(args.toast) - 1]
		main.hud.goal_overlay.show_toast("Goal done: " + g.title + ("   +" + Goals.reward_text(g.reward) if g.has("reward") else ""))
		main.hud.goal_overlay.toasts[0].age = GoalOverlay.TOAST_SECONDS * 0.5  # fully faded in, whatever the frame time
		await get_tree().process_frame
	if args.has("msg"):  # msg=<text> shows that bottom toast (burner=1 faces an empty burner for the status toast)
		main.hud.show_message(args.msg)
	if args.get("burner", "0") == "1":
		_face_empty_burner(main)
	if args.has("msg") or args.get("burner", "0") == "1":
		await get_tree().process_frame
		main.hud._msg_time = TOAST_HOLD  # fully faded in, whatever the frame time
		if args.get("burner", "0") == "1":
			main.hud._info_time[0] = TOAST_HOLD
		await get_tree().process_frame
	var out_path: String = args.get("out", "/tmp/shot.png")
	var frame_ms := frame_total / maxi(frame_n, 1)
	var zooms: PackedStringArray = str(args.get("zooms", "")).split(",", false)
	if zooms.is_empty():
		await _capture_variants(main, out_path, frame_ms)
	else:  # zooms=1.25,2.0: one launch, one world, a capture per zoom
		for z in zooms:
			cam.base_zoom = float(z)
			cam.snap_to_target()
			for i in ZOOM_SETTLE_FRAMES:
				await get_tree().process_frame
			await _capture_variants(main, _variant_path(out_path, "z" + z), frame_ms)
	get_tree().quit()


## Picks every wild plant within a screen of player 1, to show the bare versions.
func _pick_nearby(main: Node) -> void:
	var world: World = main.world
	var here: Vector2i = world.cell_of(main.get_node("Logic/Objects/Player1").global_position)
	for cell: Vector2i in world.forage.plants:
		if Vector2(cell - here).length() < PICK_RADIUS:
			world.pick_plant(cell)


## gear=<tier> dresses player 1 in that tier of every gear slot; bag=1 then fills most of the inventory, leaving
## a spare piece of gear in it. Both work on a revision without gear, for before/after shots.
func _demo_gear(main: Node) -> void:
	var p: Player = main.get_node("Logic/Objects/Player1")
	if args.has("gear") and p.has_method("wear"):
		for slot: String in ["tool", "backpack", "boots"]:
			p.call("wear", slot, int(args.gear))
	if args.get("bag", "0") != "1":
		return
	var items := ["regolith", "iron_ore", "iron_plate", "copper_wire", "glass", "wood", "biomass"]
	if Items.ITEMS.has("boots_2"):
		items.insert(1, "boots_2")
	for i in mini(items.size() * 2, p.inventory.slots.size() - 2):
		p.inventory.slots[i] = {"id": items[i % items.size()], "count": 1 if items[i % items.size()] == "boots_2" else 50 - i * 2}
	p.inventory.changed.emit()
	for item: String in Items.ITEMS:  # every recipe shows in an open machine panel
		main.world.note_item(item)


## Saves the HUD shot, the clean shot, or both (clean=both) at `path`; clean=both adds "_clean" to the second.
func _capture_variants(main: Node, path: String, frame_ms: float) -> void:
	var mode: String = args.get("clean", "0")
	if mode != "1":
		await _capture(main, path, frame_ms)
	if mode == "1" or mode == "both":
		var hidden := _hide_overlays(main)
		await get_tree().process_frame
		await _capture(main, _variant_path(path, "clean") if mode == "both" else path, frame_ms)
		for n: Node in hidden:  # back on, so the next zoom's HUD shot has its HUD
			n.set("visible", true)
		await get_tree().process_frame


## Saves the next drawn frame as `path` (and `<path>.json` with perf=1).
func _capture(main: Node, path: String, frame_ms: float) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	if args.get("perf", "0") == "1":
		var report := PerfReport.collect(main, frame_ms)
		var f := FileAccess.open(path.get_basename() + ".json", FileAccess.WRITE)
		f.store_string(JSON.stringify(report, "\t"))


## "shots/a.png" + "z2.0" -> "shots/a_z2.0.png".
static func _variant_path(path: String, suffix: String) -> String:
	return path.get_basename() + "_" + suffix + "." + path.get_extension()


## Places an unfuelled burner generator next to player 1 and points the player at it, for the status toast.
func _face_empty_burner(main: Node) -> void:
	var p: Player = main.get_node("Logic/Objects/Player1")
	var cell: Vector2i = main.world.cell_of(p.global_position) + Vector2i(2, 0)
	main.world.place_building("burner_gen", cell)
	p.target_cell = cell


## Hides every visible CanvasLayer (HUD, name tags, pause menu) and build ghost, for the clean capture.
## Returns what it hid, so clean=both can show it again.
func _hide_overlays(main: Node) -> Array[Node]:
	var hidden: Array[Node] = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	for g in get_tree().get_nodes_in_group("build_ghosts"):
		if (g as Node3D).visible:
			(g as Node3D).visible = false
			hidden.append(g)
	return hidden


## Places COLONY_LAYOUT round the crash pod and stands the player left of the silo. Returns the buildings placed.
static func place_colony(world: World, player: Player) -> Array[Building]:
	var placed: Array[Building] = []
	var spawn := world.gen.spawn_cell
	for entry: Array in COLONY_LAYOUT:
		var id: String = entry[0]
		var anchor: Vector2i = spawn + (entry[2] as Vector2i)
		var spot := Vector2i(-1, -1)  # the listed anchor, else the nearest free one (a rock may sit there)
		for r in range(0, COLONY_SLACK + 1):
			for dy in range(-r, r + 1):
				for dx in range(-r, r + 1):
					var c := anchor + Vector2i(dx, dy)
					if spot.x < 0 and maxi(absi(dx), absi(dy)) == r and world.placement_error(id, c, entry[1]) == "":
						spot = c
		if spot.x >= 0:
			placed.append(world.place_building(id, spot, entry[1]))
	player.global_position = world.center_of(spawn) + COLONY_PLAYER * World.TILE
	player.facing = Vector2.DOWN
	return placed


## Stands the player just behind (screen-above, so further from the camera) the first placed building `id`,
## where the angled camera hides them behind its tall model.
static func _stand_behind(_world: World, player: Player, placed: Array[Building], id: String) -> void:
	for b in placed:
		if b != null and b.id == id:
			player.global_position = Vector2(b.cell.x + b.size.x / 2.0, b.cell.y - BEHIND_GAP) * World.TILE
			player.facing = Vector2.DOWN
			return


## Places `id` on a free cell of the zone of `type` (and `ore`) nearest the crash site and stands beside it.
func _zone_demo(main: Node, id: String, type: String, ore: String) -> void:
	var world: World = main.world
	for item in ["glass", "aluminium", "water"]:
		world.note_item(item)
	var spawn := world.gen.spawn_cell
	var best := 1e9
	var target := Vector2i(-1, -1)
	for z in world.gen.zones:
		if z.type != type or (ore != "" and z.ore != ore):
			continue
		for dy in range(-8, 9):
			for dx in range(-8, 9):
				var c: Vector2i = z.centre + Vector2i(dx, dy)
				if world.gen.zone_at(c).get("id", -2) == z.id and world.placement_error(id, c) == "" \
						and Vector2(z.centre).distance_to(Vector2(spawn)) < best:
					best = Vector2(z.centre).distance_to(Vector2(spawn))
					target = c
	if target == Vector2i(-1, -1):
		return
	world.place_building(id, target)
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.global_position = world.center_of(target + Vector2i(-2, 2))
	main.hud._help.visible = false
	world.terrain_view.zone_overlay_user = true


## Places a small working base next to the nearest iron deposit, for screenshots.
## Feeds the stats a made-up day and a half (smelting that dips at night, a power curve), then opens the panel.
func _demo_stats(main: Node, tab: String, item: String) -> void:
	var stats: Stats = main.stats
	var world: World = main.world
	var hour := Stats.hour_seconds()
	var start := GameClock.elapsed
	for h in 36:
		var day := maxf(0.0, sin(float(h % 24) / 24.0 * TAU - 1.2))
		world.item_made.emit("iron_plate", roundi(10.0 + 18.0 * day))
		stats.record_used("iron_ore", roundi(10.0 + 18.0 * day))
		world.item_made.emit("glass", roundi(3.0 + 5.0 * day))
		stats.record_used("regolith", roundi(6.0 + 10.0 * day))
		world.item_made.emit("biomass", 4 + h % 5)
		world.power.supply = 40.0 * day + 6.0
		world.power.demand = 22.0 + 4.0 * float(h % 3)
		world.power.capacity = 100.0
		world.power.stored = clampf(50.0 + 40.0 * (day - 0.4), 0.0, 100.0)
		GameClock.elapsed += hour
		stats.update()
	GameClock.elapsed = start + 36.0 * hour
	var panel: StatsPanel = main.hud.stats_panel
	panel.toggle()
	panel.set_tab(["items", "power", "colony"].find(tab))
	if tab == "items":
		panel.select_item(item)


func _demo_base(main: Node) -> void:
	var world: World = main.world
	var spawn := world.gen.spawn_cell
	var iron := Vector2i(-1, -1)
	var best := 1e9
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and c.distance_to(spawn) < best:
			best = c.distance_to(spawn)
			iron = c
	var drill := world.place_building("drill", iron) as Drill
	if args.get("drill_full", "0") == "1":
		drill.storage.add(drill.item_id(), Drill.CAPACITY)
	var placed := 0
	# [building, rotation]: the two burners show both orientations
	for entry: Array in [["drone_hub", 0], ["smelter", 0], ["crate", 0], ["silo", 0], ["burner_gen", 0], ["burner_gen", 1], ["solar", 0], ["solar", 0], ["battery", 0]]:
		var id: String = entry[0]
		for r in range(1, 9):
			var done := false
			for dx in range(-r, r + 1):
				var c := iron + Vector2i(dx, r)
				if world.placement_error(id, c, entry[1]) == "":
					world.place_building(id, c, entry[1])
					done = true
					break
			if done:
				break
	if args.get("turbine", "0") == "1" and Buildings.DEFS.has("wind_turbine"):
		_demo_turbine(world, iron + TURBINE_OFFSET)
	if args.get("beacon", "0") == "1" and Buildings.DEFS.has("beacon"):
		for offset: Vector2i in BEACON_OFFSETS:
			var spot := iron + offset
			world.gen.deposits.erase(spot)
			world.place_building("beacon", spot)
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.global_position = world.center_of(iron + Vector2i(-2, 2))
	if args.has("hotbar"):  # hotbar=id,id,...: recently placed buildings, newest first
		var ids: PackedStringArray = args.hotbar.split(",")
		for i in range(ids.size() - 1, -1, -1):
			p.remember_building(ids[i])
	if args.has("regolith"):  # regolith=<n> in player 1's pockets, to show affordable cards
		p.inventory.add("regolith", int(args.regolith))
	for i in int(args.get("drill_mk", "1")) - 1:
		world.upgrade_building(drill)
	if args.get("face_drill", "0") == "1":
		p.global_position = world.center_of(iron + Vector2i.LEFT)
		p.facing = Vector2.RIGHT
	if args.has("settlers"):
		_demo_settlers(main, int(args.settlers))
		_demo_home(main, args)
		_demo_card(main, args.get("card", ""))
		if args.has("marks"):
			_demo_marks(main, int(args.marks))
		if args.get("work", "0") == "1":
			_demo_work(main)
	if args.has("spire"):
		_demo_spire(main, float(args.spire))
	if args.get("machines", "0") == "1":  # machines=1 adds a running refinery and fabricator; panel=1 opens the recipe panel
		_demo_machines(main, iron)
	GameClock.set_speed_index(int(args.get("speed", "4")))


## A wind turbine on the free spot nearest `near`.
func _demo_turbine(world: World, near: Vector2i) -> void:
	for r in range(0, 8):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if world.placement_error("wind_turbine", near + Vector2i(dx, dy)) == "":
					world.place_building("wind_turbine", near + Vector2i(dx, dy))
					return
	push_warning("screenshot: no room for a wind turbine")


## The Signal spire a few cells from the player, stocked with every part and charged to `fraction`.
func _demo_spire(main: Node, fraction: float) -> void:
	var world: World = main.world
	world.note_item("circuit")
	var p: Player = main.get_node("Logic/Objects/Player1")
	var near := world.cell_of(p.global_position) + Vector2i(-4, -5)
	var spot := Vector2i(-1, -1)
	for r in range(0, 20):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if spot.x < 0 and (absi(dx) == r or absi(dy) == r) and world.placement_error("signal_spire", near + Vector2i(dx, dy)) == "":
					spot = near + Vector2i(dx, dy)
	var spire := world.place_building("signal_spire", spot) as SignalSpire
	for item: String in SignalSpire.NEEDS:
		spire.deliver(item, SignalSpire.NEEDS[item])
	spire.charge = fraction * spire.charge_seconds()
	if fraction >= 1.0:
		spire.signal_sent = true
		world.colony.signal_sent = true
	p.global_position = world.center_of(spot + Vector2i(4, 4))


## A habitat in front of the player with `count` settlers standing about its door.
func _demo_settlers(main: Node, count: int) -> void:
	var world: World = main.world
	world.note_item("frame")
	var p: Player = main.get_node("Logic/Objects/Player1")
	var near := world.gen.spawn_cell + Vector2i(2, 2)  # beside the crash pod
	var spot := Vector2i(-1, -1)
	for r in range(0, 20):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if spot.x < 0 and (absi(dx) == r or absi(dy) == r) and world.placement_error("habitat", near + Vector2i(dx, dy)) == "":
					spot = near + Vector2i(dx, dy)
	var hab := world.place_building("habitat", spot) as Habitat
	hab.pantry = Habitat.PANTRY_MAX
	for i in count:
		var s := world.colony.spawn_settler(hab)
		s.global_position = world.center_of(hab.door_cell() + Vector2i(i * 2 - 1, 1))
		s.at_home = false
		if i % 2 == 1:
			s.facing = Vector2.LEFT
	var smelter := world.find_building("smelter")  # the settlers walk over to tend it: frame both
	var mid := (world.center_of(hab.door_cell()) + (smelter.global_position if smelter else world.center_of(hab.door_cell()))) / 2.0
	p.global_position = mid + Vector2(0, World.TILE)


## Marks the `count` unmarked deposits nearest the crash pod, as a prospector would.
func _demo_marks(main: Node, count: int) -> void:
	var colony: Colony = main.world.colony
	for i in count:
		colony.mark_deposit(colony.settlers[0], colony.next_prospect(colony.settlers[0]))


## Lets the settlers choose jobs and opens the Work panel.
func _demo_work(main: Node) -> void:
	var colony: Colony = main.world.colony
	colony.rebalance_if_needed()
	main.hud.work_panel.open(main.world)


## Grows the demo habitat to the `home` tier (no cost), for shots of the upgrades.
func _demo_home(main: Node, args: Dictionary) -> void:
	var world: World = main.world
	var hab := world.find_building("habitat") as Habitat
	while args.has("home") and hab.id != args.home and world.upgrade_error(hab) == "":
		world.upgrade_building(hab)
	if args.get("bed", "0") == "1":
		hab.furniture.append("bed_upgrade")
	if args.get("face", "0") == "1":
		var p: Player = main.get_node("Logic/Objects/Player1")
		p.global_position = world.center_of(hab.cell + Vector2i(-1, 0))
		p.facing = Vector2.RIGHT


## Opens the settler card (card=settler) or lets a visitor arrive in the yard and opens its card (card=visitor).
func _demo_card(main: Node, kind: String) -> void:
	var colony: Colony = main.world.colony
	if kind == "visitor":
		colony._next_arrival_day = 0
		var v := colony.arrive()
		if not v.is_empty():
			main.hud.show_settler(v[0])
	elif kind == "settler" and not colony.settlers.is_empty():
		main.hud.show_settler(colony.settlers[0])


## Puts the player in front of a free spot (or the water with ghost_bad=1) placing `id`.
func _start_ghost(main: Node, id: String) -> void:
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var bad: bool = args.get("ghost_bad", "0") == "1"
	var rot: int = int(args.get("rot", "0"))
	var size := Buildings.size_of(id, rot)
	var spawn := world.gen.spawn_cell
	if Buildings.place_rule(id) == "zone_vein":  # search from the nearest vein; unlock the building
		world.note_item("aluminium")
		var best := 1e9
		for z in world.gen.zones:
			if z.type == "vein" and Vector2(z.centre).distance_to(Vector2(spawn)) < best:
				best = Vector2(z.centre).distance_to(Vector2(spawn))
				spawn = z.centre
	var found := Vector2i(-1, -1)
	for r in range(3, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if found.x >= 0 or (absi(dx) != r and absi(dy) != r):
					continue
				var c := spawn + Vector2i(dx, dy)
				var above := c + Vector2i(0, -1)
				if world.gen.is_walkable(above) and not world.gen.deposits.has(above) and world.building_at(above) == null:
					if bad and world.gen.is_water(c) and world.gen.is_water(c + size - Vector2i.ONE):
						found = c
					elif not bad and world.placement_error(id, c, rot) == "" and world.gen.is_walkable(above + Vector2i(0, -1)):
						found = c
	p.global_position = world.center_of(found + Vector2i(0, -1))
	p.facing = Vector2.DOWN
	p.inventory = Inventory.new(8)
	if not bad:
		for item: String in Buildings.def(id).cost:
			p.inventory.add(item, Buildings.def(id).cost[item])
	p.start_placing(id)
	p.placing_rot = rot
	var drag := int(args.get("drag", "0"))
	if drag > 0 and not bad:
		for item: String in Buildings.def(id).cost:
			p.inventory.add(item, Buildings.def(id).cost[item] * drag)
		p.cursor_cell = found + Vector2i(0, -1) + Vector2i(0, size.y)
		p.place_here()
		p.drag_place_to(p.cursor_cell + Vector2i(size.x * drag, 0))
		p.cursor_cell += Vector2i(size.x * drag + size.x, 0)
	GameClock.set_speed_index(int(args.get("speed", "1")))


func _open_build_menu(main: Node) -> void:
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.inventory.add("regolith", 12)
	p.inventory.add("iron_plate", 5)
	if args.get("build_all", "0") == "1":  # lists every building, so the dock has many cards and scrolls
		for item in Items.ITEMS:
			main.world.note_item(item)
	p.open_menu()
	if args.has("tab"):
		var ids := p.menu.card_ids()
		for i in ids.size():
			if Buildings.category_of(ids[i]) == args.tab:
				p.menu.focus = i
				break


## A full drill, a smelter and a crate in a row near the crash pod, and a smelter ghost east of the crate.
func _demo_hand_off(main: Node) -> void:
	var world: World = main.world
	var at := Vector2i(-1, -1)
	for r in range(3, 30):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := world.gen.spawn_cell + Vector2i(dx, dy)
				var free := at.x < 0
				for y in range(-2, 2):
					for x in HANDOFF_WIDTH:
						free = free and world.placement_error("crate", c + Vector2i(x, y)) == ""
				if free:
					at = c
	world.gen.deposits[at] = {"type": "iron", "hits": Items.DEPOSITS.iron.hits, "size": 1, "jitter": 0}
	var drill := world.place_building("drill", at) as Drill
	drill.storage.add(drill.item_id(), Drill.CAPACITY)
	var smelter := world.place_building("smelter", at + Vector2i.RIGHT)
	var crate := world.place_building("crate", smelter.cell + Vector2i(smelter.size.x, 0))
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.global_position = world.center_of(crate.cell + Vector2i(1, -1))
	p.facing = Vector2.DOWN
	p.inventory = Inventory.new(8)
	for item: String in Buildings.def("smelter").cost:
		p.inventory.add(item, Buildings.def("smelter").cost[item])
	p.start_placing("smelter")


## Places a shore pump on the land cell beside the nearest water and stands the player next to it.
func _demo_pump(main: Node) -> void:
	var world: World = main.world
	var spawn := world.gen.spawn_cell
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for y in WorldGen.SIZE:
		for x in WorldGen.SIZE:
			var c := Vector2i(x, y)
			var d := Vector2(c).distance_to(Vector2(spawn))
			if d < best_d and world.placement_error("shore_pump", c) == "" and world.gen.is_walkable(c + Vector2i(-1, 0)) and world.gen.is_walkable(c + Vector2i(-2, 0)):
				best_d = d
				best = c
	world.place_building("shore_pump", best)
	main.get_node("Logic/Objects/Player1").global_position = world.center_of(best + Vector2i(-2, 1))
	GameClock.set_speed_index(int(args.get("speed", "4")))


## The player on the nearest west bank of a lake, facing the water with the line out.
func _demo_fishing(main: Node) -> void:
	var world: World = main.world
	var spawn := world.gen.spawn_cell
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for y in WorldGen.SIZE:
		for x in WorldGen.SIZE:
			var c := Vector2i(x, y)
			var d := Vector2(c).distance_to(Vector2(spawn))
			if d < best_d and world.gen.is_walkable(c) and world.gen.region_at(c + Vector2i.RIGHT) == WorldGen.Region.LAKE \
					and world.gen.region_at(c + Vector2i(2, 0)) == WorldGen.Region.LAKE:
				best_d = d
				best = c
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.global_position = world.center_of(best)
	p.facing = Vector2.RIGHT
	p.sprite.face(Vector2.RIGHT)
	p.inventory.add(Fishing.ROD)
	p.fishing.cast(best + Vector2i.RIGHT)


func _demo_machines(main: Node, iron: Vector2i) -> void:
	var world: World = main.world
	for item in ["glass", "copper_wire", "aluminium", "iron_plate", "sulfur", "water", "gold_ore", "salt", "regolith"]:
		world.note_item(item)
	var machines: Array[Machine] = []
	for id in ["refinery", "fabricator"]:
		for r in range(2, 9):
			var done := false
			for dx in range(-r, r + 1):
				var c := iron + Vector2i(dx, r)
				if world.placement_error(id, c) == "":
					machines.append(world.place_building(id, c) as Machine)
					done = true
					break
			if done:
				break
	machines[0].deliver("sulfur", 10)
	machines[0].deliver("water", 10)
	machines[1].set_recipe("frame")
	machines[1].deliver("iron_plate", 10)
	machines[1].deliver("aluminium", 5)
	var p: Player = main.get_node("Logic/Objects/Player1")
	if args.get("panel", "0") == "1":
		p.open_panel(machines[1])


func _stand_by_deposit(main: Node, side: String) -> void:
	var dirs := {"right": Vector2i(1, 0), "left": Vector2i(-1, 0), "up": Vector2i(0, -1), "down": Vector2i(0, 1)}
	var d: Vector2i = dirs.get(side, Vector2i(1, 0))
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for c in world.gen.deposits:
		var stand: Vector2i = c - d
		var dist := Vector2(c).distance_to(Vector2(world.gen.spawn_cell))
		if world.gen.is_walkable(stand) and not world.gen.deposits.has(stand) and dist < best_d:
			best_d = dist
			best = c
	p.global_position = world.center_of(best - d)
	p.facing = Vector2(d)


## Moves player 1 to the open cell of a region with the most deposits around it.
func _go_to_region(main: Node, region_name: String) -> void:
	var regions := {"plains": WorldGen.Region.RED_PLAINS, "jungle": WorldGen.Region.JUNGLE,
		"highlands": WorldGen.Region.HIGHLANDS, "shore": WorldGen.Region.SHORE}
	var want: int = regions.get(region_name, WorldGen.Region.RED_PLAINS)
	var world: World = main.world
	var best := world.gen.spawn_cell
	var best_score := -1
	for y in range(8, WorldGen.SIZE - 8, 3):
		for x in range(8, WorldGen.SIZE - 8, 3):
			var c := Vector2i(x, y)
			if world.gen.region_at(c) != want or not world.gen.is_walkable(c):
				continue
			var kinds := {}
			var n := 0
			for dy in range(-5, 6):
				for dx in range(-7, 8):
					var d: Dictionary = world.gen.deposits.get(c + Vector2i(dx, dy), {})
					if not d.is_empty():
						n += 1
						kinds[d.type] = true
			var score := n + kinds.size() * 6
			if score > best_score:
				best_score = score
				best = c
	main.get_node("Logic/Objects/Player1").global_position = world.center_of(best)


## Marks the first `n` goals done without rewards or toasts, as if they were played.
## Jumps the clock into event `id` (first day it happens on this seed), `hours_in` after its start.
func _set_weather(id: String, hours_in: float) -> void:
	var day := Weather.first_day_of(Weather.world_seed, id)
	var hours := Weather.start_hour(id, day) + hours_in
	GameClock.elapsed = (hours / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	GameClock.sync_day()


func _mark_goals(main: Node, n: int) -> void:
	var tracker: GoalTracker = main.goals
	for i in mini(n, Goals.GOALS.size()):
		tracker.done[Goals.GOALS[i].id] = float(i) * 0.1 + 1.2
	tracker.changed.emit()


## Scatters `count` settled pickups on screen outside the 2.5-cell magnet radius, for 50-pickup perf checks.
func _spawn_test_pickups(main: Node, count: int) -> void:
	var p: Player = main.get_node("Logic/Objects/Player1")
	var item_ids := ["regolith", "iron_ore", "copper_ore", "crystal", "gold_ore"]
	for i in count:
		var ring := 3.0 + float(i % 5) * 0.45
		var angle := float(i) * TAU / maxf(float(count), 1.0) * 2.0
		var pk := Pickup.new()
		pk.item_id = item_ids[i % item_ids.size()]
		pk.settle()
		main.objects.add_child(pk)
		pk.global_position = p.global_position + Vector2.from_angle(angle) * (ring * float(World.TILE))
