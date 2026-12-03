class_name AirdriftMapErrorCover
extends CanvasLayer
## What a client shows when its first map could not be loaded: a full-screen, persistent message,
## never the empty grey world the player used to be left with (a native export with no map pack and no
## way to download one). It stays up; the player quits or fixes the pack and restarts.

const LAYER := 128


## Builds the cover and adds it under [param parent]. [param reason] is the failure's message.
static func show_on(parent: Node, map_id: StringName, reason: String) -> AirdriftMapErrorCover:
	var cover := AirdriftMapErrorCover.new()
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
