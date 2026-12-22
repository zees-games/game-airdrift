extends "headless_net_maps.gd"

## The disk-loaded map section of headless_net.gd, split out for size.

func _test_map_disk_stamped() -> void:
	_section("changing the map: an imported map loaded from disk")
	if _fixture_keys.is_empty():
		_check(false, "the delivered section made a signing key")
		_done()
		return
	var id := &"airdrift_disk_fixture"
	var same := &"airdrift_disk_released"
	_server_game.config.map_content_owner = "someone"
	# Both are released as 1.2.15; then this server's copy of the first is changed.
	var published := _publish_map_fixture(id, "1.2.15", _fixture_keys, "someone")
	var released := _publish_map_fixture(same, "1.2.15", _fixture_keys, "someone")
	_check(published.ok and released.ok, "two maps are released as someone/<id>@1.2.15")
	var dir := SYNC_FIXTURE_ROOT.path_join("src").path_join(String(id))
	var json := FileAccess.open(dir.path_join("%s.json" % id), FileAccess.READ_WRITE)
	json.seek_end()
	json.store_string("\n")
	json.close()
	var map := AirdriftMapCatalogue.at_directory(id, dir)
	_check(map != null and map.is_local() and _server_game.maps.catalogue.add(map).ok,
		"a map read from a plain directory joins the server's catalogue local")
	if map == null:
		_done()
		return

	var listed := AirdriftMapCatalogue.list_local
	AirdriftMapCatalogue.list_local = true
	var offline: GSResult = await _server_game.ensure_map_content(id)
	AirdriftMapCatalogue.list_local = listed
	_check(offline.ok and map.is_local(), "an offline game leaves it local, so it is never downloaded",
		"%s %s" % [map.content_id, map.content_version])

	var expected := AirdriftMapCatalogue.UNPUBLISHED + AirdriftMapCatalogue.pack_version(dir).get_slice("-", 1)
	var ensured: GSResult = await _server_game.ensure_map_content(id)
	_check(ensured.ok and String(map.content_id) == "someone/%s" % id and map.content_version == expected,
		"with no release to compare, it is announced as unpublished",
		"%s %s" % [map.content_id, map.content_version])

	_cloud.bases = PackedStringArray(["http://fixture"])
	_server_game.json_fetch_fn = func(_url: String) -> GSResult: return GSResult.success({"version": "1.2.15"})
	ensured = await _server_game.ensure_map_content(id)
	map = _server_game.maps.catalogue.get_map(id)
	_check(ensured.ok and map.content_version == expected,
		"and one that differs from the release is not announced as the release", map.content_version)

	var refused: Array[String] = []
	var on_refused := func(map_id: StringName, why: String) -> void: refused.append("%s: %s" % [map_id, why])
	_client_bridge.map_refused.connect(on_refused)
	_client_game.maps.catalogue.add(AirdriftMapCatalogue.at_directory(id, dir))
	var outcome := await _change_and_pump(id, 8.0)
	var followed := await _until_client_on(id, 3.0)
	_check(bool(outcome["ok"]) and followed and refused.is_empty(),
		"a client with the same files follows it there", "%s %s" % [outcome["reason"], refused])

	await _change_and_pump(&"surf_g2g_intro", 8.0)
	await _until_client_on(&"surf_g2g_intro", 3.0)
	_client_game.maps.catalogue.remove(id)
	var timeout_sec := _server_bridge.map_host.sync_timeout_sec
	_server_bridge.map_host.sync_timeout_sec = SYNC_TIMEOUT
	await _change_and_pump(id, SYNC_TIMEOUT + 3.0)
	_check(refused.size() == 1 and refused[0].contains("%s, which is not published" % id),
		"a client without them is told which map and why", str(refused))
	_server_bridge.map_host.sync_timeout_sec = timeout_sec
	await _change_and_pump(&"surf_g2g_intro", 8.0)

	await _check_released_disk_map(same, refused)

	_client_bridge.map_refused.disconnect(on_refused)
	_server_game.json_fetch_fn = Callable()
	_cloud.bases = PackedStringArray()
	_server_game.config.map_content_owner = ""
	await _change_and_pump(&"surf_g2g_intro", 8.0)
	_server_game.maps.catalogue.remove(id)
	_server_game.maps.catalogue.remove(same)
	var builtin := _server_game.maps.catalogue.get_map(&"bhop_g2g_intro")
	_check(builtin != null and builtin.is_local(), "while a built-in map stays local, in every client's build")
	_done()


## A disk copy that is the release: played from it, and downloadable.
func _check_released_disk_map(same: StringName, refused: Array[String]) -> void:
	refused.clear()
	var src := SYNC_FIXTURE_ROOT.path_join("src").path_join(String(same))
	_server_game.maps.catalogue.add(AirdriftMapCatalogue.at_directory(same, src))
	var ensured: GSResult = await _server_game.ensure_map_content(same)
	var map := _server_game.maps.catalogue.get_map(same)
	_check(ensured.ok and map.content_version == "1.2.15"
		and str(map.meta.get("manifest", "")).begins_with("res://gs_cloud/someone/%s/1.2.15/" % same),
		"a copy that is the release is played from the release", str(map.describe()))
	var outcome := await _change_and_pump(same, 8.0)
	var followed := await _until_client_on(same, 3.0)
	_check(bool(outcome["ok"]) and followed and refused.is_empty()
		and str(_client_game.maps.world.get("manifest_path")).begins_with("res://gs_cloud/someone/%s/1.2.15/" % same),
		"and a client without it downloads it and follows", "%s %s" % [outcome["reason"], refused])
