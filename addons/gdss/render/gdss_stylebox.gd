@tool
class_name GdssStylebox
extends GdssGpuRenderer

enum ArgKind { LITERAL, VALUE, GLOBAL, INSTANCE, LOCAL, DOLLAR }

const _NO_INPUTS: Array = []
const EXIT_KEY: String = "on_hide()"

static var _no_props: Array[GdssProp] = _read_only_props()
static var _interned: Dictionary = {}
static var _arg_plans: Dictionary = {}
static var _container_exits: Dictionary[int, int] = {}
static var _exit_serial: int = 0
static var _patterns: Dictionary = {}
static var _warned_patterns: Dictionary = {}


static func _read_only_props() -> Array[GdssProp]:
	var props: Array[GdssProp] = []
	props.make_read_only()
	return props


func _resolve_time(prop_name: String, state: String) -> float:
	var seconds: float = GdssTransition.time_for(_get_parsed_val("transition_time", state, 0.0), prop_name)
	if seconds >= 0.0:
		return seconds
	return maxf(GdssTransition.time_for(_get_parsed_val("transition_time", _default_state(), 0.0), prop_name), 0.0)


func _default_state() -> String:
	var node_type: GdssNodeType = _resolve_gdss_node()
	return node_type.states.get(0) if node_type and not node_type.states.is_empty() else "all"


func _transition_candidates(from_state: String, to_state: String, in_flight: bool = true) -> PackedStringArray:
	var animatable: Dictionary = _get_animatable_props()
	var entry: Dictionary = _resolve_entry()
	var names: Dictionary[String, bool] = {}
	var sources: Array = [entry.get(from_state), entry.get(to_state)]
	if in_flight and _transition != null:
		sources.append(_transition.values)
		sources.append(_transition.args)
	for source: Variant in sources:
		if not source is Dictionary:
			continue
		for prop_name: String in source as Dictionary:
			if animatable.has(prop_name):
				names.set(prop_name, true)
	return PackedStringArray(names.keys())


var _slot_state: String = ""
var _drawn_in_pass: bool = false

var _ref_path: NodePath = NodePath()
var _ref_node: Node = null
var _applying: bool = false

var _entry_cache: Dictionary = _NONE
var _entry_inputs: Array = _NO_INPUTS
var _scoped_vars: Dictionary = _NONE
var _ancestor_states: int = -1
var _styled_props_cache: Variant = null
var _shared: GdssSharedEntry = null

var _gdss_node: GdssNodeType = null

var _style_vals_cache: Dictionary = _NONE
var _style_dynamic: Array[GdssProp] = _no_props
var _style_vals_state: String = GdssTransitionState.UNSET_STATE
var _nonstyle_dynamic: Array[GdssProp] = _no_props
var _nonstyle_state: String = GdssTransitionState.UNSET_STATE

var ref: Node:
	get:
		if is_instance_valid(_ref_node):
			return _ref_node
		if not Engine.is_editor_hint() or _ref_path.is_empty():
			return null
		var tree: SceneTree = Engine.get_main_loop() as SceneTree
		if tree == null:
			return null
		var resolved: Node = tree.root.get_node_or_null(_ref_path)
		if is_instance_valid(resolved):
			_ref_node = resolved
			_connect_ref_signals(_ref_node)
		return resolved
	set(v):
		_gdss_node = null
		_events_synced_for = null
		if _ref_node != null and _ref_node != v:
			_disconnect_ref_signals(_ref_node)
		_ref_node = v
		if v == null:
			_ref_path = NodePath()
			return
		if Engine.is_editor_hint() and v.is_inside_tree():
			_ref_path = v.get_path()
		_connect_ref_signals(v)


static var _seeding: bool = false
var _first_drawn_frame: int = -1
var current_state: String = "":
	set(s):
		if s == current_state:
			return
		if _seeding:
			current_state = s
			return
		if _applying:
			if not _state_sync_queued:
				_state_sync_queued = true
				_sync_active_state.call_deferred()
			return
		if _events != null and not _events.held.is_empty():
			current_state = s
			_notify_descendant_rules()
			if _events.hold_next:
				_release_hold(_events.hold_id)
			return
		var previous: String = current_state
		var settle: bool = _transition != null and _transition.needs_apply
		if not previous.is_empty() and _was_rendered():
			_start_transition(previous, s)
			_play_sfx(s)
		current_state = s
		if settle or _state_changes_overrides(previous, s):
			_apply_overrides(not previous.is_empty())
		_notify_descendant_rules()
		if ref != null:
			_safe_redraw()


var _transition: GdssTransitionState = null
var _state_sync_queued: bool = false
var _applied_node_props: Dictionary = _NONE
var _applied_overrides: Dictionary = _NONE
var _theme_memo: Dictionary = _NONE
var _memo_entry: Dictionary = _NONE
var _bulk: int = 0
var _font_xform: bool = false
var _style_revision: int = 0

var _events_synced_for: Variant = null
var _events: GdssEventState = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _transition != null and _transition.tween != null:
			_transition.tween.kill()
		if not Engine.is_editor_hint():
			return
		var interp: GdssStylesheet = GdssStylesheet.get_instance()
		if not is_instance_valid(interp):
			return
		var cb: Callable = Callable(self, &"_on_parsed_changed")
		if interp.parsed_changed.is_connected(cb):
			interp.parsed_changed.disconnect(cb)


func _connect_ref_signals(v: Node) -> void:
	if not Engine.is_editor_hint():
		return
	if not v.is_connected("renamed", _on_ref_renamed):
		v.connect("renamed", _on_ref_renamed)
	if not v.is_connected("tree_entered", _on_ref_tree_entered):
		v.connect("tree_entered", _on_ref_tree_entered)
	if not v.is_connected("tree_exiting", _on_ref_tree_exiting):
		v.connect("tree_exiting", _on_ref_tree_exiting)
	var interp: GdssStylesheet = GdssStylesheet.get_instance()
	if is_instance_valid(interp) and not interp.parsed_changed.is_connected(_on_parsed_changed):
		interp.parsed_changed.connect(_on_parsed_changed)


func _disconnect_ref_signals(v: Node) -> void:
	if not Engine.is_editor_hint() or not is_instance_valid(v):
		return
	if v.is_connected("renamed", _on_ref_renamed):
		v.disconnect("renamed", _on_ref_renamed)
	if v.is_connected("tree_entered", _on_ref_tree_entered):
		v.disconnect("tree_entered", _on_ref_tree_entered)
	if v.is_connected("tree_exiting", _on_ref_tree_exiting):
		v.disconnect("tree_exiting", _on_ref_tree_exiting)


func _classify_nonstyle(node_type: GdssNodeType, entry: Dictionary, state: String) -> void:
	_nonstyle_state = state
	if _shared != null and _shared.nonstyle_live.has(state):
		_nonstyle_dynamic = _shared.nonstyle_live.get(state)
		return
	var dynamic: Array[GdssProp] = []
	var prop_map: Dictionary[String, GdssProp] = node_type.get_props_by_name()
	var seen: Dictionary[String, bool] = {}
	for source_state: String in [state, "all"]:
		if not entry.has(source_state):
			continue
		for prop_name: String in entry.get(source_state):
			if seen.has(prop_name):
				continue
			seen.set(prop_name, true)
			var prop: GdssProp = prop_map.get(prop_name)
			if prop == null or prop.category == GdssProp.Category.STYLE:
				continue
			var raw: Variant = GdssCascade.raw_value(entry, state, prop_name)
			if not GdssValue.is_live(raw):
				continue
			dynamic.append(prop)
			if _shared != null and GdssValue.is_shareable_live(raw):
				_shared.mark_global_only(state, prop_name)
	_nonstyle_dynamic = dynamic
	if _shared != null:
		_shared.nonstyle_live.set(state, dynamic)


func _on_ref_renamed() -> void:
	if is_instance_valid(_ref_node) and _ref_node.is_inside_tree():
		_ref_path = _ref_node.get_path()


func _on_ref_tree_entered() -> void:
	if is_instance_valid(_ref_node):
		_ref_path = _ref_node.get_path()
		_repositioned()
		GdssNodeBinder.apply_mode_tree.call_deferred(_ref_node)


func _repositioned() -> void:
	if ref == null or not GdssStylesheet.has_descendant_rules:
		return
	GdssNodeBinder.reposition(ref)


func _on_ref_tree_exiting() -> void:
	_free_gpu_ci()
	if is_instance_valid(_ref_node) and _ref_node.is_inside_tree():
		_ref_path = _ref_node.get_path()


func _invalidate_entry_cache() -> void:
	_invalidate_entry_cache_self()
	var node: Node = ref
	if node == null:
		return
	for stylebox: GdssStylebox in GdssNodeBinder.get_styleboxes(node):
		if stylebox != self:
			stylebox._invalidate_entry_cache_self()


func _invalidate_entry_cache_self() -> void:
	_styled_props_cache = null
	_entry_cache = _NONE
	_entry_inputs = _NO_INPUTS
	_ancestor_states = -1
	_shared = null
	_gdss_node = null
	_style_vals_state = GdssTransitionState.UNSET_STATE
	_style_vals_cache = _NONE
	_style_dynamic = _no_props
	if _transition != null:
		_transition.style_state = GdssTransitionState.UNSET_STATE
	_nonstyle_state = GdssTransitionState.UNSET_STATE
	_nonstyle_dynamic = _no_props
	_memo_entry = _NONE


func _resolve_gdss_node() -> GdssNodeType:
	if _gdss_node != null:
		return _gdss_node
	var node: Node = ref
	if node == null:
		return null
	_gdss_node = GDSS._get_node_types().get(node.get_class())
	return _gdss_node


func _on_parsed_changed() -> void:
	if ref == null:
		return
	GDSS._invalidate_texture_cache()
	_invalidate_entry_cache()
	_apply_overrides()
	emit_changed()
	if ref is CanvasItem:
		(ref as CanvasItem).queue_redraw()
	if Engine.is_editor_hint():
		ref.notify_property_list_changed()
		var parent: Node = ref.get_parent()
		if is_instance_valid(parent) and parent is CanvasItem:
			(parent as CanvasItem).queue_redraw()


func _clear_overrides() -> void:
	var node: Node = ref
	if node == null:
		return
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type == null:
		return
	var control: Variant = node
	remove_applied_overrides(control)
	_reset_node_props(node_type, control, true)


func _apply_theme_prop(prop: GdssProp, control: Variant, node_type: GdssNodeType, val: Variant) -> void:
	if _theme_memo.has(prop.name):
		var memo: Variant = _theme_memo.get(prop.name)
		if typeof(memo) == typeof(val) and memo == val:
			return
	_open_bulk()
	if prop.category == GdssProp.Category.NODE_PROPERTY:
		_applied_node_props = _writable(_applied_node_props)
	else:
		_applied_overrides = _writable(_applied_overrides)
	_theme_memo = _writable(_theme_memo)
	_theme_memo.set(prop.name, val)
	var font_changed: bool = GdssThemeApplier.apply(prop, control, node_type, val, _applied_overrides, _applied_node_props)
	_forget_overwritten(prop, node_type)
	if font_changed:
		_refresh_font_transform(control, node_type)


func _forget_overwritten(prop: GdssProp, node_type: GdssNodeType) -> void:
	if prop.name == "modulate":
		_theme_memo.erase("opacity")
	elif prop.category == GdssProp.Category.COLOR and not prop.category_subproperties.is_empty() and _theme_memo.size() > 1:
		for key: String in node_type.color_targets(prop):
			if key != prop.name and _theme_memo.has(key):
				_theme_memo.erase(key)
		if node_type.is_static:
			for key: String in node_type.color_targets(prop):
				_theme_memo.erase("slot:" + key)


func _open_bulk() -> void:
	if _bulk != 1:
		return
	_bulk = 2
	var target: Variant = ref
	target.begin_bulk_theme_override()


func _close_bulk() -> void:
	if _bulk == 2:
		var target: Variant = ref
		target.end_bulk_theme_override()
		_applied_overrides = _intern(_applied_overrides)
		if not GdssSharedEntry._holds_objects(_theme_memo):
			_theme_memo = _intern(_theme_memo)
	_bulk = 0


func remove_applied_overrides(control: Variant) -> void:
	_theme_memo = _NONE
	if _applied_overrides.is_empty():
		return
	GdssThemeApplier.remove_overrides(control, _writable(_applied_overrides))
	_applied_overrides = _NONE


func _override_slot_color(control: Variant, node_type: GdssNodeType, key: String, value: Color) -> void:
	var memo_key: String = "slot:" + key
	if _theme_memo.get(memo_key) == value:
		return
	_theme_memo = _writable(_theme_memo)
	_theme_memo.set(memo_key, value)
	_open_bulk()
	_applied_overrides = _writable(_applied_overrides)
	GdssThemeApplier.override_color(control, node_type, key, value, _applied_overrides)


static func _writable(source: Dictionary) -> Dictionary:
	return source.duplicate() if source.is_read_only() else source


static func _intern(source: Dictionary) -> Dictionary:
	if source.is_read_only():
		return source
	if source.is_empty():
		return _NONE
	var shared: Variant = _interned.get(source)
	if shared != null:
		return shared
	if _interned.size() >= 4096:
		_interned.clear()
	source.make_read_only()
	_interned.set(source, source)
	return source


func _set_tweened(prop_name: String, value: Variant) -> void:
	_ensure_transition().values.set(prop_name, value)


func _set_tweened_args(prop_name: String, args: Array[Variant]) -> void:
	_ensure_transition().args.set(prop_name, args)


func _ensure_transition() -> GdssTransitionState:
	if _transition == null:
		_transition = GdssTransitionState.new()
	return _transition


func _tweened(prop_name: String, fallback: Variant) -> Variant:
	return _transition.values.get(prop_name, fallback) if _transition != null else fallback


func _reset_node_props(node_type: GdssNodeType, control: Variant, skip_tweened: bool) -> void:
	if _applied_node_props.is_empty():
		return
	var props_by_name: Dictionary = node_type.get_props_by_name()
	for prop_name: String in _applied_node_props.keys():
		if skip_tweened and _transition != null and _transition.values.has(prop_name):
			continue
		var prop: GdssProp = props_by_name.get(prop_name)
		if prop != null:
			_apply_theme_prop(prop, control, node_type, prop.get_default_value())
		_applied_node_props.erase(prop_name)


func _apply_overrides(clear: bool = true) -> void:
	var node: Node = ref
	if node == null or _applying:
		return
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type == null:
		return
	if not GDSS.resolve_mode(node):
		return
	_bulk = 1
	_apply_overrides_unwrapped(node_type, node, clear)
	_close_bulk()


func _apply_overrides_unwrapped(node_type: GdssNodeType, control: Variant, clear: bool) -> void:
	if _applying:
		return
	_applying = true
	var entry: Dictionary = _resolve_entry()
	var clean: bool = clear or is_same(entry, _memo_entry) \
		or (_theme_memo.is_empty() and _applied_overrides.is_empty() and _applied_node_props.is_empty())
	if clear and not is_same(entry, _memo_entry):
		_open_bulk()
		_clear_overrides()
	_memo_entry = entry if clean else _NONE
	var state: String = _get_state()
	var styled: Dictionary = _entry_styled_props(entry)
	var slot_states: PackedStringArray = node_type.states if node_type.is_static and not _slot_state.is_empty() else PackedStringArray()
	var is_secondary_slot: bool = not slot_states.is_empty() and _slot_state != slot_states.get(0)
	for prop: GdssProp in _apply_plan(node_type, styled):
		if prop.category == GdssProp.Category.STYLE:
			var pad_raw: Variant = _tweened(prop.name, _get_val_cached(prop.name, entry, state, prop.get_default_value()))
			_apply_padding(Vector4(pad_raw if pad_raw != null else prop.get_default_value()))
			continue
		if is_secondary_slot:
			continue
		var val: Variant = _get_val_cached(prop.name, entry, state, prop.get_default_value())
		if val == null:
			val = prop.get_default_value()
		_apply_theme_prop(prop, control, node_type, val)
		if prop.category == GdssProp.Category.COLOR and not slot_states.is_empty():
			for slot: String in slot_states.slice(1):
				var slot_color: String = prop.name.trim_suffix("color") + slot + "_color"
				var slot_val: Variant = _get_val_cached(prop.name, entry, slot, val)
				if node_type.colors.has(slot_color) and slot_val is Color:
					_override_slot_color(control, node_type, slot_color, slot_val)
	_refresh_font_transform(control, node_type)
	_applying = false


func _state_changes_overrides(from_state: String, to_state: String) -> bool:
	if _shared == null or from_state.is_empty() or _memo_entry.is_empty() or not is_same(_resolve_entry(), _memo_entry):
		return true
	return _plan_touches(from_state) or _plan_touches(to_state)


func _plan_touches(state: String) -> bool:
	if _shared.plan_states.has(state):
		return _shared.plan_states.get(state)
	var block: Variant = _memo_entry.get(state)
	var touches: bool = false
	if block is Dictionary:
		for prop: GdssProp in _shared.apply_plan:
			if (block as Dictionary).has(prop.name):
				touches = true
				break
	_shared.plan_states.set(state, touches)
	return touches


func _apply_plan(node_type: GdssNodeType, styled: Dictionary) -> Array[GdssProp]:
	var props: Array[GdssProp] = node_type.get_enabled_props()
	if _shared != null and is_same(_shared.apply_plan_source, props):
		return _shared.apply_plan
	var plan: Array[GdssProp] = []
	for prop: GdssProp in props:
		if prop.category == GdssProp.Category.STYLE:
			if prop.name == "padding":
				plan.append(prop)
		elif styled.has(prop.name):
			plan.append(prop)
	if _shared != null:
		_shared.apply_plan = plan
		_shared.apply_plan_source = props
		_shared.plan_states.clear()
	return plan


func _apply_single_override(prop: GdssProp, val: Variant) -> void:
	var node: Node = ref
	if node == null:
		return
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type == null:
		return
	if val == null:
		val = prop.get_default_value()
	var was_applying: bool = _applying
	_applying = true
	var outer: int = _bulk
	if outer == 0:
		_bulk = 1
	_apply_theme_prop(prop, node, node_type, val)
	if outer == 0:
		_close_bulk()
	_applying = was_applying


func _kill_tween() -> void:
	if _transition == null:
		return
	if _transition.tween != null:
		_transition.tween.kill()
	_transition = null
	_style_revision += 1


func reapply() -> void:
	_kill_tween()
	_invalidate_entry_cache()
	_apply_overrides()
	emit_changed()


func refresh_globals() -> void:
	if _transition != null:
		_transition.live_generation = -1
	if _applying:
		return
	var node: Node = ref
	if node == null:
		return
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type == null:
		return
	var entry: Dictionary = _resolve_entry()
	if entry.is_empty():
		return
	var state: String = _get_state()
	if _nonstyle_state != state:
		_classify_nonstyle(node_type, entry, state)
	if _nonstyle_dynamic.is_empty():
		return
	var values: Array = []
	var changed: bool = false
	for prop: GdssProp in _nonstyle_dynamic:
		var val: Variant = _live_value(prop, entry, state)
		if val == null:
			val = prop.get_default_value()
		values.append(val)
		if not changed and (not _theme_memo.has(prop.name) or typeof(_theme_memo.get(prop.name)) != typeof(val) or _theme_memo.get(prop.name) != val):
			changed = true
	if not changed:
		return
	_applying = true
	_bulk = 1
	for i: int in _nonstyle_dynamic.size():
		_apply_theme_prop(_nonstyle_dynamic.get(i), node, node_type, values.get(i))
	var styled: Dictionary = _entry_styled_props(entry)
	if styled.has("char_skew") or styled.has("char_embolden"):
		_refresh_font_transform(node, node_type)
	_close_bulk()
	_applying = false


func _get_animatable_props() -> Dictionary:
	var node_type: GdssNodeType = _resolve_gdss_node() if ref != null else null
	return node_type.get_animatable_props() if node_type != null else {}


func _safe_redraw() -> void:
	var node: Node = ref
	if node == null:
		return
	if node is CanvasItem:
		(node as CanvasItem).queue_redraw()
	else:
		emit_changed()


func _was_rendered() -> bool:
	return _first_drawn_frame != -1 and Engine.get_process_frames() > _first_drawn_frame


func queue_state_sync(node_type: GdssNodeType) -> void:
	if _state_sync_queued or not ref is CanvasItem:
		return
	if node_type.resolve_state(ref as CanvasItem) != current_state:
		_state_sync_queued = true
		_sync_active_state.call_deferred()


func _sync_state_in_draw(node_type: GdssNodeType) -> void:
	_drawn_in_pass = true
	if _state_sync_queued or not ref is CanvasItem:
		return
	var active: String = node_type.resolve_state(ref as CanvasItem)
	if active == current_state:
		return
	if current_state.is_empty() or _applying or (_events != null and not _events.held.is_empty()) \
		or (_transition != null and _transition.needs_apply) \
		or _state_changes_overrides(current_state, active) \
		or (GdssStylesheet.has_descendant_rules and _has_ancestor_state_rules()):
		_state_sync_queued = true
		_sync_active_state.call_deferred()
		return
	current_state = active


func _sync_active_state() -> void:
	_state_sync_queued = false
	var node: Node = ref
	if not node is CanvasItem:
		return
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type == null:
		return
	current_state = node_type.resolve_state(node as CanvasItem)


func _transition_plan(from_state: String, to_state: String, timing_state: String) -> Array:
	var key: String = from_state + "|" + to_state + "|" + timing_state
	if _shared != null and _shared.transition_plans.has(key):
		return _shared.transition_plans.get(key)
	var default_state: String = _default_state()
	var time_raw: Variant = _get_parsed_val("transition_time", timing_state, 0.0)
	var base_time_raw: Variant = _get_parsed_val("transition_time", default_state, 0.0)
	var longest: float = maxf(GdssTransition.longest_time(time_raw), GdssTransition.time_in(time_raw, base_time_raw, GdssValue.SCOPED_TIME_ANY))
	var trans: Tween.TransitionType = GdssTransition.resolve_trans(_get_parsed_val("transition_func", timing_state, "LINEAR"))
	var ease: Tween.EaseType = GdssTransition.resolve_ease(_get_parsed_val("transition_type", timing_state, "EASE_OUT"))
	var props: Array[GdssProp] = []
	var times: PackedFloat64Array = []
	var animatable: Dictionary = _get_animatable_props()
	for prop_name: String in _transition_candidates(from_state, to_state, false):
		props.append(animatable.get(prop_name))
		times.append(GdssTransition.time_in(time_raw, base_time_raw, prop_name))
	var plan: Array = [longest, trans, ease, props, times, time_raw, base_time_raw]
	var entry: Dictionary = _resolve_entry()
	var cacheable: bool = _shared != null
	for timing_key: String in ["transition_time", "transition_func", "transition_type"]:
		if GdssValue.is_live(GdssCascade.raw_value(entry, timing_state, timing_key)) or GdssValue.is_live(GdssCascade.raw_value(entry, default_state, timing_key)):
			cacheable = false
	if cacheable:
		_shared.transition_plans.set(key, plan)
	return plan


func _start_transition(from_state: String, to_state: String, timing_state: String = "", on_finished: Callable = Callable()) -> float:
	var ts: String = timing_state if not timing_state.is_empty() else to_state
	var resolved_from: String = from_state if not from_state.is_empty() else _default_state()
	var plan: Array = _transition_plan(resolved_from, to_state, ts)
	var transition_time: float = GDSS.scaled_duration(plan.get(0))
	if transition_time <= 0.0 or ref == null or not ref.is_inside_tree():
		_kill_tween()
		if on_finished.is_valid():
			on_finished.call()
		return 0.0
	
	var tweener_count: int = 0
	var needs_apply: bool = false
	var pending_tween: Tween = (Engine.get_main_loop() as SceneTree).create_tween()
	pending_tween.set_parallel(true)
	pending_tween.set_trans(plan.get(1))
	pending_tween.set_ease(plan.get(2))
	
	var props: Array[GdssProp] = plan.get(3)
	var times: PackedFloat64Array = plan.get(4)
	if _transition != null:
		var animatable: Dictionary = _get_animatable_props()
		props = props.duplicate()
		times = times.duplicate()
		for source: Dictionary in [_transition.values, _transition.args]:
			for prop_name: String in source:
				var extra: GdssProp = animatable.get(prop_name)
				if extra != null and not props.has(extra):
					props.append(extra)
					times.append(GdssTransition.time_in(plan.get(5), plan.get(6), prop_name))
	for i: int in props.size():
		var prop: GdssProp = props.get(i)
		var prop_time: float = GDSS.scaled_duration(times.get(i))
		if prop_time <= 0.0:
			continue
		if _tween_method_args(pending_tween, prop, resolved_from, to_state, prop_time) or _tween_value(pending_tween, prop, resolved_from, to_state, prop_time):
			tweener_count += 1
			needs_apply = needs_apply or prop.category != GdssProp.Category.STYLE or prop.name == "padding"
	
	if tweener_count == 0:
		pending_tween.kill()
		_kill_tween()
		if on_finished.is_valid():
			on_finished.call()
		return 0.0
	
	var transition: GdssTransitionState = _ensure_transition()
	if transition.tween != null:
		transition.tween.kill()
	transition.tween = pending_tween
	transition.style_state = GdssTransitionState.UNSET_STATE
	transition.needs_apply = transition.needs_apply or needs_apply
	pending_tween.finished.connect(func() -> void:
		var settled: GdssTransitionState = _transition
		_transition = null
		_style_revision += 1
		if ref != null:
			if settled == null or settled.needs_apply:
				_apply_overrides()
			_safe_redraw()
		if on_finished.is_valid():
			on_finished.call()
	)
	return transition_time


func _tween_method_args(tween: Tween, prop: GdssProp, from_state: String, to_state: String, duration: float) -> bool:
	var from_raw: Variant = _get_raw_parsed_val(prop.name, from_state)
	var to_raw: Variant = _get_raw_parsed_val(prop.name, to_state)
	if not (from_raw is Dictionary and to_raw is Dictionary):
		return false
	var method_name: Variant = (from_raw as Dictionary).get(GdssValue.METHOD_KEY)
	if method_name == null or method_name != (to_raw as Dictionary).get(GdssValue.METHOD_KEY):
		return false
	var method: GdssMethod = GDSS._get_gdss_methods().get(method_name)
	if method == null or method.get_tweenable_args().is_empty():
		return false
	var from_args: Array[Variant] = _resolve_method_args(from_raw as Dictionary)
	if _transition != null and _transition.args.has(prop.name):
		from_args = _transition.args.get(prop.name)
	var to_args: Array[Variant] = _resolve_method_args(to_raw as Dictionary)
	tween.tween_method(_step_method_tween.bind(prop.name, method, from_args, to_args), 0.0, 1.0, duration)
	return true


func _step_method_tween(t: float, prop_name: String, method: GdssMethod, from_args: Array[Variant], to_args: Array[Variant]) -> void:
	var args: Array[Variant] = method.interpolate_args(from_args, to_args, t)
	_set_tweened_args(prop_name, args)
	var result: Variant = method.call_method(args, ref.get_instance_id() if ref != null else -1, "tween:" + prop_name)
	if result != null:
		_set_tweened(prop_name, result)
	_safe_redraw()


func _tween_value(tween: Tween, prop: GdssProp, from_state: String, to_state: String, duration: float) -> bool:
	var fallback: Variant = GdssTransition.tween_fallback(prop)
	var from_value: Variant = _tweened(prop.name, _state_value(prop, from_state, fallback))
	var pair: Array = GdssTransition.tween_pair(prop.type, from_value, _state_value(prop, to_state, fallback), fallback)
	if pair.is_empty():
		return false
	var from: Variant = pair.front()
	var to: Variant = pair.back()
	_set_tweened(prop.name, from)
	if from is Array:
		tween.tween_method(_step_sides_tween.bind(prop.name, from, to), 0.0, 1.0, duration)
	elif from is int:
		tween.tween_method(_step_value_tween.bind(prop, true), float(from), float(to), duration)
	else:
		tween.tween_method(_step_value_tween.bind(prop, false), from, to, duration)
	return true


func _state_value(prop: GdssProp, state: String, fallback: Variant) -> Variant:
	if prop.category == GdssProp.Category.STYLE and _shared != null:
		var entry: Dictionary = _resolve_entry()
		if GdssCascade.raw_value(entry, state, prop.name) == null:
			return fallback
		var shared: Variant = _shared_state_vals(_resolve_gdss_node(), entry, state)
		if shared != null:
			return (shared as Dictionary).get(prop.name, fallback)
	return _get_parsed_val(prop.name, state, fallback)


func _step_value_tween(value: Variant, prop: GdssProp, as_int: bool) -> void:
	if as_int:
		value = int(round(value))
	_set_tweened(prop.name, value)
	if prop.name == "padding":
		_apply_padding(value)
	if prop.category == GdssProp.Category.STYLE:
		_safe_redraw()
	else:
		_apply_single_override(prop, value)


func _step_sides_tween(t: float, prop_name: String, from: Array, to: Array) -> void:
	_set_tweened(prop_name, GdssTransition.lerp_value(from, to, t))
	_safe_redraw()


func _resting_state(node_type: GdssNodeType, node: Node) -> String:
	if not _slot_state.is_empty():
		return _slot_state
	if _events != null and not _events.held.is_empty():
		return _events.held
	if not node_type.is_static and node is CanvasItem:
		var active: String = node_type.resolve_state(node as CanvasItem)
		if not active.is_empty():
			return active
	return node_type.states.get(0) if not node_type.states.is_empty() else "all"


func _on_node_visibility_changed() -> void:
	var events: GdssEventState = _ensure_events()
	if events.self_toggle:
		events.self_toggle = false
		return
	var node: Control = ref as Control
	if node == null:
		return
	var vis: bool = node.is_visible_in_tree()
	if vis == events.last_visible:
		return
	events.last_visible = vis
	if vis:
		_reenter()
	elif node.visible:
		_settle_hidden()
	else:
		_play_hide()


func _play_show() -> void:
	_play_event("on_show()")


func _reenter() -> void:
	if _events != null and _events.exiting:
		_events.exiting = false
		_events.exit_id += 1
	if _events != null and _events.held == EXIT_KEY:
		if not _resolve_entry().has("on_show()"):
			_release_hold(_events.hold_id)
			return
		_drop_hold()
	_play_show()


func _settle_hidden() -> void:
	if _events != null and _events.held == EXIT_KEY:
		_drop_hold()
	elif _transition == null:
		return
	_kill_tween()
	_apply_overrides(true)


func _hold_exit() -> float:
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type == null or ref == null or not _resolve_entry().has(EXIT_KEY):
		return 0.0
	var rest: String = _resting_state(node_type, ref)
	var events: GdssEventState = _ensure_events()
	_disarm_hold()
	events.held = EXIT_KEY
	var seconds: float = _start_transition(rest, EXIT_KEY, EXIT_KEY)
	_apply_overrides(true)
	return seconds


static func _hold_descendant_exits(node: Node) -> float:
	var longest: float = 0.0
	for child: Node in node.get_children():
		if not child is CanvasItem or not (child as CanvasItem).visible:
			continue
		var stylebox: GdssStylebox = GdssNodeBinder.get_primary_stylebox(child as CanvasItem)
		if stylebox != null:
			longest = maxf(longest, stylebox._hold_exit())
		longest = maxf(longest, _hold_descendant_exits(child))
	return longest


static func _reenter_descendants(node: Node) -> void:
	for child: Node in node.get_children():
		if not child is CanvasItem or not (child as CanvasItem).visible:
			continue
		var stylebox: GdssStylebox = GdssNodeBinder.get_primary_stylebox(child as CanvasItem)
		if stylebox != null and stylebox._events != null and stylebox._events.held == EXIT_KEY:
			stylebox._reenter()
		_reenter_descendants(child)


static func hide_container(node: CanvasItem) -> void:
	var seconds: float = _hold_descendant_exits(node) if node.is_inside_tree() and node.visible else 0.0
	if seconds <= 0.0:
		node.visible = false
		return
	_exit_serial += 1
	_container_exits.set(node.get_instance_id(), _exit_serial)
	(Engine.get_main_loop() as SceneTree).create_timer(seconds).timeout.connect(_finish_container_exit.bind(node.get_instance_id(), _exit_serial))


static func show_container(node: CanvasItem) -> void:
	_container_exits.erase(node.get_instance_id())
	node.visible = true
	_reenter_descendants(node)


static func _finish_container_exit(node_id: int, serial: int) -> void:
	if int(_container_exits.get(node_id, 0)) != serial:
		return
	_container_exits.erase(node_id)
	var node: CanvasItem = instance_from_id(node_id) as CanvasItem
	if node != null:
		node.visible = false


func _finish_exit(id: int) -> void:
	if _events == null or not _events.exiting or id != _events.exit_id:
		return
	_events.exiting = false
	var node: Control = ref as Control
	if node == null:
		return
	_set_node_visible(node, false)
	_settle_hidden()


func _set_node_visible(node: CanvasItem, value: bool) -> void:
	if node.visible == value:
		return
	var events: GdssEventState = _ensure_events()
	events.self_toggle = true
	node.visible = value
	events.self_toggle = false


static func _shown_in_tree(node: Node) -> bool:
	var item: Node = node
	while item is CanvasItem:
		if item.is_inside_tree():
			return (item as CanvasItem).is_visible_in_tree()
		if not (item as CanvasItem).visible:
			return false
		item = item.get_parent()
	return true


func _dispatch_signal(...args: Array) -> void:
	var sig: String = args.pop_back()
	var key: String = _match_event(sig, args)
	if not key.is_empty():
		_play_event(key, args.front() if not args.is_empty() else true)


func _match_event(sig: String, args: Array) -> String:
	var prefix: String = sig + "("
	var best: String = ""
	var best_size: int = -1
	for key: Variant in _resolve_entry():
		if not key is String or not (key as String).begins_with(prefix):
			continue
		var patterns: Array = _event_patterns(key)
		if patterns.size() > best_size and GdssValue.args_match(patterns, args):
			best = key
			best_size = patterns.size()
	return best


static func _warn_unreachable(node: Node, key: String, sig: String) -> void:
	var warn_key: String = node.get_class() + "|" + key
	if _warned_patterns.has(warn_key) or _event_patterns(key).size() <= _signal_arg_count(node, sig):
		return
	_warned_patterns.set(warn_key, true)
	push_warning("GDSS: '%s' has more arguments than %s's '%s' signal passes, so it never plays" % [key, node.get_class(), sig])


static func _event_patterns(key: String) -> Array:
	var cached: Variant = _patterns.get(key)
	if cached == null:
		cached = GdssValue.event_patterns(key)
		_patterns.set(key, cached)
	return cached


func _play_event(event_key: String, arg: Variant = true) -> void:
	if ref == null or _resolve_gdss_node() == null:
		return
	var entry: Dictionary = _resolve_entry()
	if not entry.has(event_key):
		return
	var options: Dictionary = GdssValue.event_options(entry, event_key) if _slot_state.is_empty() else GdssValue.NO_OPTIONS
	if options.is_empty():
		_run_event(event_key, options)
		return
	var events: GdssEventState = _ensure_events()
	if options.has("while_true") and not arg:
		if events.delay_event == event_key:
			_cancel_delay(events.delay_id)
		if events.held == event_key:
			_release_hold(events.hold_id)
		return
	if options.has("cooldown"):
		var now: int = Time.get_ticks_msec()
		if now < int(events.ready_at.get(event_key, 0)):
			return
		events.ready_at.set(event_key, now + int(GDSS.scaled_duration(options.get("cooldown")) * 1000.0))
	if options.has("delay"):
		_arm_delay(event_key, options)
		return
	_run_event(event_key, options)


func _run_event(event_key: String, options: Dictionary) -> void:
	if GdssValue.is_hold(options):
		_enter_hold(event_key, options)
		_play_sfx(event_key)
		return
	if _events != null and not _events.held.is_empty() and (_events.hold_next or _events.hold_signal == StringName(GdssValue.event_signal(event_key))):
		_release_hold(_events.hold_id)
	_pulse(event_key, int(options.get("repeat", 1)))
	_play_sfx(event_key)


func _pulse(event_key: String, count: int) -> void:
	var node_type: GdssNodeType = _resolve_gdss_node()
	if ref == null or node_type == null:
		return
	_start_transition(event_key, _resting_state(node_type, ref), event_key, _pulse.bind(event_key, count - 1) if count > 1 else Callable())
	_apply_overrides(false)


func _ensure_events() -> GdssEventState:
	if _events == null:
		_events = GdssEventState.new()
	return _events


func _arm_delay(event_key: String, options: Dictionary) -> void:
	var events: GdssEventState = _events
	_cancel_delay(events.delay_id)
	events.delay_event = event_key
	var id: int = events.delay_id
	(Engine.get_main_loop() as SceneTree).create_timer(GDSS.scaled_duration(options.get("delay"))).timeout.connect(_fire_delayed.bind(id, event_key))
	var sig: StringName = StringName(options.get("until_signal", ""))
	if not sig.is_empty() and ref.has_signal(sig):
		events.delay_signal = sig
		events.delay_cancel = _ignoring_args(_cancel_delay.bind(id), sig)
		ref.connect(sig, events.delay_cancel, CONNECT_ONE_SHOT)


func _fire_delayed(id: int, event_key: String) -> void:
	if _events == null or id != _events.delay_id or ref == null:
		return
	_cancel_delay(id)
	var entry: Dictionary = _resolve_entry()
	if entry.has(event_key):
		_run_event(event_key, GdssValue.event_options(entry, event_key))


func _cancel_delay(id: int) -> void:
	var events: GdssEventState = _events
	if events == null or id != events.delay_id:
		return
	events.delay_id += 1
	events.delay_event = ""
	if not events.delay_signal.is_empty() and ref != null and ref.is_connected(events.delay_signal, events.delay_cancel):
		ref.disconnect(events.delay_signal, events.delay_cancel)
	events.delay_signal = &""
	events.delay_cancel = Callable()


func _enter_hold(event_key: String, options: Dictionary) -> void:
	var from_state: String = _get_state()
	var events: GdssEventState = _ensure_events()
	_disarm_hold()
	events.held = event_key
	events.hold_next = options.has("until_next")
	var id: int = events.hold_id
	if options.has("hold"):
		(Engine.get_main_loop() as SceneTree).create_timer(GDSS.scaled_duration(options.get("hold"))).timeout.connect(_release_hold.bind(id))
	var sig: StringName = StringName(options.get("until_signal", ""))
	if not sig.is_empty():
		if ref.has_signal(sig):
			events.hold_signal = sig
			events.hold_release = _ignoring_args(_release_hold.bind(id), sig)
			ref.connect(sig, events.hold_release, CONNECT_ONE_SHOT)
		else:
			events.hold_next = true
	_start_transition(from_state, event_key, event_key)
	_apply_overrides(true)
	_safe_redraw()


func _release_hold(id: int) -> void:
	if _events == null or id != _events.hold_id or _events.held.is_empty():
		return
	var held: String = _events.held
	_disarm_hold()
	_events.held = ""
	if ref == null:
		return
	_start_transition(held, _base_state(), held)
	_apply_overrides(true)
	_safe_redraw()


func _disarm_hold() -> void:
	var events: GdssEventState = _events
	events.hold_id += 1
	events.hold_next = false
	if not events.hold_signal.is_empty() and ref != null and ref.is_connected(events.hold_signal, events.hold_release):
		ref.disconnect(events.hold_signal, events.hold_release)
	events.hold_signal = &""
	events.hold_release = Callable()


func _drop_hold() -> void:
	if _events == null or _events.held.is_empty():
		return
	_disarm_hold()
	_events.held = ""


func _reset_events() -> void:
	if _events == null:
		return
	_cancel_delay(_events.delay_id)
	_drop_hold()
	_events = null


func _ignoring_args(callable: Callable, sig: StringName) -> Callable:
	var arg_count: int = _signal_arg_count(ref, sig)
	return callable.unbind(arg_count) if arg_count > 0 else callable


func _play_sfx(state_key: String) -> void:
	if not GDSS.sfx_enabled:
		return
	var state_dict: Variant = _resolve_entry().get(state_key)
	if not state_dict is Dictionary or not (state_dict as Dictionary).has("sfx"):
		return
	var stream: Variant = _get_parsed_val("sfx", state_key, null)
	if stream is AudioStream:
		GDSS.play_sfx(stream as AudioStream)


func _sync_event_signals(node: Node) -> void:
	if _events != null and not _events.exiting and _events.held != EXIT_KEY and node.is_connected(&"visibility_changed", _on_node_visibility_changed):
		_events.last_visible = _shown_in_tree(node)
	var entry: Dictionary = _resolve_entry()
	if is_same(entry, _events_synced_for):
		return
	_events_synced_for = entry
	if _events != null and not _events.held.is_empty() and _events.held != EXIT_KEY and not GdssValue.is_hold(GdssValue.event_options(entry, _events.held)):
		_drop_hold()
	var wanted: Dictionary = {}
	for key: Variant in entry:
		var sig: String = GdssValue.event_signal(key) if key is String else ""
		if not sig.is_empty():
			wanted.set(sig, true)
			if not (key as String).ends_with("()") and node.has_signal(sig):
				_warn_unreachable(node, key, sig)
	if _events != null and not _events.callables.is_empty():
		for sig: String in _events.callables.keys():
			if not wanted.has(sig):
				_disconnect_event_signal(node, sig)
	for sig: String in wanted:
		if (_events == null or not _events.callables.has(sig)) and node.has_signal(sig):
			var cb: Callable = _dispatch_signal.bind(sig)
			node.connect(sig, cb)
			_ensure_events().callables.set(sig, cb)
	_sync_visibility_signal(node, entry.has("on_show()") or entry.has("on_hide()"))


func _clear_event_signals(node: Node) -> void:
	_events_synced_for = null
	if _events != null:
		for sig: String in _events.callables.keys():
			_disconnect_event_signal(node, sig)
	_reset_events()
	_sync_visibility_signal(node, false)


func _sync_visibility_signal(node: Node, wanted: bool) -> void:
	if not node is Control or node.is_connected(&"visibility_changed", _on_node_visibility_changed) == wanted:
		return
	if not wanted:
		node.disconnect(&"visibility_changed", _on_node_visibility_changed)
		return
	var events: GdssEventState = _ensure_events()
	events.self_toggle = false
	events.last_visible = _shown_in_tree(node)
	node.connect(&"visibility_changed", _on_node_visibility_changed)


func _disconnect_event_signal(node: Node, sig: String) -> void:
	var cb: Callable = _events.callables.get(sig)
	if node.is_connected(sig, cb):
		node.disconnect(sig, cb)
	_events.callables.erase(sig)


static func _signal_arg_count(node: Node, sig: String) -> int:
	for info: Dictionary in node.get_signal_list():
		if info.get("name") == sig:
			return (info.get("args") as Array).size()
	return 0


func _play_hide() -> void:
	var node: Control = ref as Control
	if node == null:
		return
	if not node.is_inside_tree() or _resolve_gdss_node() == null:
		_set_node_visible(node, false)
		return
	_set_node_visible(node, true)
	var seconds: float = maxf(_hold_exit(), _hold_descendant_exits(node))
	if seconds <= 0.0:
		_set_node_visible(node, false)
		_settle_hidden()
		return
	var events: GdssEventState = _ensure_events()
	events.exiting = true
	events.exit_id += 1
	(Engine.get_main_loop() as SceneTree).create_timer(seconds).timeout.connect(_finish_exit.bind(events.exit_id))


func _request_visible(want_visible: bool) -> void:
	var node: Control = ref as Control
	if node == null:
		return
	var events: GdssEventState = _ensure_events()
	if want_visible:
		_set_node_visible(node, true)
		_reenter_descendants(node)
		events.last_visible = node.is_visible_in_tree()
		if events.last_visible:
			_reenter()
		return
	if not node.visible or events.exiting:
		return
	events.last_visible = false
	_play_hide()


func _absorb_vars(source: Dictionary) -> void:
	var declared: Variant = source.get(GdssValue.VARS_KEY)
	if not declared is Dictionary:
		return
	for key: String in declared as Dictionary:
		_scoped_vars = _writable(_scoped_vars)
		_scoped_vars.set(key, (declared as Dictionary).get(key))


func _entry_styled_props(entry: Dictionary) -> Dictionary:
	if _shared != null:
		return _shared.styled_props()
	if _styled_props_cache == null:
		_styled_props_cache = GdssCascade.styled_props(entry)
	return _styled_props_cache


func _resolve_entry() -> Dictionary:
	if ref == null:
		return {}
	if GdssStylesheet.parsed.is_empty():
		return {}
	var cached: bool = not is_same(_entry_cache, _NONE)
	if cached and not Engine.is_editor_hint():
		return _entry_cache
	var current_classes: PackedStringArray = ref.get_meta(GDSS.CLASSES_META, PackedStringArray()) as PackedStringArray
	var variation: String = String((ref as Control).theme_type_variation) if ref is Control else ""
	var override_meta: Variant = ref.get_meta(GDSS.OVERRIDES_META) if ref.has_meta(GDSS.OVERRIDES_META) else null
	var ancestry: String = _ancestry_key()
	if cached and _entry_inputs == [current_classes, variation, override_meta, ancestry]:
		return _entry_cache
	_styled_props_cache = null
	var selector: String = ref.get_class()
	var override_entry: Dictionary = GdssCascade.build_override_entry(override_meta)
	var descendant_layers: Array[Dictionary] = _collect_descendant_layers()
	var shareable: bool = override_entry.is_empty() and descendant_layers.is_empty()
	var share_key: String = ",".join(current_classes) + "|" + variation
	_shared = GdssSharedEntry.find(selector, share_key) if shareable else null
	if _shared != null:
		_scoped_vars = _shared.scoped_vars
		return _cache_entry(_shared.data, current_classes, variation, override_meta, ancestry)
	var entry: Dictionary = _merge_entry(selector, current_classes, variation, override_entry, descendant_layers)
	if shareable:
		_shared = GdssSharedEntry.new(entry, _scoped_vars)
		GdssSharedEntry.store(selector, share_key, _shared)
	return _cache_entry(entry, current_classes, variation, override_meta, ancestry)


func _entry_inputs_current() -> bool:
	var node: Node = ref
	if node == null or _shared == null or is_same(_entry_cache, _NONE) or node.has_meta(GDSS.OVERRIDES_META):
		return false
	var variation: String = String((node as Control).theme_type_variation) if node is Control else ""
	return _shared.share_key == ",".join(node.get_meta(GDSS.CLASSES_META, PackedStringArray()) as PackedStringArray) + "|" + variation


func _cache_entry(entry: Dictionary, classes: PackedStringArray, variation: String, override_meta: Variant, ancestry: String) -> Dictionary:
	_entry_cache = entry
	_entry_inputs = [classes, variation, override_meta, ancestry] if Engine.is_editor_hint() else _NO_INPUTS
	return entry


func _merge_entry(selector: String, current_classes: PackedStringArray, variation: String, override_entry: Dictionary, descendant_layers: Array[Dictionary]) -> Dictionary:
	var parsed: Dictionary[String, Dictionary] = GdssStylesheet.parsed
	var entry: Dictionary = parsed.get(selector, {})
	var variations: Dictionary = entry.get(GdssValue.VARIATIONS_KEY, {}) if not entry.is_empty() else {}
	var has_variation: bool = not variation.is_empty() and variations.has(variation)
	_scoped_vars = _NONE
	for layer: Dictionary in descendant_layers:
		var inherited: Variant = layer.get("vars")
		if inherited is Dictionary:
			for key: String in inherited as Dictionary:
				_scoped_vars = _writable(_scoped_vars)
				_scoped_vars.set(key, (inherited as Dictionary).get(key))
	_absorb_vars(entry)
	for gdss_class_name: String in current_classes:
		for step: Dictionary in GdssCascade.find_class_path((parsed.get(selector, {}) as Dictionary).get(GdssValue.CLASSES_KEY, {}), gdss_class_name):
			_absorb_vars(step)
	if current_classes.is_empty() and not has_variation and override_entry.is_empty() and descendant_layers.is_empty():
		return entry
	if has_variation:
		entry = GdssCascade.merge_entries(entry, GdssCascade.resolve_override_patches(entry, variations.get(variation)))
	for layer: Dictionary in descendant_layers:
		var body: Dictionary = layer.get("entry")
		if not body.is_empty():
			entry = GdssCascade.merge_entries(entry, GdssCascade.resolve_override_patches(entry, body))
	for gdss_class_name: String in current_classes:
		var path: Array[Dictionary] = GdssCascade.find_class_path((parsed.get(selector, {}) as Dictionary).get(GdssValue.CLASSES_KEY, {}), gdss_class_name)
		for step: Dictionary in path:
			var step_rules: Variant = step.get(GdssValue.DESCENDANTS_KEY)
			if step_rules is Dictionary and not (step_rules as Dictionary).is_empty():
				entry = GdssCascade.merge_entries(entry, {GdssValue.DESCENDANTS_KEY: step_rules})
		var override: Dictionary = path.back() if not path.is_empty() else {}
		if not override.is_empty():
			entry = GdssCascade.merge_entries(entry, GdssCascade.resolve_override_patches(entry, override))
	for layer: Dictionary in descendant_layers:
		var anc: Dictionary = layer.get("anc")
		if not anc.is_empty():
			anc = GdssCascade.resolve_override_patches(entry, anc)
			entry = GdssCascade.merge_entries(entry, anc)
			GdssCascade.propagate_all(entry, anc)
	if not override_entry.is_empty():
		override_entry = GdssCascade.resolve_override_patches(entry, override_entry)
		entry = GdssCascade.merge_entries(entry, override_entry)
		GdssCascade.propagate_all(entry, override_entry)
	GdssValue.layer_event_args(entry)
	return entry


const MAX_ANCESTOR_WALK: int = 32


func _ancestry_key() -> String:
	if not GdssStylesheet.has_descendant_rules or ref == null:
		return ""
	var parts: PackedStringArray = []
	var node: Node = ref.get_parent()
	var depth: int = 0
	while node != null and depth < MAX_ANCESTOR_WALK:
		depth += 1
		parts.append("%s.%s:%s" % [
			node.get_class(),
			String(",").join(node.get_meta(GDSS.CLASSES_META, PackedStringArray()) as PackedStringArray),
			_ancestor_state(node)])
		node = node.get_parent()
	return String("|").join(parts)


func _ancestor_state(node: Node) -> String:
	var stylebox: GdssStylebox = GdssNodeBinder.get_primary_stylebox(node)
	if stylebox == null or stylebox == self:
		return ""
	return stylebox._base_state()


func _collect_descendant_layers() -> Array[Dictionary]:
	var layers: Array[Dictionary] = []
	if not GdssStylesheet.has_descendant_rules or ref == null:
		return layers
	var self_class: String = ref.get_class()
	var by_depth: Array[Array] = []
	var node: Node = ref.get_parent()
	var depth: int = 0
	while node != null and depth < MAX_ANCESTOR_WALK:
		depth += 1
		var container: Dictionary = _ancestor_descendants(node)
		if not container.is_empty():
			var at_depth: Array[Dictionary] = []
			var keys: PackedStringArray = [">>" + self_class]
			if depth == 1:
				keys.append(">" + self_class)
			for key: String in keys:
				var rule: Variant = container.get(key)
				if not rule is Dictionary or (rule as Dictionary).is_empty():
					continue
				at_depth.append({
					"entry": rule as Dictionary,
					"anc": _ancestor_state_overlay(rule as Dictionary, node),
					"vars": _ancestor_scoped_vars(node)})
			if not at_depth.is_empty():
				by_depth.append(at_depth)
		node = node.get_parent()
	by_depth.reverse()
	for group: Array in by_depth:
		for layer: Dictionary in group:
			layers.append(layer)
	return layers


func _ancestor_descendants(node: Node) -> Dictionary:
	var stylebox: GdssStylebox = GdssNodeBinder.get_primary_stylebox(node)
	if stylebox != null and stylebox != self:
		var resolved: Variant = stylebox._resolve_entry().get(GdssValue.DESCENDANTS_KEY)
		return resolved if resolved is Dictionary else {}
	var entry: Dictionary = GdssStylesheet.parsed.get(node.get_class(), {})
	if entry.is_empty():
		return {}
	var container: Variant = entry.get(GdssValue.DESCENDANTS_KEY)
	var result: Dictionary = container as Dictionary if container is Dictionary else {}
	for gdss_class_name: String in node.get_meta(GDSS.CLASSES_META, PackedStringArray()) as PackedStringArray:
		var override: Dictionary = GdssCascade.find_class(entry.get(GdssValue.CLASSES_KEY, {}), gdss_class_name)
		var nested: Variant = override.get(GdssValue.DESCENDANTS_KEY)
		if nested is Dictionary and not (nested as Dictionary).is_empty():
			result = GdssCascade.merge_descendants(result, nested as Dictionary)
	return result


func _ancestor_scoped_vars(node: Node) -> Dictionary:
	var stylebox: GdssStylebox = GdssNodeBinder.get_primary_stylebox(node)
	if stylebox == null or stylebox == self:
		return {}
	stylebox._resolve_entry()
	return stylebox._scoped_vars


func _ancestor_state_overlay(rule: Dictionary, node: Node) -> Dictionary:
	var state: String = _ancestor_state(node)
	if state.is_empty():
		return {}
	var props: Variant = rule.get(GdssValue.ANCESTOR_STATE_PREFIX + state)
	if not props is Dictionary or (props as Dictionary).is_empty():
		return {}
	return {"all": (props as Dictionary).duplicate()}


func _has_ancestor_state_rules() -> bool:
	if _ancestor_states != -1:
		return _ancestor_states == 1
	_ancestor_states = 0
	var container: Variant = _resolve_entry().get(GdssValue.DESCENDANTS_KEY)
	if not container is Dictionary:
		return false
	for key: String in container as Dictionary:
		var rule: Variant = (container as Dictionary).get(key)
		if not rule is Dictionary:
			continue
		for state_key: String in rule as Dictionary:
			if state_key.begins_with(GdssValue.ANCESTOR_STATE_PREFIX):
				_ancestor_states = 1
				return true
	return false


func _notify_descendant_rules() -> void:
	if ref == null or not GdssStylesheet.has_descendant_rules:
		return
	if not _has_ancestor_state_rules():
		return
	_restyle_descendants(ref)


static func _restyle_descendants(node: Node) -> void:
	for child: Node in node.get_children(true):
		var styleboxes: Array[GdssStylebox] = GdssNodeBinder.get_styleboxes(child)
		var outgoing: Array[Dictionary] = []
		for stylebox: GdssStylebox in styleboxes:
			outgoing.append(stylebox._capture_animatable())
		for stylebox: GdssStylebox in styleboxes:
			stylebox._invalidate_entry_cache()
		for i: int in styleboxes.size():
			styleboxes.get(i)._restyle_from_ancestor(outgoing.get(i))
		_restyle_descendants(child)


func _capture_animatable() -> Dictionary:
	var outgoing: Dictionary = {}
	if ref == null or _applying:
		return outgoing
	var state: String = _get_state()
	var animatable: Dictionary = _get_animatable_props()
	for prop_name: String in animatable:
		if _transition != null and _transition.values.has(prop_name):
			continue
		var prop: GdssProp = animatable.get(prop_name)
		var val: Variant = _get_parsed_val(prop_name, state, prop.get_default_value())
		if val != null:
			outgoing.set(prop_name, val)
	return outgoing


func _restyle_from_ancestor(outgoing: Dictionary) -> void:
	if ref == null or _applying:
		return
	var state: String = _get_state()
	for prop_name: String in outgoing:
		if GDSS.scaled_duration(_resolve_time(prop_name, state)) > 0.0:
			_set_tweened(prop_name, outgoing.get(prop_name))
	_start_transition(state, state)
	_apply_overrides(false)
	_safe_redraw()


func _resolve_value(raw: Variant, fallback: Variant, state_key: String = "") -> Variant:
	if raw is Dictionary and (raw as Dictionary).has(GdssValue.COMPOSITE4_KEY):
		var parts: Array = (raw as Dictionary).get(GdssValue.COMPOSITE4_KEY)
		return Vector4i(_resolve_composite_part(parts.get(0)), _resolve_composite_part(parts.get(1)), _resolve_composite_part(parts.get(2)), _resolve_composite_part(parts.get(3)))
	if raw is Dictionary and (raw as Dictionary).has(GdssValue.COMPOSITE2_KEY):
		var parts2: Array = (raw as Dictionary).get(GdssValue.COMPOSITE2_KEY)
		return Vector2(_resolve_composite_part_f(parts2.front()), _resolve_composite_part_f(parts2.back()))
	if raw is Dictionary and (raw as Dictionary).has(GdssValue.COLOR4_KEY):
		var sides: Array = (raw as Dictionary).get(GdssValue.COLOR4_KEY)
		var resolved_sides: Array = []
		for side: Variant in sides:
			resolved_sides.append(_resolve_value(side, fallback, state_key))
		return resolved_sides
	if raw is Dictionary and (raw as Dictionary).has(GdssValue.CALC_KEY):
		return GdssCalc.evaluate((raw as Dictionary).get(GdssValue.CALC_KEY), _calc_ref_value)
	raw = _resolve_sentinel(raw, fallback)
	if raw is Dictionary:
		var d: Dictionary = raw as Dictionary
		if d.has(GdssValue.METHOD_KEY):
			return _call_method(d, fallback, state_key)
	if raw is String:
		var s: String = raw as String
		if not s.is_empty() and s.unicode_at(0) == 35:
			if Color.html_is_valid(s):
				return Color.html(s)
			return raw
		if not s.begins_with(GdssValue.REF_PREFIX):
			var named: Color = GdssColors.named(s, GdssColors.MISSING)
			if named != GdssColors.MISSING:
				return named
	return raw


func _refresh_font_transform(control: Variant, node_type: GdssNodeType) -> void:
	if control == null or node_type == null or node_type.fonts.is_empty():
		return
	var entry: Dictionary = _resolve_entry()
	var styled: Dictionary = _entry_styled_props(entry)
	if not _font_xform and not styled.has("char_skew") and not styled.has("char_embolden"):
		return
	var state: String = _get_state()
	var skew: Variant = _tweened("char_skew", _get_val_cached("char_skew", entry, state, Vector2.ZERO))
	var embolden: Variant = _tweened("char_embolden", _get_val_cached("char_embolden", entry, state, 0.0))
	_font_xform = GdssThemeApplier.apply_font_transform(control, node_type,
		skew if skew is Vector2 else Vector2.ZERO,
		float(embolden) if embolden is int or embolden is float else 0.0, _open_bulk)


func _apply_padding(padding: Vector4) -> void:
	if padding == Vector4(content_margin_left, content_margin_right, content_margin_top, content_margin_bottom):
		return
	set_content_margin(SIDE_LEFT, padding.x)
	set_content_margin(SIDE_RIGHT, padding.y)
	set_content_margin(SIDE_TOP, padding.z)
	set_content_margin(SIDE_BOTTOM, padding.w)


func _calc_ref_value(token: String) -> float:
	var t: String = token
	if t.begins_with("$"):
		t = GdssValue.GLOBAL_REF + t.substr(1)
	var resolved: Variant = _resolve_sentinel(t, null)
	if resolved == null and token.begins_with("$"):
		resolved = _resolve_sentinel(GdssValue.INSTANCE_REF + token.substr(1), null)
		if resolved == null:
			resolved = _resolve_sentinel(GdssValue.LOCAL_REF + token.substr(1), null)
	if resolved is int or resolved is float:
		return float(resolved)
	if resolved is String and (resolved as String).is_valid_float():
		return float(resolved)
	return 0.0


func _resolve_composite_part(part: String) -> int:
	if part.is_valid_int():
		return int(part)
	var resolved: Variant = _resolve_sentinel(part, 0)
	if resolved is int or resolved is float:
		return int(resolved)
	if resolved is String and (resolved as String).is_valid_int():
		return int(resolved)
	return 0


func _resolve_composite_part_f(part: String) -> float:
	if part.is_valid_float():
		return float(part)
	var resolved: Variant = _resolve_sentinel(part, 0.0)
	if resolved is int or resolved is float:
		return float(resolved)
	if resolved is String and (resolved as String).is_valid_float():
		return float(resolved)
	return 0.0


static func _arg_plan(method_name: String, raw_args: Array) -> Array:
	var key: Array = [method_name, raw_args]
	var cached: Variant = _arg_plans.get(key)
	if cached != null:
		return cached
	var method: GdssMethod = GDSS._get_gdss_methods().get(method_name)
	var steps: Array = []
	var literal: Array[Variant] = []
	var dynamic: bool = false
	for arg_index: int in raw_args.size():
		var raw: Variant = raw_args.get(arg_index)
		var param: GdssMethod.Param = method.parameters.get(arg_index) if method != null and arg_index < method.parameters.size() else null
		var step: Array = [ArgKind.LITERAL, null]
		if raw is Dictionary:
			step = [ArgKind.VALUE, raw]
		else:
			var stripped: String = (raw as String).strip_edges()
			if stripped == "pass":
				step = [ArgKind.LITERAL, param.default_value if param != null else null]
			elif stripped.begins_with(GdssValue.GLOBAL_REF):
				step = [ArgKind.GLOBAL, stripped.substr(GdssValue.GLOBAL_REF.length())]
			elif stripped.begins_with(GdssValue.INSTANCE_REF):
				step = [ArgKind.INSTANCE, stripped.substr(GdssValue.INSTANCE_REF.length())]
			elif stripped.begins_with(GdssValue.LOCAL_REF):
				step = [ArgKind.LOCAL, stripped]
			elif stripped.begins_with("$"):
				step = [ArgKind.DOLLAR, stripped.substr(1)]
			else:
				var unquoted: String = stripped.trim_prefix("\"").trim_suffix("\"").trim_prefix("'").trim_suffix("'")
				var resolved_arg: Variant = method._resolve_arg(unquoted) if method != null else unquoted
				if resolved_arg is String and param != null and param.type == GdssMethod.ParamType.COLOR:
					var named: Color = GdssColors.named(resolved_arg as String, GdssColors.MISSING)
					if named != GdssColors.MISSING:
						resolved_arg = named
				step = [ArgKind.LITERAL, resolved_arg]
		dynamic = dynamic or step.get(0) != ArgKind.LITERAL
		steps.append(step)
		literal.append(step.get(1))
	var plan: Array = [steps, null if dynamic else literal]
	if _arg_plans.size() >= 4096:
		_arg_plans.clear()
	_arg_plans.set(key, plan)
	return plan


func _resolve_method_args(descriptor: Dictionary, state_key: String = "") -> Array[Variant]:
	var plan: Array = _arg_plan(descriptor.get(GdssValue.METHOD_KEY), descriptor.get("args", []))
	if plan.get(1) != null:
		return plan.get(1)
	var resolved: Array[Variant] = []
	for step: Array in plan.get(0):
		var payload: Variant = step.get(1)
		match int(step.get(0)):
			ArgKind.LITERAL:
				resolved.append(payload)
			ArgKind.VALUE:
				resolved.append(_resolve_value(payload, null, state_key))
			ArgKind.GLOBAL:
				resolved.append(GdssStylesheet.globals.get(payload, null))
			ArgKind.INSTANCE:
				if ref != null and GdssStylesheet._instance_vars.has(ref.get_instance_id()):
					resolved.append(GdssStylesheet._instance_vars.get(ref.get_instance_id()).get(payload, null))
				else:
					resolved.append(GdssStylesheet._instance_defaults.get(payload, null))
			ArgKind.LOCAL:
				resolved.append(_resolve_sentinel(payload, null))
			ArgKind.DOLLAR:
				if GdssStylesheet.globals.has(payload):
					resolved.append(GdssStylesheet.globals.get(payload))
				elif ref != null and GdssStylesheet._instance_vars.has(ref.get_instance_id()):
					resolved.append(GdssStylesheet._instance_vars.get(ref.get_instance_id()).get(payload, null))
				else:
					resolved.append(GdssStylesheet._instance_defaults.get(payload, null))
	return resolved


func _call_method(descriptor: Dictionary, fallback: Variant, state_key: String = "") -> Variant:
	var name: String = descriptor.get(GdssValue.METHOD_KEY)
	var method: GdssMethod = GDSS._get_gdss_methods().get(name)
	if method == null:
		return fallback
	var resolved_args: Array[Variant] = _resolve_method_args(descriptor, state_key)
	var node_id: int = ref.get_instance_id() if ref != null else -1
	if method.returns_texture:
		var result: Variant = method.call_method(resolved_args, node_id, state_key)
		return result if result != null else fallback
	return method.call_method(resolved_args, node_id, state_key)


func _get_parsed_val(key: String, state: String, fallback: Variant) -> Variant:
	var entry: Dictionary = _resolve_entry()
	if entry.is_empty():
		return fallback
	var raw: Variant = null
	if entry.has(state) and (entry.get(state) as Dictionary).has(key):
		raw = entry.get(state).get(key)
	elif entry.has("all") and (entry.get("all") as Dictionary).has(key):
		raw = entry.get("all").get(key)
	else:
		return fallback
	return GdssValue.splat_shorthand(key, _resolve_value(raw, fallback, state))


func _get_state() -> String:
	if _events != null and not _events.held.is_empty() and _slot_state.is_empty() and ref != null:
		return _events.held
	return _base_state()


func _base_state() -> String:
	if not _slot_state.is_empty():
		return _slot_state
	if ref == null:
		return "all"
	if not current_state.is_empty():
		return current_state
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type and not node_type.states.is_empty():
		return node_type.states.get(0)
	return "all"


func _resolve_sentinel(raw: Variant, fallback: Variant) -> Variant:
	if not raw is String:
		return raw
	var s: String = raw as String
	if not s.begins_with(GdssValue.REF_PREFIX):
		return raw
	if s.begins_with(GdssValue.GLOBAL_REF):
		var name: String = s.substr(GdssValue.GLOBAL_REF.length())
		if GdssStylesheet.globals.has(name):
			return GdssStylesheet.globals.get(name)
		if GdssStylesheet._global_defaults.has(name):
			return GdssStylesheet._global_defaults.get(name)
		return fallback
	if s.begins_with(GdssValue.INSTANCE_REF):
		var name: String = s.substr(GdssValue.INSTANCE_REF.length())
		if ref != null:
			var id: int = ref.get_instance_id()
			if GdssStylesheet._instance_vars.has(id) and GdssStylesheet._instance_vars.get(id).has(name):
				return GdssStylesheet._instance_vars.get(id).get(name)
		if GdssStylesheet._instance_defaults.has(name):
			return GdssStylesheet._instance_defaults.get(name)
		return fallback
	if s.begins_with(GdssValue.LOCAL_REF):
		var name: String = s.substr(GdssValue.LOCAL_REF.length())
		if _scoped_vars.has(name):
			return _resolve_sentinel(_scoped_vars.get(name), fallback)
		if GdssStylesheet._local_vars.has(name):
			return GdssStylesheet._local_vars.get(name)
		return fallback
	if s.begins_with(GdssValue.LOCAL_METHOD_REF):
		var name: String = s.substr(GdssValue.LOCAL_METHOD_REF.length())
		if GdssStylesheet._local_vars.has(name):
			return GdssStylesheet._local_vars.get(name)
		return fallback
	return raw


func _get_val(key: String, fallback: Variant = null) -> Variant:
	if ref == null:
		return fallback
	if _transition != null and _transition.values.has(key):
		return _transition.values.get(key)
	return _get_val_cached(key, _resolve_entry(), _get_state(), fallback)


func _get_val_cached(key: String, entry: Dictionary, state: String, fallback: Variant) -> Variant:
	if _transition != null and _transition.values.has(key):
		return _transition.values.get(key)
	if entry.is_empty():
		return fallback
	var raw: Variant = null
	var sd: Variant = entry.get(state)
	if sd is Dictionary:
		raw = (sd as Dictionary).get(key)
	if raw == null:
		var ad: Variant = entry.get("all")
		if ad is Dictionary:
			raw = (ad as Dictionary).get(key)
		if raw == null:
			return fallback
	return GdssValue.splat_shorthand(key, _resolve_value(raw, fallback, state))


func _get_raw_parsed_val(key: String, state: String) -> Variant:
	var entry: Dictionary = _resolve_entry()
	if entry.is_empty():
		return null
	var raw: Variant = null
	if entry.has(state) and entry.get(state).has(key):
		raw = entry.get(state).get(key)
	elif entry.has("all") and entry.get("all").has(key):
		raw = entry.get("all").get(key)
	else:
		return null
	raw = _resolve_sentinel(raw, null)
	if raw is String and (raw as String).begins_with(GdssValue.LOCAL_METHOD_REF):
		var local_key: String = (raw as String).substr(GdssValue.LOCAL_METHOD_REF.length())
		return GdssStylesheet._local_vars.get(local_key, null)
	return raw


func _build_style_vals(node_type: GdssNodeType, entry: Dictionary, state: String) -> Dictionary:
	if _transition != null and not _transition.values.is_empty():
		_style_revision += 1
		var transition: GdssTransitionState = _transition
		if transition.style_state != state:
			transition.style_state = state
			_transition = null
			transition.style_values = _base_style_vals(node_type, entry, state).duplicate()
			transition.style_live = _style_dynamic
			transition.live_generation = GDSS._globals_generation
			_transition = transition
		if transition.live_generation != GDSS._globals_generation:
			transition.live_generation = GDSS._globals_generation
			for prop: GdssProp in transition.style_live:
				var dv: Variant = _get_val_cached(prop.name, entry, state, prop.get_default_value())
				transition.style_values.set(prop.name, dv if dv != null else prop.get_default_value())
		for key: String in transition.values:
			if transition.style_values.has(key):
				transition.style_values.set(key, transition.values.get(key))
		return transition.style_values
	return _base_style_vals(node_type, entry, state)


func _base_style_vals(node_type: GdssNodeType, entry: Dictionary, state: String) -> Dictionary:
	if _shared != null:
		if not _shared.style_static.has(state):
			_share_style_vals(node_type, entry, state)
		if _can_share(state):
			return _adopt_shared_vals(entry, state)
	if _style_vals_state != state or _style_vals_cache.is_read_only():
		_style_vals_state = state
		_style_revision += 1
		if _shared == null:
			_style_vals_cache = {}
			_style_dynamic = []
			for prop: GdssProp in node_type.get_style_props():
				var rv: Variant = _get_val_cached(prop.name, entry, state, prop.get_default_value())
				_style_vals_cache.set(prop.name, rv if rv != null else prop.get_default_value())
				if GdssValue.is_live(GdssCascade.raw_value(entry, state, prop.name)):
					_style_dynamic.append(prop)
			return _style_vals_cache
		_style_dynamic = _shared.style_live.get(state)
		_style_vals_cache = _shared.style_static.get(state).duplicate()
		for prop: GdssProp in _shared.style_per_node.get(state):
			var nv: Variant = _get_val_cached(prop.name, entry, state, prop.get_default_value())
			_style_vals_cache.set(prop.name, nv if nv != null else prop.get_default_value())
	for prop: GdssProp in _style_dynamic:
		var dv: Variant = _live_value(prop, entry, state)
		if dv == null:
			dv = prop.get_default_value()
		var previous: Variant = _style_vals_cache.get(prop.name)
		if typeof(previous) != typeof(dv) or previous != dv or dv is Object:
			_style_vals_cache.set(prop.name, dv)
			_style_revision += 1
	return _style_vals_cache


func _shared_state_vals(node_type: GdssNodeType, entry: Dictionary, state: String) -> Variant:
	if _shared == null or ref == null or node_type == null:
		return null
	var in_flight: GdssTransitionState = _transition
	_transition = null
	if not _shared.style_static.has(state):
		_share_style_vals(node_type, entry, state)
	var values: Variant = null
	if _can_share(state):
		values = _full_shared_vals(entry, state)
	_transition = in_flight
	return values


func _can_share(state: String) -> bool:
	return _shared.fully_shared.get(state) or (_shared.default_shared.get(state) and not GdssStylesheet._instance_vars.has(ref.get_instance_id()))


func _full_shared_vals(entry: Dictionary, state: String) -> Dictionary:
	var live: Array = _shared.style_live.get(state)
	if live.is_empty():
		return _shared.style_static.get(state)
	var values: Variant = _shared.full_values(state, GDSS._globals_generation)
	if values == null:
		var built: Dictionary = (_shared.style_static.get(state) as Dictionary).duplicate()
		for prop: GdssProp in live:
			var value: Variant = _live_value(prop, entry, state)
			built.set(prop.name, value if value != null else prop.get_default_value())
		values = _shared.store_full_values(state, GDSS._globals_generation, built)
	return values


func _adopt_shared_vals(entry: Dictionary, state: String) -> Dictionary:
	var live: Array = _shared.style_live.get(state)
	var values: Dictionary = _full_shared_vals(entry, state)
	if not is_same(values, _style_vals_cache):
		_style_vals_cache = values
		_style_revision += 1
	_style_vals_state = state
	_style_dynamic = live
	return _style_vals_cache


func _share_style_vals(node_type: GdssNodeType, entry: Dictionary, state: String) -> void:
	var static_vals: Dictionary = {}
	var live: Array[GdssProp] = []
	var per_node: Array[GdssProp] = []
	var all_shareable: bool = true
	for prop: GdssProp in node_type.get_style_props():
		var raw: Variant = GdssCascade.raw_value(entry, state, prop.name)
		if GdssValue.is_live(raw):
			live.append(prop)
			if GdssValue.is_shareable_live(raw):
				_shared.mark_global_only(state, prop.name)
			else:
				all_shareable = false
			continue
		if GdssValue.is_node_specific(raw):
			per_node.append(prop)
			continue
		var rv: Variant = _get_val_cached(prop.name, entry, state, prop.get_default_value())
		static_vals.set(prop.name, rv if rv != null else prop.get_default_value())
	static_vals.make_read_only()
	_shared.fully_shared.set(state, all_shareable and per_node.is_empty())
	_shared.default_shared.set(state, per_node.is_empty())
	_shared.style_static.set(state, static_vals)
	_shared.style_live.set(state, live)
	_shared.style_per_node.set(state, per_node)


func _live_value(prop: GdssProp, entry: Dictionary, state: String) -> Variant:
	if (_transition != null and _transition.values.has(prop.name)) or _shared == null or not _shared.is_global_only(state, prop.name):
		return _get_val_cached(prop.name, entry, state, prop.get_default_value())
	var shared_values: Dictionary = _shared.global_values(state, GDSS._globals_generation)
	if shared_values.has(prop.name):
		return shared_values.get(prop.name)
	var value: Variant = _get_val_cached(prop.name, entry, state, prop.get_default_value())
	shared_values.set(prop.name, value)
	return value


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	if ref == null:
		return
	var node_type: GdssNodeType = _resolve_gdss_node()
	if node_type == null:
		return
	if _first_drawn_frame == -1:
		_first_drawn_frame = Engine.get_process_frames()
	if not node_type.is_static and not Engine.is_editor_hint():
		_sync_state_in_draw(node_type)
	var entry: Dictionary = _resolve_entry()
	var state: String = _get_state()
	var vals: Dictionary = _build_style_vals(node_type, entry, state)
	var expand: Vector4 = Vector4(vals.get("expand", Vector4i.ZERO))
	rect = rect.grow_individual(expand.x, expand.z, expand.y, expand.w)
	if not rect.has_area():
		return
	if GDSS.gpu_panels_enabled():
		_drawn_in_pass = true
		_gpu_set_visible(true)
		if not _gpu_is_current(to_canvas_item, rect, _style_revision):
			_gpu_draw(to_canvas_item, rect, vals, ref, _fade_seconds, _style_revision, _transition != null and not _transition.values.is_empty())
		return
	_free_gpu_ci()
	GdssCpuRenderer.draw(to_canvas_item, rect, vals)


func _fade_seconds() -> float:
	return GDSS.scaled_duration(_resolve_time("bg_texture", _get_state()))


func _end_draw_pass() -> void:
	if not _drawn_in_pass:
		_gpu_set_visible(false)
	_drawn_in_pass = false
