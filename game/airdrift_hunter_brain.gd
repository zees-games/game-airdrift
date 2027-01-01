extends "res://addons/gs_npc_ai/runtime/gs_npc_ai_brain.gd"

## How a hunter decides: chase the runner, or patrol the course.
##
## Extended by PATH, not by name. A script inside a mounted gs-cloud pack cannot
## resolve a `class_name`, and a rule you only follow where it is needed is a rule
## nobody notices you have broken.
##
## [b]A hunter cannot catch a player who is running well, and that is the point.[/b]
## The fastest thing here does 8 m/s and a bhop player on a good line does forty. What
## a hunter punishes is stopping — a missed jump, a fall, a stage restart — which is
## exactly the failure a timer already punishes, made visible. So the tree is two
## branches and the interesting one is not the chase:
##
## [codeblock]
## selector
##   sequence (reactive)  has a target?
##     selector
##       sequence (reactive)  one of the squad's two attack slots? -> close on it -> strike
##       action               surround: wait on a ring, working round its back
##   action               search where the runner was probably going
##   action               walk the course, which is where the players will be
## [/codeblock]
##
## The patrol is `GSNpcDirectorFlow`'s doing rather than this file's: a timer map IS a
## critical path — start pad, stages, end — and the director already knows it, so a
## hunter with nothing to chase walks toward the flow position ahead of it. That is
## what puts them where a runner is going rather than where a runner was.

const KEY_HURT_BY := &"g2g.hurt_by"

## Where a brain reaches the game. See [AirdriftHunters].
const HUNTERS_SERVICE := &"airdrift_hunters"

## Every branch is a [GSNpcAiNativeLeaf]: GameSpice Sim walks it and reads the numbers below. A script extending this
## one changes a branch by having its method ([code]_close_in[/code], [code]_strike[/code], ...).
const Leaf := preload("res://addons/gs_npc_ai/tree/gs_npc_ai_native_leaf.gd")

## Metres kept from the other hunters. A course is narrow: three converging on one runner in a corridor would climb
## each other.
const SPACING := 1.4

## Metres a second, from the definition.
var speed: float = 4.0

var _last_attack: float = -999.0

## How far along the course this hunter is patrolling to, 0..1.
var _patrol_flow: float = 0.0

var _hunters: Object = null


## Assigns the character BEFORE the base class looks at it.
##
## [b]`_build` is too late and the failure is silent.[/b]
## [method GSNpcAiBrain._npc_ready] seeds the character from the instance id and puts
## it on the context, both before calling `_build` — so a brain that assigns it inside
## `_build` gets neither, every hunter of a kind shares its preset's seed, and
## `ctx.character` is null for every node in the tree.
# hot-script: rules runs when the hunter spawns. Per-tick work here: WRITE IT IN RUST.
func _npc_ready() -> void:
	character = _character_for(npc.def.id if npc != null and npc.def != null else &"")
	super()


# hot-script: rules runs when the hunter spawns. Per-tick work here: WRITE IT IN RUST.
func _build() -> void:
	_patrol_flow = GSNpcAiNode.deterministic_unit(
		npc.seed if npc != null else 0, 5501
	)

	if npc != null and npc.def != null:
		speed = npc.def.move_speed

	# Two hunters on a runner at once and the rest close behind them on a ring. On a
	# course that is the difference between a corridor blocked by a queue of hunters and a
	# runner who has to get past two and then finds a third waiting the other side.
	var attack_children: Array[GSNpcAiNode] = [
		_leaf(&"has an attack slot", Leaf.Op.ATTACK_SLOT, &"_has_slot"),
		_leaf(&"close in", Leaf.Op.CLOSE_ON, &"_close_in", 1.0, 0.0, SPACING),
		_leaf(&"strike", Leaf.Op.STRIKE, &"_strike", 1.0, 1.2),
	]

	var engage_children: Array[GSNpcAiNode] = [
		GSNpcAiSequence.reactive_with(&"attack", attack_children),
		_leaf(&"surround", Leaf.Op.SURROUND, &"_surround", 0.8, tune(&"reach", 2.0) + 2.0, SPACING),
	]

	var fight_children: Array[GSNpcAiNode] = [
		_leaf(&"has a target", Leaf.Op.HAS_TARGET, &"_has_target"),
		GSNpcAiSelector.new(&"engage", engage_children),
	]

	var root_children: Array[GSNpcAiNode] = [
		# Reactive, which is gs-npc-ai's own warning made into an idiom: a plain
		# sequence resumes at the child that returned RUNNING and never re-asks its
		# guard, so a hunter chases a target it no longer has — for ever, because the
		# thing that would clear the chase is the condition it stopped asking.
		GSNpcAiSequence.reactive_with(&"hunt", fight_children),
		# Between the hunt and the patrol. Without it a hunter that lost a runner round a
		# corner went straight back to its patrol point the moment gs-npc's grace ran out,
		# and the sprinter's fourteen seconds of `memory_time` were read by nothing.
		_leaf(&"search", Leaf.Op.SEARCH, &"_search", 0.75, 0.0, SPACING),
		# The course rather than a wander: a wandering hunter on a linear course spends most
		# of its life in a corner nobody passes. The point comes from
		# [method AirdriftHunters.patrol_point].
		_leaf(&"patrol", Leaf.Op.COURSE, &"_patrol", 0.5, 0.0, SPACING),
	]

	tree = GSNpcAiSelector.new(&"root", root_children)


# hot-script: rules runs when the hunter spawns. Per-tick work here: WRITE IT IN RUST.
func _leaf(label: StringName, op: int, method: StringName, scale: float = 1.0, radius: float = 0.0, spacing: float = 0.0) -> GSNpcAiNode:
	return Leaf.new(label, op, scale, radius, spacing, Leaf.hook_of(self, method))


# hot-script: rules runs on a hit, one blackboard write. Per-tick work here: WRITE IT IN RUST.
func _npc_damaged(_amount: float, by: StringName) -> void:
	if blackboard != null and by != &"":
		# A memory with a lifetime rather than a field. The blackboard forgets, which
		# is what stops a hunter bearing a grudge against somebody who left.
		blackboard.put(KEY_HURT_BY, by, 8.0)


# hot-script: rules runs on a landed blow, at most once per attack_interval. Per-tick work here: WRITE IT IN RUST.
func _deal_damage(victim: StringName, amount: float) -> void:
	if _hunters == null:
		_hunters = GSRegistry.get_service(HUNTERS_SERVICE)

	if _hunters == null or not _hunters.has_method("hunter_attack"):
		return

	_hunters.call("hunter_attack", npc, victim, amount)


## Who a hunter is, by kind. Two presets rather than one with a multiplier, because a
## multiplier makes every hunter the same hunter at a different speed.
# hot-script: rules runs when the hunter spawns. Per-tick work here: WRITE IT IN RUST.
static func _character_for(kind: StringName) -> GSNpcAiCharacter:
	if kind == &"g2g_sprinter":
		var sprinter := GSNpcAiCharacter.hard()
		sprinter.id = &"g2g.sprinter"
		sprinter.reaction_time = 0.15
		sprinter.memory_time = 14.0
		sprinter.aggression = 0.85
		sprinter.self_preservation = 0.6
		return sprinter

	var stalker := GSNpcAiCharacter.normal()
	stalker.id = &"g2g.stalker"
	stalker.reaction_time = 0.5
	stalker.memory_time = 8.0
	stalker.aggression = 0.6
	stalker.self_preservation = 0.2
	return stalker
