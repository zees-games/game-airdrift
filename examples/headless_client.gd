extends "headless_client_solo.gd"


## The real client, offline: what a player's keys do, rather than what the pieces do.
##
## [codeblock]
## godot --headless --path . res://examples/headless_client.tscn
## [/codeblock]
##
## [b]Every other suite here drives the pieces — a game, two bridges, a menu against a fake
## host — and none of them stands up `AirdriftClient`.[/b] So the offline chat box let a runner
## walk with W held for as long as the box has existed: the sampler that was suspended was
## the networked one, and offline the player's own sampler is the one that moves them. The
## presentation suite checked the box swallowed keys, and it did; nothing asked whether the
## player stood still. This suite holds a real key against the real client and measures.
##
## Exits non-zero on any failure.

const CHECKS := 114
const SECTIONS := 19


func _ready() -> void:
	GSLog.set_level(
		GSLog.Level.DEBUG if "--verbose" in OS.get_cmdline_user_args() else GSLog.Level.ERROR
	)
	_run.call_deferred()


func _run() -> void:
	print("game-airdrift: the client, offline")

	# A hand-built map, so the suite needs nothing imported.
	OS.set_environment("AIRDRIFT_INITIAL_MAP", "bhop_g2g_intro")
	_client = (load("res://game/airdrift.tscn") as PackedScene).instantiate() as AirdriftClient
	_client.force_offline = true
	add_child(_client)

	# A memory store, so nothing this suite changes reaches the player's own settings file
	# — and nothing in it changes what this suite sees.
	_client.presentation.settings.local_store = GSSettingsStoreMemory.new()
	_client.presentation.settings.load_now()
	_client.presentation.apply_all()

	for _i in range(90):
		await get_tree().physics_frame

	if _client.player == null:
		print("ERROR: the offline client has no player")
		get_tree().quit(1)
		return

	await _test_chat_stops_the_runner()
	await _test_the_console_stops_the_runner()
	await _test_a_new_player_starts_still()
	await _test_spectating_holds_the_runner()
	_test_r_once_and_twice()
	_test_p_cycles_the_theme()
	await _test_tab_holds_the_board()
	await _test_the_layout_editor_is_an_overlay()
	await _test_the_camera_is_the_watched_players()
	await _test_a_dead_body_falls()
	await _test_the_map_menu()
	await _test_the_wheel_jumps()
	await _test_the_fire_bit_follows_the_trigger()
	_test_solo_in_the_shell()
	_test_a_failed_first_map_is_said()
	await _test_the_collection_fills_m()
	await _test_the_stage_splits_panel()
	await _test_the_end_of_a_deathmatch()
	await _test_an_online_kill_view_poses_the_bodies()

	print("")
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## Holds W for [param frames] physics frames and returns how far the player went, in metres.
func _hold_forward(frames: int) -> float:
	var from := _client.player.global_position
	Input.action_press(&"gs_fps_forward")
	for _i in range(frames):
		await get_tree().physics_frame
	Input.action_release(&"gs_fps_forward")
	return _client.player.global_position.distance_to(from)


func _test_chat_stops_the_runner() -> void:
	_section("Typing in chat stops the runner")
	var window := _client.presentation.chat_window

	window.open()
	await get_tree().process_frame
	_check(window.is_open() and _client.player.sampler.suspended,
		"the chat box opens and the player's own sampler is suspended")
	var typed: float = await _hold_forward(40)
	_check(typed < 0.001, "W held while typing moves nobody", "%.3f m" % typed)

	window.close()
	await get_tree().process_frame
	var walked: float = await _hold_forward(40)
	_check(not _client.player.sampler.suspended and walked > 0.1,
		"and closing it gives the keys back", "%.3f m" % walked)
	_done()


## The console is the chat box's bug again, and the fix is gs-console's kit registering the
## panel as one of the menu's overlays: the menu's "something is open" is what suspends the
## sampler. Before the kit, nothing here did, and `noclip` typed with W held walked.
func _test_the_console_stops_the_runner() -> void:
	_section("Typing at the console stops the runner")
	var console := _client.presentation.console
	# The last section walked; let that walk coast to a stop, or its friction is measured.
	for _i in range(90):
		await get_tree().physics_frame
	var _opened := console.open()
	await get_tree().process_frame
	_check(_client.overlay_open() and _client.player.sampler.suspended,
		"the console opens as one of the menu's overlays and the sampler is suspended")
	var typed: float = await _hold_forward(40)
	_check(typed < 0.001, "W held with the console open moves nobody", "%.3f m" % typed)

	console.close()
	await get_tree().process_frame
	_check(not _client.overlay_open(), "closing it closes the overlay")
	var walked: float = await _hold_forward(40)
	_check(not _client.player.sampler.suspended and walked > 0.1,
		"and gives the keys back", "%.3f m" % walked)
	_done()


## A respawn, a map change or a new session hands the client a new player, and offline a new
## player is a new sampler — which starts unsuspended unless somebody says otherwise.
func _test_a_new_player_starts_still() -> void:
	_section("A player adopted while the chat box is open starts still")
	_client.presentation.chat_window.open()
	await get_tree().process_frame
	_client.player.sampler.suspended = false
	_client._adopt(_client.player)
	_check(_client.player.sampler.suspended, "adopting a player puts its sampler where the client's state says")
	_client.presentation.chat_window.close()
	await get_tree().process_frame
	_check(not _client.player.sampler.suspended, "and closing the box still releases it")
	_done()


func _test_spectating_holds_the_runner() -> void:
	_section("Spectating holds the runner's body still")
	_client._on_spectate(&"u8", "Bea")
	_check(_client.is_spectating() and _client.player.sampler.suspended,
		"while watching somebody, this player's keys move nobody")
	_check(_client.hud.shown_id() == &"u8", "and the clock is the watched player's")
	# The last section walked; let that walk coast to a stop, or its friction is measured.
	for _i in range(90):
		await get_tree().physics_frame
	var watching: float = await _hold_forward(20)
	_check(watching < 0.001, "W held while spectating moves nobody", "%.3f m" % watching)
	_client._on_spectate(&"", "")
	_check(not _client.is_spectating() and not _client.player.sampler.suspended,
		"and stopping gives the keys back")
	# A free camera has no target; it still holds the keys, hides the "watching" line's
	# name, and names the key only while the server offers it.
	var pid: StringName = _client.player.player_id
	_client.game.spectate.manager.apply_wire({"k": String(pid), "v": {"m": GSSpectatorView.Mode.ROAMING, "t": "", "u": -1}})
	_client._on_spectate(&"", "")
	_check(_client.roaming and _client.is_spectating() and _client.player.sampler.suspended,
		"roaming counts as spectating and holds the runner still")
	_check(_client.hud._spectating.visible and _client.hud._spectating.text.begins_with("Free camera"),
		"and the HUD line is the free camera's controls", _client.hud._spectating.text)
	_client.game.spectate.manager.apply_wire({"k": String(pid), "v": {"m": GSSpectatorView.Mode.NONE, "t": "", "u": -1}})
	_client._on_spectate(&"", "")
	_check(not _client.roaming and not _client.is_spectating(), "and leaving it gives the keys back")
	_done()


func _test_r_once_and_twice() -> void:
	_section("R once, and R twice inside the window")
	var first := _client._restart_key(10000)
	var second := _client._restart_key(10000 + AirdriftClient.DOUBLE_TAP_MSEC - 50)
	_check(first == AirdriftEvents.RESTART_STAGE and second == AirdriftEvents.RESTART_MAIN,
		"one R is the stage and a second inside the window is the start")
	var third := _client._restart_key(10000 + AirdriftClient.DOUBLE_TAP_MSEC)
	_check(third == AirdriftEvents.RESTART_STAGE, "a double tap is spent: a third press starts again")
	var late := _client._restart_key(10000 + AirdriftClient.DOUBLE_TAP_MSEC * 3)
	_check(late == AirdriftEvents.RESTART_STAGE, "and two presses further apart are two single Rs")
	_done()


func _test_p_cycles_the_theme() -> void:
	_section("P cycles the theme")
	var settings := _client.presentation.settings
	var menu := _client.menu
	var before := StringName(str(settings.get_value(&"ui_theme")))
	var p := InputEventKey.new()
	p.physical_keycode = KEY_P
	p.keycode = KEY_P
	p.pressed = true
	var _took := menu.handle_event(p)
	var after := StringName(str(settings.get_value(&"ui_theme")))
	_check(after == menu.themes.next(before) and menu.palette().id == after,
		"the key writes the setting and the palette follows it", "%s -> %s" % [before, after])
	_check(_client.hud.timer_hud.panel_colour == menu.palette().hud_plate,
		"and the HUD is drawn in it")
	var _back := settings.set_value(&"ui_theme", before)
	_check(menu.palette().id == before, "and setting it back puts the palette back")
	_done()


## Tab, held, on the real client: the board, with this runner on it, and Escape over it.
func _test_tab_holds_the_board() -> void:
	_section("Tab holds the board, and the runner keeps their keys")
	var menu := _client.menu
	var tab := InputEventKey.new()
	tab.physical_keycode = KEY_TAB
	tab.keycode = KEY_TAB
	tab.pressed = true
	_check(menu.handle_event(tab) and menu.scoreboard.is_open(), "Tab puts the board up")
	_check(menu.page(&"store") != null, "and the menu has the app's Store page")
	var rows := menu.scoreboard.rows()
	_check(rows.any(func(r: Dictionary) -> bool: return bool(r.get("you", false)) and str(r.get("name", "")) == _client.player.display_name),
		"with this runner on it, picked out", str(rows))
	_check(not _client.overlay_open() and not _client.player.sampler.suspended,
		"and it is not a menu: the sampler is still the runner's")
	tab.pressed = false
	var _up := menu.handle_event(tab)
	_check(not menu.scoreboard.is_open(), "letting go puts it away")
	# The shared interactive board: right button, profile click on a player but not a bot, row menu.
	# By path: gs-menu v0.1.43 lacks the probe, and naming its class there breaks the whole script. Without it the check below fails.
	var probe: Dictionary = {"why": "this gs-menu has no scoreboard probe"}
	if ResourceLoader.exists("res://addons/gs_menu/ui/gs_menu_scoreboard_probe.gd"):
		probe = await load("res://addons/gs_menu/ui/gs_menu_scoreboard_probe.gd").call(&"run", menu.scoreboard, get_tree())
	_check(bool(probe.get("ok", false)), "the board goes interactive, a click opens a player's profile and a right click gives a menu", str(probe))
	_done()


func _test_the_layout_editor_is_an_overlay() -> void:
	_section("Moving the HUD is an overlay, so the runner stands still")
	_client.open_hud_editor()
	await get_tree().process_frame
	_check(_client.overlay_open() and _client.player.sampler.suspended,
		"the layout editor counts as an overlay")
	_client.menu.layout_editor.close()
	await get_tree().process_frame
	_check(not _client.overlay_open() and not _client.player.sampler.suspended,
		"and closing it gives the keys back")
	_done()


## Where the camera IS, not where the spectator manager says it should be. The two
## disagreed for as long as spectating existed: the shake line wrote the camera's position
## after the spectator camera did, every frame.
func _test_the_camera_is_the_watched_players() -> void:
	_section("A spectator sees through the watched player's eyes")
	var bea = _client.game.add_player(&"u8", "Bea", false)
	_client.game.spawn_player(&"u8")
	bea.teleport(_client.player.global_position + Vector3(0.0, 0.0, -3.0), 0.0)
	for _i in range(10):
		await get_tree().physics_frame
	var watching := _client.game.spectate.watch(_client.player.player_id, &"u8")
	for _i in range(6):
		await get_tree().process_frame
	var camera: Camera3D = _client.player.camera.active()
	var eye: Vector3 = bea.eye_position()
	_check(watching.ok and camera.global_position.distance_to(eye) < 0.05,
		"the drawn camera is at the watched player's eyes",
		"%s against %s" % [camera.global_position, eye])
	_check(not bea.visible, "and their body is not drawn, because the camera is inside it")
	_client.game.spectate.stop(_client.player.player_id)
	for _i in range(4):
		await get_tree().process_frame
	_check(bea.visible and camera.global_position.distance_to(bea.eye_position()) > 1.0,
		"stopping puts the camera back in this player's own head, and Bea back on screen")
	_client.game.remove_player(&"u8")
	_done()


## A death copies a ragdoll from the rig this client draws and hides the rig until the
## player is back; the server's `sv_ragdoll 0` is the scripted topple (no physics). Armed by
## spawning from the player node instead of the rig (the hidden-rig check fails: the copy
## and the figure both stand there) and by ignoring the rules (the topple check fails).
func _test_a_dead_body_falls() -> void:
	_section("A dead body falls the way the server picked, and gets up")
	var game := _client.game
	# A Kenney body, whose parts are named (torso, arm-left, ...): the stock primitives are one
	# capsule, which is honestly one rigid piece.
	var dressed := GSAvatar.make(&"g2g_stock")
	dressed.set_part(&"body", &"body_kenney_c")
	dressed.set_part(&"head", &"head_kenney_c")
	var other: AirdriftPlayer = game.add_player(&"u91", "Fallen", false, dressed)
	other.teleport(_client.player.controller.state.position + Vector3(0.0, 0.0, -4.0))
	for _i in range(4):
		await get_tree().process_frame

	var crumple := GSPlayerDeath.new()
	crumple.reaction = GSPlayerDeathReactions.CRUMPLE
	crumple.roll_seed = 7
	var body := _client.fall(&"u91", crumple)
	_check(body != null and body.reaction.id == GSPlayerDeathReactions.CRUMPLE
			and body.part_count() > 1 and _client.ragdolls.live().size() == 1,
		"the server's reaction, as a jointed body copied from the drawn rig",
		str(body.describe()) if body != null else "no body")
	_check(not other.rig.visible, "and the standing figure is hidden while the body lies there")
	_client.rise(&"u91")
	_check(other.rig.visible, "a return draws the figure again")
	_client.ragdolls.clear()

	var _off := game.ragdoll_rules.set_cvar("sv_ragdoll", "0")
	var toppled := _client.fall(&"u91", crumple)
	_check(toppled != null and toppled.style == GSPlayerRagdollRules.Style.TOPPLE,
		"the server's sv_ragdoll 0 is the topple fallback, no physics",
		str(toppled.describe()) if toppled != null else "no body")
	var _on := game.ragdoll_rules.set_cvar("sv_ragdoll", "1")
	_client.rise(&"u91")
	_client.ragdolls.clear()

	_check(_client.fall(_client.player.player_id, crumple) == null and _client.player.rig.visible,
		"no ragdoll of your own body in first person: the camera is inside its head")
	game.remove_player(&"u91")
	await get_tree().process_frame
	_done()


## The end of a deathmatch: the last kill replayed from the killer's eye, then the winner on a
## podium, then the board, each skippable; 0 seconds goes straight to the winner and Reduce
## motion shows the reveal's last frame at once. The clock is the test's, so no wall time passes.
func _test_the_end_of_a_deathmatch() -> void:
	_section("A deathmatch's end: the final killcam, the winner, then the board")
	var game := _client.game
	var rival: AirdriftPlayer = game.add_player(&"u92", "Rival", false)
	var start := _client.player.controller.state.position + Vector3(0.0, 0.0, -6.0)
	var clock := [0.0]
	var kc := _client.killcam
	kc.now_fn = func() -> float: return clock[0]
	kc.buffer.clear()  # frames stamped by the real clock would outlive or refuse the test clock's
	kc.killcam.auto_process = false
	_client.winner_reveal.auto_process = false
	var step := 1.0 / 60.0
	var before := get_viewport().get_camera_3d()
	while clock[0] < 9.5:
		clock[0] += step
		rival.teleport(start + Vector3(clock[0], 0.0, 0.0))
		kc.frame()
		if absf(clock[0] - 8.0) < step * 0.5:
			kc.note_kill(_client.killcam_bodies.id_for(game, &"u92"), _client.killcam_bodies.id_for(game, _client.player.player_id), "deagle")
	_check(kc is GSKillcamHost and GSAddonApi.build_level("gs_replay") >= 6, "the killcam is gs-replay's shared host")
	_check(kc.buffer.frame_count() > 400 and int(kc.buffer.last_event(&"kill")["data"]["killer"]) == _client.killcam_bodies.id_for(game, &"u92"),
		"every frame drawn and the kill went into the buffer")

	var rig_before := rival.rig.global_transform if rival.rig != null else Transform3D()
	var rows := [{"name": "Rival", "kills": 40, "deaths": 3}, {"name": "You", "kills": 12, "deaths": 20}]
	_client._match_over(7.0, rows)
	_check(kc.is_playing() and kc.camera.current and not _client.hud.visible,
		"the end starts the killcam, from its own camera, with the HUD hidden")
	kc.killcam.advance(step)
	_check(kc.killcam.banner != null and kc.killcam.banner.killer_label.text == "Rival",
		"under a banner naming the killer")
	kc.killcam.banner.present({"killer": "Rival", "weapon": "Deagle", "weapon_id": "deagle"})
	_check(kc.killcam.banner.icon_rect.visible and kc.killcam.banner.icon_rect.texture != null,
		"the banner shows the weapon's icon from the real AirdriftWeaponIcons")
	var n := 0
	while kc.is_playing() and n < 1000:
		kc.killcam.advance(step)
		n += 1
	_check(not kc.is_playing() and n * step < 7.0 and get_viewport().get_camera_3d() == before,
		"it ends inside the budget and gives the view back (%.2f s)" % (n * step))
	_check(rival.rig == null or rival.rig.global_transform.is_equal_approx(rig_before),
		"the bodies the replay moved are put back where the tick left them")
	_check(_client.winner_reveal.is_active() and _client.winner_reveal.name_label.text == "Rival",
		"then the winner is named over the podium")
	_check(not _client.hud.visible, "with the HUD still hidden")
	_client.winner_reveal.advance(30.0)
	_check(not _client.winner_reveal.is_active() and _client.hud.visible and _client.menu.scoreboard.is_open(),
		"and when it is done the HUD returns and the board comes up")
	_client._leave_match_end()
	_check(not _client.menu.scoreboard.is_open(), "the next match takes the board down again")

	_client._match_over(0.0, rows)
	_check(not kc.is_playing() and _client.winner_reveal.is_active(),
		"mp_killcam_time 0: no killcam, straight to the winner")
	_client._leave_match_end()
	_check(not _client.winner_reveal.is_active() and _client.hud.visible, "leaving the end skips what is up")

	kc.note_kill(_client.killcam_bodies.id_for(game, &"u92"), _client.killcam_bodies.id_for(game, &"u92"), "deagle")
	_client._match_over(7.0, rows)
	_check(not kc.is_playing() and _client.winner_reveal.is_active(), "a last kill that was a suicide is not replayed")
	_client._leave_match_end()

	_client.presentation.settings.set_value(&"reduce_motion", true)
	_client._match_over(0.0, rows)
	_check(_client.winner_reveal.reduced_motion, "Reduce motion is read from the settings")
	_client._leave_match_end()
	_client.presentation.settings.set_value(&"reduce_motion", false)
	game.remove_player(&"u92")
	await get_tree().process_frame
	_done()


## Stands in for the net bridge: only the kill view's two touch points.
class KillBridge extends Node:
	signal killview_received(clip: Dictionary, info: Dictionary)

	func ask_respawn() -> void:
		pass


## A server clip names the killer by the server's entity id, which this client cannot number:
## the stage must still find and pose the bodies the client drew.
func _test_an_online_kill_view_poses_the_bodies() -> void:
	_section("An online kill view poses the bodies the client drew")
	var game := _client.game
	var minted: int = _client.killcam_bodies._local_ids.size()
	_check(_client.killcam_bodies.id_for(game, &"") == 0 and _client.killcam_bodies._local_ids.size() == minted,
		"a world killer's empty key mints no local id")
	var rival: AirdriftPlayer = game.add_player(&"u93", "Rival", false)
	var kc := _client.killcam
	var clock := [100.0]
	kc.now_fn = func() -> float: return clock[0]
	var start := _client.player.controller.state.position + Vector3(0.0, 0.0, -6.0)
	var local_killer: int = _client.killcam_bodies.id_for(game, &"u93")
	var local_victim: int = _client.killcam_bodies.id_for(game, _client.player.player_id)
	while clock[0] < 104.0:
		clock[0] += 1.0 / 60.0
		rival.teleport(start + Vector3(clock[0] - 100.0, 0.0, 0.0))
		kc.frame()
		if absf(clock[0] - 102.0) < 1.0 / 120.0:
			kc.note_kill(local_killer, local_victim, "deagle")
	game.killview_rules.enabled = true
	var bridge := KillBridge.new()
	add_child(bridge)
	var host := AirdriftClientKillView.new()
	add_child(host)
	host.attach(_client, bridge, game)
	host.view.kv.auto_process = false
	var flat := PackedFloat32Array()
	for i in range(12):
		var t := -1.0 + float(i) * 0.2
		flat.append_array(PackedFloat32Array([t, 0.0, 1.6, 0.0, 0.0, 0.0, 0.0, 1.0, 90.0, -1.0, -1.0]))
		flat.resize(flat.size() + GSKillViewRing.AUX)
	# 9000 is a server entity id: nothing on this client is numbered that.
	# The deagle's hash rides the first aux float, as the server's eyes record it.
	var weapon_hash := float(int(String("deagle").hash() & 0xFFFFFF))
	for i in range(12):
		flat[i * (11 + GSKillViewRing.AUX) + 11] = weapon_hash
	var info := {"killer": "Rival", "weapon": "deagle", "killer_key": "u93"}
	var clip := {"v": GSKillViewRing.VERSION, "killer": 9000, "cursor": false, "f": flat, "info": info}
	bridge.killview_received.emit(clip, info)
	_check(host.view.is_active(), "the server's clip starts the kill view")
	for _i in range(6):
		host.view.kv.advance(0.1)
	var posed: Dictionary = host.view.get("_posed")
	_check(posed.has("eye") and posed.has("target"),
		"the stage found the killer and the victim by the server's keys and posed them", str(posed.keys()))
	var screen: Node = host.get_node_or_null("KillerScreen")
	_check(screen != null and screen.label != null and screen.label.text != "",
		"the killer's screen shows the recorded weapon", str(screen.label.text if screen != null and screen.label != null else null))
	var local_layer := 1 << (AirdriftRig.LAYER_LOCAL_BODY - 1)
	_check(host.view.camera.cull_mask & local_layer != 0,
		"the replay camera draws the layer the local body sits on, or the victim is not in their own kill view",
		str(host.view.camera.cull_mask))
	host.view.kv.killcam.skip()
	_check(not host.view.is_active(), "and a skip ends the replay")
	_check(screen.crosshair == null, "which takes the killer's screen down")
	game.killview_rules.enabled = false
	host.queue_free()
	bridge.queue_free()
	game.remove_player(&"u93")
	await get_tree().process_frame
	_done()


## No item switching here, so the wheel jumps: two extra rows on the jump action, and a tick
## (pressed and released inside one frame) reaches the next command as a press.
func _test_the_wheel_jumps() -> void:
	_section("the mouse wheel jumps, one press per tick")
	var keys: GSMenuBindings = _client.menu.bindings
	var wheel_rows := keys.rows.filter(func(r: Dictionary) -> bool:
		return r["action"] == &"gs_fps_jump" and bool(r.get("extra", false)))
	_check(wheel_rows.size() == 2 and keys.row_for_action(&"gs_fps_jump")["default"] == "Space",
		"Space stays and two extra rows (wheel up, wheel down) sit on gs_fps_jump", str(wheel_rows.size()))
	var sampler: GSFpsSampler = _client._active_sampler()
	var _flush := sampler.sample(0.0)
	for button in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var down := InputEventMouseButton.new()
		down.button_index = button
		down.pressed = true
		sampler.handle_event(down)
		var up := InputEventMouseButton.new()
		up.button_index = button
		up.pressed = false
		sampler.handle_event(up)
		_check(sampler.sample(0.0).is_pressed(GSFpsCommand.BUTTON_JUMP),
			"wheel %s is a jump in the next command" % ("up" if button == MOUSE_BUTTON_WHEEL_UP else "down"))
		_check(not sampler.sample(0.0).is_pressed(GSFpsCommand.BUTTON_JUMP),
			"and only that one command")
	_done()


## The client never set [member AirdriftNetBridgeWire.attack_wanted], so the fire bit in every input packet stayed
## false. The left button (pointer captured) and the touch FIRE button now set it, and nothing else does.
func _test_the_fire_bit_follows_the_trigger() -> void:
	_section("the trigger sets attack_wanted, which is the packet's fire bit")
	var bridge := AirdriftNetBridge.new()
	add_child(bridge)
	_client.bridge = bridge
	_check(not _client.fire_wanted() and not bridge.attack_wanted, "idle: no fire")
	_client.mouse_capture_override = true
	_press_left(true)
	_check(_client.fire_wanted(), "the left button with the pointer captured is fire")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(bridge.attack_wanted, "and the frame hands it to the bridge")
	_client.mouse_capture_override = false
	_check(not _client.fire_wanted(), "a released pointer (menu, console) is not fire")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not bridge.attack_wanted, "and the bridge is told so")
	_client.mouse_capture_override = null
	_press_left(false)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not bridge.attack_wanted, "releasing the button clears it")
	_client.bridge = null
	bridge.free()
	_done()


func _press_left(down: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = down
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


## The family's rule since the first play test: M opens the map list (every map, not the
## rotation), and solo a choice changes the map now. The server's half is gs-vote's map menu
## (`dedicated`, gs-vote's suite).
func _test_the_map_menu() -> void:
	_section("M opens the map list, and solo a choice changes the map")
	var menu: GSMenu = _client.menu
	var keys: GSMenuBindings = menu.bindings

	# M, the family's rule since the first play test: the map list, and solo a choice
	# changes it now. The server's half (the owner's flag, the vote) is in `dedicated`.
	_check(keys.key_for(GSMenuBindings.MAPS_ACTION) == "M" and keys.defaults_on("M").size() == 1,
		"the map menu is on M, and nothing else in the table is",
		str(keys.defaults_on("M").map(func(r: Dictionary) -> String: return str(r["label"]))))
	# Closed right before the key: an offline client with no captured pointer (headless) may
	# have put its menu back up, and while anything is open every key is the menu's.
	menu.close_all()
	var map_before: StringName = _client.game.maps.current.id
	var m_key := InputEventKey.new()
	m_key.physical_keycode = KEY_M
	m_key.keycode = KEY_M
	m_key.pressed = true
	_check(menu.handle_event(m_key) and menu.picker.is_open() and menu.picker.items.size() > 1,
		"M opens the map list, more than one to choose", str(menu.picker.items.size()))
	var wanted_map: StringName = &""
	var map_key := KEY_NONE
	for row in range(1, GSMenuPicker.PAGE_SIZE + 1):
		var it: Variant = menu.picker.at_row(row)
		if it is Dictionary and not bool((it as Dictionary)["current"]):
			wanted_map = StringName(str((it as Dictionary)["id"]))
			map_key = KEY_0 + row
			break
	var digit_key := InputEventKey.new()
	digit_key.physical_keycode = map_key
	digit_key.keycode = map_key
	digit_key.pressed = true
	var _picked := menu.handle_event(digit_key)
	for _i in 90:
		await get_tree().physics_frame
	_check(wanted_map != &"" and _client.game.maps.current.id == wanted_map and not menu.picker.is_open(),
		"choosing one changes the map now", "%s, now %s" % [wanted_map, _client.game.maps.current.id])
	# Back where it was, for the checks after this one.
	var _back_map: Variant = await menu.maps.change_fn.call(map_before)
	for _i in 90:
		await get_tree().physics_frame
	_done()


## Stands on a staged map's panel: hidden where there are no stages, one row per section where
## there are, gone with its setting, gone while watching somebody, and fed a personal best and
## a section best through the game's own store (the offline path, which is the same HUD code the
## server's STAGE_REF feeds online; the wire half is in `headless_net`).
func _test_the_stage_splits_panel() -> void:
	_section("The stage splits panel: stages, setting, spectating and a comparison")
	var hud: AirdriftHud = _client.hud
	var panel: GSTimerSplitsPanel = hud.splits_panel
	var settings: GSSettingsManager = _client.presentation.settings
	var _first: Variant = await _client.menu.maps.change_fn.call(&"bhop_g2g_intro")
	for _i in 30:
		await get_tree().physics_frame
	var intro_stages: int = _client.game.timers.stage_count(_client.player.timer.track)
	_check(panel != null and (intro_stages > 0 or not panel.visible),
		"a map with no stage lines has no panel", "stages %d" % intro_stages)

	var _second: Variant = await _client.menu.maps.change_fn.call(&"bhop_g2g_stages")
	for _i in 60:
		await get_tree().physics_frame
	var stages: int = _client.game.timers.stage_count(_client.player.timer.track)
	_check(stages > 0 and panel.visible and panel.section_count == stages + 1,
		"a staged map shows the panel with stages + 1 sections", "stages %d, sections %d" % [stages, panel.section_count])
	_check(panel.rows_shown() == mini(panel.max_rows, stages + 1), "and a row for each", str(panel.rows_shown()))
	_check(panel.get_parent() == hud and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"on the HUD, ignoring the mouse")

	var _off := settings.set_value(&"show_stage_splits", false)
	_check(not panel.visible and panel.section_count == 0, "show_stage_splits off hides it")
	var _on := settings.set_value(&"show_stage_splits", true)
	_check(panel.visible and panel.section_count == stages + 1, "and on brings it back")

	# Spectating: the owner's best against somebody else's run compares nobody with nobody.
	hud.set_spectating(&"somebody")
	_check(not panel.visible, "watching somebody else hides it")
	hud.set_spectating(&"")
	_check(panel.visible, "and it returns when watching stops")

	# A comparison from the game's own store: a personal best with splits and a best section.
	var game: AirdriftGame = _client.game
	var timer: GSTimer = _client.player.timer
	var key: StringName = game.record_key(hud.player_id)
	var record := GSTimerRecord.new()
	record.map_id = game.maps.current.id
	record.track = timer.track
	record.style_id = timer.run.style_id
	record.player_id = key
	record.player_name = "Test"
	record.time = 60.0
	for k in range(1, stages + 1):
		record.splits[k] = 10.0 * float(k)
	var _put := await game.timers.store.put(record)
	var section := GSTimerRecord.new()
	section.map_id = record.map_id
	section.track = record.track
	section.style_id = record.style_id
	section.player_id = key
	section.player_name = "Test"
	section.stage = 1
	section.time = 9.5
	var _put_section := await game.timers.store.put(section)
	await game.refresh_stage_reference(hud.player_id)
	_check(is_equal_approx(panel.comparison_total, 60.0) and panel.comparison_name == "PB",
		"a stored personal best is the panel's comparison", "%s %s" % [panel.comparison_name, panel.comparison_total])
	var _wr := settings.set_value(&"timer_comparison", &"wr")
	_check(panel.comparison_name == "WR", "and Split against = the record switches it", panel.comparison_name)
	var _pb := settings.set_value(&"timer_comparison", &"pb")

	# Online the server's STAGE_REF wins over the local store (which holds a different PB,
	# 60 s, from solo play), and a reference for another map is not accepted.
	game.authoritative = false
	var remote := {
		"map": str(game.maps.current.id), "track": timer.track, "style": timer.run.style_id,
		"stages": stages, "pb": {"splits": {}, "total": 42.0}, "wr": {"splits": {}, "total": 40.0},
		"bests": {},
	}
	hud.apply_stage_reference(remote)
	_check(is_equal_approx(panel.comparison_total, 42.0),
		"a non-authoritative client compares with the server's STAGE_REF, not its own store",
		str(panel.comparison_total))
	var stale := remote.duplicate(true)
	stale["map"] = "some_other_map"
	hud.apply_stage_reference(stale)
	_check(is_equal_approx(panel.comparison_total, 0.0),
		"and a reference for another map is not shown", str(panel.comparison_total))
	hud.apply_stage_reference(remote)
	game.map_ready.emit(game.maps.current)
	_check(is_equal_approx(panel.comparison_total, 42.0), "a map_ready on the same map keeps it")
	stale["map"] = "some_other_map"
	hud._remote_reference = stale
	game.map_ready.emit(game.maps.current)
	_check(hud._remote_reference.is_empty(), "and a map change drops one for the map just left")
	game.authoritative = true
	hud._remote_reference = {}
	hud.refresh_stage_reference()
	_check(is_equal_approx(panel.comparison_total, 60.0),
		"while an authoritative game still reads its own store", str(panel.comparison_total))

	# A section crossing refreshes the reference only when it improved a best.
	var sent: Array[int] = [0]
	var counter := func(_id: StringName, _ref: Dictionary) -> void: sent[0] += 1
	game.stage_reference_changed.connect(counter)
	game.timers.section_filed.emit({"player": key, "improved": false})
	for _i in 5:
		await get_tree().physics_frame
	var after_slower: int = sent[0]
	game.timers.section_filed.emit({"player": key, "improved": true})
	for _i in 5:
		await get_tree().physics_frame
	game.stage_reference_changed.disconnect(counter)
	_check(after_slower == 0 and sent[0] == 1, "a section that improved nothing sends no reference; one that did does",
		"%d then %d" % [after_slower, sent[0]])
	_done()


