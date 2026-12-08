extends CanvasLayer
## No class_name: a mounted pack cannot resolve one; callers preload this file by path.
## What a client shows when its first map could not be loaded: a full-screen, persistent message,
## never an empty grey world (a native export with no map pack and no way to download one). It stays up; the player quits or fixes the pack and restarts.

const LAYER := 128


## Connects [param game]'s first-map signals: a failure goes to [param on_failed] (the client's cover and gate),
## a replacement by a shipped map becomes a notice on the client's HUD saying which map and why.
static func wire(game: Node, client: Node, on_failed: Callable) -> void:
	game.first_map_failed.connect(on_failed)
	game.first_map_fell_back.connect(func(wanted: StringName, used: StringName, reason: String) -> void:
		var text := "Could not load %s (%s); playing %s." % [String(wanted), reason, String(used)]  # perf-lint: allow string_build (once)
		GSLog.warn("g2g.client", text)
		if client.hud != null:
			client.hud.notice(text))


## Builds the cover and adds it under [param parent]. [param reason] is the failure's message.
static func show_on(parent: Node, map_id: StringName, reason: String) -> CanvasLayer:
	var cover := CanvasLayer.new()  # no instance state, so a plain layer is enough (a pack script cannot name its own class)
	cover.name = "MapErrorCover"
	cover.layer = LAYER
	var back := ColorRect.new()
	back.color = Color(0.08, 0.08, 0.1, 1.0)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	cover.add_child(back)
	var label := Label.new()
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = "Could not load the map %s.\n\n%s\n\nCheck your connection, then restart the game. The log is in %s." % [  # perf-lint: allow string_build (one error screen)
		String(map_id), reason, ProjectSettings.globalize_path("user://logs")]
	label.add_theme_font_size_override("font_size", 22)
	back.add_child(label)
	parent.add_child(cover)
	return cover
