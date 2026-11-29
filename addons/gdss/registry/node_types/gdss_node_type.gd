@tool
@abstract class_name GdssNodeType
extends Resource

@export var enabled_components: Dictionary[String, bool]
@export var unique_properties: Array[GdssProp]
@export var base_type: StringName
@export var style_name: StringName
@export var is_static: bool = false

var states: PackedStringArray:
	get:
		_ensure_theme()
		return _states
	set(_v):
		pass
var icons: PackedStringArray:
	get:
		_ensure_theme()
		return _icons
	set(_v):
		pass
var font_sizes: PackedStringArray:
	get:
		_ensure_theme()
		return _font_sizes
	set(_v):
		pass
var fonts: PackedStringArray:
	get:
		_ensure_theme()
		return _fonts
	set(_v):
		pass
var constants: PackedStringArray:
	get:
		_ensure_theme()
		return _constants
	set(_v):
		pass
var colors: PackedStringArray:
	get:
		_ensure_theme()
		return _colors
	set(_v):
		pass
var theme_defaults: Dictionary[String, Variant]:
	get:
		_ensure_theme()
		return _theme_defaults
	set(_v):
		pass

var _states: PackedStringArray
var _icons: PackedStringArray
var _font_sizes: PackedStringArray
var _fonts: PackedStringArray
var _constants: PackedStringArray
var _colors: PackedStringArray
var _theme_defaults: Dictionary[String, Variant]
var _theme_dirty: bool = true

var _props_cache: Array[GdssProp] = []
var _props_dirty: bool = true

var _style_props_cache: Array[GdssProp] = []
var _style_props_dirty: bool = true

var _props_by_name_cache: Dictionary[String, GdssProp] = {}
var _props_by_name_dirty: bool = true

var _animatable_cache: Dictionary[String, GdssProp] = {}
var _animatable_source: Array[GdssProp] = []
var _color_targets: Dictionary[String, PackedStringArray] = {}

const _NON_STORED: PackedStringArray = [
	"states", "icons", "font_sizes", "fonts", "constants", "colors", "theme_defaults",
	"_states", "_icons", "_font_sizes", "_fonts", "_constants", "_colors", "_theme_defaults",
	"_theme_dirty", "_props_cache", "_props_dirty", "_style_props_cache", "_style_props_dirty",
	"_props_by_name_cache", "_props_by_name_dirty", "_color_targets",
]


func _validate_property(property: Dictionary) -> void:
	if _NON_STORED.has(property.get("name")):
		property.set("usage", property.get("usage", 0) & ~PROPERTY_USAGE_STORAGE)


@abstract func get_events() -> PackedStringArray
@abstract func get_active_state(canvas_item: CanvasItem) -> String


func resolve_state(canvas_item: CanvasItem) -> String:
	var custom: String = str(canvas_item.get_meta(GDSS.STATE_META, ""))
	return ":" + custom if not custom.is_empty() else get_active_state(canvas_item)


func get_extra_states() -> PackedStringArray:
	return []


func get_only_states() -> PackedStringArray:
	return []


func _ensure_theme() -> void:
	if not _theme_dirty:
		return
	var theme: Theme = ThemeDB.get_default_theme()
	var type: StringName = base_type
	var only: PackedStringArray = get_only_states()
	if not only.is_empty():
		_states = only.duplicate()
	else:
		_states = theme.get_stylebox_list(type)
		for extra: String in get_extra_states():
			if not _states.has(extra):
				_states.append(extra)
	_icons = theme.get_icon_list(type)
	_font_sizes = theme.get_font_size_list(type)
	_fonts = theme.get_font_list(type)
	_constants = theme.get_constant_list(type)
	_colors = theme.get_color_list(type)
	_theme_defaults.clear()
	for item_name: String in _constants:
		_theme_defaults.set(item_name, theme.get_constant(item_name, type))
	for item_name: String in _colors:
		_theme_defaults.set(item_name, theme.get_color(item_name, type))
	for item_name: String in _font_sizes:
		_theme_defaults.set(item_name, theme.get_font_size(item_name, type))
	for item_name: String in _icons:
		_theme_defaults.set(item_name, theme.get_icon(item_name, type))
	for item_name: String in _fonts:
		_theme_defaults.set(item_name, theme.get_font(item_name, type))
	_theme_dirty = false


func invalidate_theme_cache() -> void:
	_theme_dirty = true
	_color_targets.clear()


func invalidate_props_cache() -> void:
	_color_targets.clear()
	_props_dirty = true
	_props_cache.clear()
	_style_props_dirty = true
	_style_props_cache.clear()
	_props_by_name_dirty = true
	_props_by_name_cache.clear()


func get_props_by_name() -> Dictionary[String, GdssProp]:
	if not _props_by_name_dirty:
		return _props_by_name_cache
	_props_by_name_cache.clear()
	for prop: GdssProp in get_enabled_props():
		_props_by_name_cache.set(prop.name, prop)
	_props_by_name_dirty = false
	return _props_by_name_cache


func color_targets(prop: GdssProp) -> PackedStringArray:
	var targets: Variant = _color_targets.get(prop.name)
	if targets != null:
		return targets
	var keys: PackedStringArray = []
	if prop.category_subproperties.is_empty():
		keys.append(prop.name)
	else:
		for key: String in [prop.name] + Array(prop.category_subproperties):
			if colors.has(key):
				keys.append(key)
	_color_targets.set(prop.name, keys)
	return keys


func get_default_events() -> PackedStringArray:
	return []


func bind_canvas_item(canvas_item: Node) -> void:
	if canvas_item is CanvasItem and _has_slots() and not canvas_item.is_connected(&"draw", _end_slot_pass):
		canvas_item.connect(&"draw", _end_slot_pass, CONNECT_APPEND_SOURCE_OBJECT)
	if _syncs_on_draw():
		if not canvas_item.is_connected(&"draw", _sync_state_on_draw):
			canvas_item.connect(&"draw", _sync_state_on_draw, CONNECT_APPEND_SOURCE_OBJECT)
		return
	for event: String in _state_events():
		if not canvas_item.is_connected(event, _update_state):
			canvas_item.connect(event, _update_state, CONNECT_APPEND_SOURCE_OBJECT)


func unbind_canvas_item(canvas_item: Node) -> void:
	if canvas_item is CanvasItem and canvas_item.is_connected(&"draw", _end_slot_pass):
		canvas_item.disconnect(&"draw", _end_slot_pass)
	if canvas_item.is_connected(&"draw", _sync_state_on_draw):
		canvas_item.disconnect(&"draw", _sync_state_on_draw)
	for event: String in _state_events():
		if canvas_item.has_signal(event) and canvas_item.is_connected(event, _update_state):
			canvas_item.disconnect(event, _update_state)


func _state_events() -> PackedStringArray:
	var events: PackedStringArray = get_events()
	events.append_array(get_default_events())
	return events


func _syncs_on_draw() -> bool:
	return not is_static and not Engine.is_editor_hint() and not get_events().is_empty()


func _has_slots() -> bool:
	return is_static and states.size() > 1


func _end_slot_pass(canvas_item: Node) -> void:
	for stylebox: GdssStylebox in GdssNodeBinder.get_slots(canvas_item).values():
		stylebox._end_draw_pass()


func _sync_state_on_draw(canvas_item: Node) -> void:
	var stylebox: GdssStylebox = GdssNodeBinder.get_stylebox(canvas_item)
	if stylebox == null:
		return
	if stylebox._drawn_in_pass:
		stylebox._drawn_in_pass = false
		return
	stylebox.queue_state_sync(self)


const _TRANSFORM_PROP_NAMES: PackedStringArray = [
	"transform_enabled", "transform_position", "transform_position_ratio",
	"transform_scale", "transform_rotation", "transform_pivot",
	"transform_pivot_ratio", "transform_visual_only",
]
static var _transform_props: Array[GdssProp] = []


static func _get_transform_props(property_list: Dictionary[String, GdssProp]) -> Array[GdssProp]:
	if not _transform_props.is_empty():
		return _transform_props
	for prop_name: String in _TRANSFORM_PROP_NAMES:
		var prop: GdssProp = property_list.get(prop_name)
		if prop != null:
			_transform_props.append(prop)
	return _transform_props


static var _visual_props: Array[GdssProp] = []


static func _get_visual_props() -> Array[GdssProp]:
	if not _visual_props.is_empty():
		return _visual_props
	_visual_props = [
		GdssProp.create("modulate", GDSS.Type.COLOR, Color.WHITE, GdssProp.Category.NODE_PROPERTY),
		GdssProp.create("self_modulate", GDSS.Type.COLOR, Color.WHITE, GdssProp.Category.NODE_PROPERTY),
		GdssProp.create("opacity", GDSS.Type.FLOAT, 1.0, GdssProp.Category.NODE_PROPERTY),
	]
	return _visual_props


func get_enabled_props() -> Array[GdssProp]:
	if not _props_dirty:
		return _props_cache
	_ensure_theme()
	var td: Dictionary[String, Variant] = _theme_defaults
	var props: Array[GdssProp] = []
	var registry: GdssRegistry = GDSS.get_registry()
	var overrides: Dictionary[String, GdssProp] = registry.property_list
	for component_name: String in enabled_components:
		if not enabled_components.get(component_name):
			continue
		var component: GdssComponent = registry.component_list.get(component_name)
		if component != null:
			props.append_array(component.properties)
	props.append_array(unique_properties)
	if base_type == &"Control" or ClassDB.is_parent_class(base_type, &"Control"):
		props.append_array(_get_transform_props(overrides))
		props.append_array(_get_visual_props())
	for item_name: String in _constants:
		if overrides.has(item_name):
			props.append(overrides.get(item_name))
		elif registry.boolean_overrides.has(item_name):
			props.append(GdssProp.create(item_name, GDSS.Type.BOOLEAN, registry.boolean_overrides.get(item_name), GdssProp.Category.CONST))
		else:
			props.append(GdssProp.create(item_name, GDSS.Type.INT, td.get(item_name, 0), GdssProp.Category.CONST))
	for item_name: String in _font_sizes:
		if overrides.has(item_name):
			props.append(overrides.get(item_name))
		else:
			props.append(GdssProp.create(item_name, GDSS.Type.INT, td.get(item_name, 0), GdssProp.Category.FONT_SIZE))
	for item_name: String in _fonts:
		if overrides.has(item_name):
			props.append(overrides.get(item_name))
		else:
			props.append(GdssProp.create(item_name, GDSS.Type.FONT, td.get(item_name, null), GdssProp.Category.FONT))
	for item_name: String in _icons:
		if overrides.has(item_name):
			props.append(overrides.get(item_name))
		else:
			props.append(GdssProp.create(item_name, GDSS.Type.ICON, td.get(item_name, null), GdssProp.Category.ICON))
	var grouped_colors: Dictionary = {}
	var subprop_overrides: Array[GdssProp] = []
	for override_prop: GdssProp in overrides.values():
		if override_prop.category_subproperties.is_empty():
			continue
		var any_match: bool = false
		for subprop_name: String in override_prop.category_subproperties:
			grouped_colors.set(subprop_name, true)
			if _colors.has(subprop_name):
				any_match = true
		if any_match:
			subprop_overrides.append(override_prop)
	props.append_array(subprop_overrides)
	var sub_color_props: Array[GdssProp] = []
	for item_name: String in _colors:
		if overrides.has(item_name):
			props.append(overrides.get(item_name))
		elif grouped_colors.has(item_name):
			sub_color_props.append(GdssProp.create(item_name, GDSS.Type.COLOR, td.get(item_name, Color.TRANSPARENT), GdssProp.Category.COLOR))
		else:
			props.append(GdssProp.create(item_name, GDSS.Type.COLOR, td.get(item_name, Color.TRANSPARENT), GdssProp.Category.COLOR))
	props.append_array(sub_color_props)
	_props_cache = props
	_props_dirty = false
	return _props_cache


func get_animatable_props() -> Dictionary[String, GdssProp]:
	var props: Array[GdssProp] = get_enabled_props()
	if is_same(props, _animatable_source):
		return _animatable_cache
	_animatable_source = props
	_animatable_cache = {}
	for prop: GdssProp in props:
		match prop.type:
			GDSS.Type.CLIP_PATH, GDSS.Type.COLOR, GDSS.Type.COMPOSITE4, GDSS.Type.FLOAT, GDSS.Type.INT, GDSS.Type.VECTOR2:
				if not prop.name.begins_with("transition_"):
					_animatable_cache.set(prop.name, prop)
	return _animatable_cache


func get_style_props() -> Array[GdssProp]:
	if not _style_props_dirty:
		return _style_props_cache
	_style_props_cache.clear()
	for prop: GdssProp in get_enabled_props():
		if prop.category == GdssProp.Category.STYLE:
			_style_props_cache.append(prop)
	_style_props_dirty = false
	return _style_props_cache


func _update_state(...a: Array) -> void:
	update_state(a.get(a.size() - 1))


func update_state(canvas_item: Node) -> void:
	if not canvas_item:
		return
	if is_static:
		var slots: Dictionary = GdssNodeBinder.get_slots(canvas_item)
		var applied: bool = false
		for state: String in slots:
			var stylebox: GdssStylebox = slots.get(state)
			if stylebox != null:
				stylebox._apply_overrides(false)
				stylebox.emit_changed()
				applied = true
		if applied and canvas_item is CanvasItem:
			(canvas_item as CanvasItem).queue_redraw()
		return
	if not canvas_item is CanvasItem:
		return
	var stylebox: GdssStylebox = GdssNodeBinder.get_stylebox(canvas_item)
	if stylebox != null:
		stylebox.current_state = resolve_state(canvas_item as CanvasItem)
