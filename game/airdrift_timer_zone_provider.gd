extends "res://addons/gs_game/runtime/gs_game_map_edit_provider.gd"
## GameSpice Timer's zones as a tab of gs-game's in-game map editor. Neither addon names the other: every call here is the catalog's.

var catalog: GSTimerZoneCatalog = null
## The editor this is a tab of, asked whether this player may edit (the server checks each edit again).
var mode: GSGameMapEditMode = null
var offline: bool = false


func _init(editor: GSTimerZoneEditor = null, p_mode: GSGameMapEditMode = null, p_offline: bool = false) -> void:
	catalog = GSTimerZoneCatalog.new(editor)
	mode = p_mode
	offline = p_offline
	# The signals' own emit, not a lambda: a lambda would hold this object and the catalog in a cycle.
	catalog.changed.connect(changed.emit)
	catalog.status.connect(status.emit)
	catalog.selection_wanted.connect(selection_wanted.emit)


func id() -> String:
	return catalog.id()


func title() -> String:
	return catalog.title()


func refuse_reason() -> String:
	if not offline and mode != null and not mode.may_edit():
		return "Zone editing needs an admin account on this server."
	return catalog.refuse_reason()


func attach(with: Dictionary) -> void:  # perf-lint: allow untyped_array (the base signature)
	context = with
	catalog.attach(with)


func detach() -> void:
	context = {}  # perf-lint: allow alloc (the editor closing, once)
	catalog.detach()


func set_shown(on: bool) -> void:
	catalog.set_shown(on)


func kinds() -> Array[Dictionary]:
	return catalog.kinds()


func rows() -> Array[Dictionary]:
	return catalog.rows()


func placement(object_id: String) -> Dictionary:  # perf-lint: allow untyped_array (the base signature)
	return catalog.placement(object_id)


func outline(object_id: String) -> AABB:
	return catalog.outline(object_id)


func place(object_id: String, to: Dictionary) -> bool:  # perf-lint: allow untyped_array (the base signature)
	return catalog.place(object_id, to)


func create(kind: String, pos: Vector3, facing: Vector3) -> String:
	return catalog.create(kind, pos, facing)


func duplicate_object(object_id: String, pos: Vector3) -> String:
	return catalog.duplicate_object(object_id, pos)


func remove(object_id: String) -> bool:
	return catalog.remove(object_id)


func properties(object_id: String) -> Array[Dictionary]:
	return catalog.properties(object_id)


func set_property(object_id: String, key: String, value: Variant) -> bool:
	return catalog.set_property(object_id, key, value)


func selection_changed(ids: PackedStringArray) -> void:
	catalog.selection_changed(ids)


func handle_key(key: InputEventKey) -> bool:
	return catalog.handle_key(key)


func key_hints() -> Array[PackedStringArray]:
	return catalog.key_hints()


func undo() -> bool:
	return catalog.undo()


func redo() -> bool:
	return catalog.redo()


func undo_count() -> int:
	return catalog.undo_count()


func redo_count() -> int:
	return catalog.redo_count()


func dirty() -> bool:
	return catalog.dirty()


func save() -> String:
	return catalog.save()


func revert() -> String:
	return catalog.revert()


func export_text() -> String:
	return catalog.export_text()


func import_text(text: String) -> String:
	return catalog.import_text(text)
