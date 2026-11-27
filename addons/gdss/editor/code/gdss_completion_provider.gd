@tool
class_name GdssCompletionProvider
extends Node

@export var editor: CodeEdit
@export_group("Icons")

var gdss_editor: GdssEditor

var _nodes: Array[String] = []
var _properties: Dictionary = {}
var _states: Dictionary = {}
var _property_meta: Dictionary = {}
var _user_variables: Array[String] = []
var _resource_variables: Array[String] = []
var _variable_lines: Dictionary = {}
var _methods: Array[GdssMethod] = []
var _events: Dictionary = {}
var _user_events: Dictionary = {}
var _user_events_scene: int = 0
var _last_hover_word: String = ""

var _completion_color: Color
var _hint_panel: PanelContainer
var _hint_label: Label

static var _re_global: RegEx = RegEx.create_from_string(r"@global\s+var\s+(\w+)\s*[:=]")
static var _re_instance: RegEx = RegEx.create_from_string(r"@instance\s+var\s+(\w+)\s*[:=]")
static var _re_local: RegEx = RegEx.create_from_string(r"^var\s+(\w+)\s*[:=]")
static var _re_resources: RegEx = RegEx.create_from_string(r"^@resources\b")
static var _re_config: RegEx = RegEx.create_from_string(r"^@config\b")
static var _re_entry: RegEx = RegEx.create_from_string(r"^(\w+)\s*[:=]")
static var _re_node_open: RegEx = RegEx.create_from_string(r"^([\w][\w\s,]*)(?::(\w+))?\s*\{")
static var _re_annotation_args: RegEx = RegEx.create_from_string(r"@(\w+)\s*\(([^)]*)$")
static var _re_variant_open: RegEx = RegEx.create_from_string(r"^:([\w][\w\s,:]*)?\s*\{")
static var _re_scheme_open: RegEx = RegEx.create_from_string(r"^@scheme\s+(\w+)")
static var _re_scheme_head_parent: RegEx = RegEx.create_from_string(r"^\s*@scheme\s+(\w+)\s+extends\s+(\w*)$")
static var _re_scheme_head_tail: RegEx = RegEx.create_from_string(r"^\s*@scheme\s+\w+\s+(\w*)$")
static var _re_meta_open: RegEx = RegEx.create_from_string(r"^@meta\b")


func _ready() -> void:
	gdss_editor = get_parent() as GdssEditor
	_completion_color = EditorInterface.get_editor_settings().get_setting("text_editor/theme/highlighting/completion_font_color")
	if not editor.has_comment_delimiter("#"):
		editor.add_comment_delimiter("#", "")
	_build_from_objects()
	EditorInterface.get_resource_filesystem().filesystem_changed.connect(_invalidate_user_events)
	EditorInterface.get_resource_filesystem().script_classes_updated.connect(_invalidate_user_events)
	editor.code_completion_requested.connect(_on_completion_requested)
	editor.text_changed.connect(_on_text_changed)
	editor.symbol_lookup_on_click = true
	editor.symbol_validate.connect(_on_symbol_validate)
	editor.symbol_lookup.connect(_on_symbol_lookup)
	editor.gui_input.connect(_on_editor_gui_input)
	editor.caret_changed.connect(_on_caret_changed)
	editor.focus_exited.connect(_hide_hint)
	editor.get_v_scroll_bar().value_changed.connect(_on_scrolled)
	_parse_user_variables.call_deferred()


func _build_from_objects() -> void:
	_nodes.clear()
	_properties.clear()
	_states.clear()
	_property_meta.clear()
	_methods.clear()
	_events.clear()
	
	var prefixes: Array[String] = ["@", ":", ">", "\t", "$"]
	
	for obj: GdssNodeType in GDSS._get_node_types().values():
		var style_name: String = obj.style_name
		_nodes.append(style_name)
		
		var props_dict: Dictionary = {}
		for prop: GdssProp in obj.get_enabled_props():
			props_dict.set(prop.name, prop)
		_property_meta.set(style_name, props_dict)
		_properties.set(style_name, props_dict.keys())
		_states.set(style_name, obj.states)
		
		var events: Array[String] = []
		for info: Dictionary in ClassDB.class_get_signal_list(obj.base_type):
			var signal_name: String = str(info.get("name"))
			if not signal_name.begins_with("_"):
				events.append(signal_name)
		if events.has("visibility_changed"):
			events.append_array(["on_show", "on_hide"])
		events.sort()
		_events.set(style_name, events)
		
		for event_name: String in events:
			for l: int in range(1, min(4, event_name.length()) + 1):
				var pre: String = event_name.substr(0, l)
				if not prefixes.has(pre):
					prefixes.append(pre)
		
		if style_name.length() > 0 and not prefixes.has(style_name[0]):
			prefixes.append(style_name[0])
		
		for key: String in props_dict.keys():
			for l: int in range(1, min(4, key.length()) + 1):
				var pre: String = key.substr(0, l)
				if not prefixes.has(pre):
					prefixes.append(pre)
	
	for method: GdssMethod in GDSS._get_gdss_methods().values():
		_methods.append(method)
		if method.method_name.length() > 0 and not prefixes.has(method.method_name[0]):
			prefixes.append(method.method_name[0])
	
	editor.code_completion_prefixes = prefixes


func _caret_in_comment() -> bool:
	var line: String = editor.get_line(editor.get_caret_line())
	return GdssLexer.comment_start(line.substr(0, mini(editor.get_caret_column(), line.length()))) != -1


func _on_text_changed() -> void:
	_parse_user_variables()
	if _caret_in_comment():
		editor.cancel_code_completion()
		_hide_hint()
		return
	var word: String = _get_current_word()
	_update_code_hint(word)
	if word.begins_with("$"):
		_update_completions(word)
		editor.request_code_completion(true)
		return
	if word.is_empty():
		if not (_scheme_header_mode().get("mode", "") as String).is_empty() or not _annotation_call().is_empty():
			editor.request_code_completion(true)
			return
		var context: Dictionary = _get_context()
		var type: String = context.get("type", "")
		if type == "property_value" or type == "variant_decl" or type == "scheme_block" or type == "meta_block" or type == "resources_block" or type == "config_block":
			editor.request_code_completion(true)
			return
		editor.cancel_code_completion()
		return
	_update_completions(word)
	editor.request_code_completion(true)


func _on_completion_requested() -> void:
	if _caret_in_comment():
		editor.cancel_code_completion()
		return
	_parse_user_variables()
	var word: String = _get_current_word()
	_update_completions(word)
	_update_code_hint(word)


func _update_code_hint(_word: String) -> void:
	var line: String = editor.get_line(editor.get_caret_line())
	var col: int = mini(editor.get_caret_column(), line.length())
	var annotation: Dictionary = _annotation_call()
	if not annotation.is_empty():
		_show_hint(_annotation_hint(annotation.get("name")))
		return
	var paren_pos: int = line.rfind("(", col)
	if paren_pos != -1:
		var before_paren: String = line.substr(0, paren_pos).strip_edges()
		var last_word: String = before_paren.substr(before_paren.rfind(" ") + 1)
		var method_name: String = last_word.substr(last_word.rfind(":") + 1).strip_edges()
		var method: GdssMethod = GDSS._get_gdss_methods().get(method_name)
		if (method_name == "calc" or method != null) and not _in_meta_block():
			if method_name == "calc":
				_show_hint("calc( expression ): + - * /, numbers, $variables")
				return
			var inside: String = line.substr(paren_pos + 1, col - paren_pos - 1)
			var depth: int = 0
			var active_param: int = 0
			for i: int in inside.length():
				var c: String = inside[i]
				if c == "(":
					depth += 1
				elif c == ")":
					depth -= 1
				elif c == "," and depth == 0:
					active_param += 1
			_show_hint(method.get_code_hint(active_param))
			return
	if _show_composite_hint(line, col):
		return
	_hide_hint()


func _in_meta_block() -> bool:
	return str(_get_context().get("type", "")) == "meta_block"


func _show_composite_hint(line: String, col: int) -> bool:
	var colon: int = line.find(":")
	if colon == -1 or col <= colon:
		return false
	var prop_name: String = line.substr(0, colon).strip_edges()
	var prop_def: GdssProp = GDSS.get_registry().property_list.get(prop_name)
	if prop_def == null or (prop_def.type != GDSS.Type.COMPOSITE4 and prop_def.type != GDSS.Type.VECTOR2):
		return false
	var context_type: String = str(_get_context().get("type", ""))
	if context_type != "property_value" and context_type != "property_value_filled":
		return false
	var value_before: String = line.substr(colon + 1, col - colon - 1)
	var tokens: PackedStringArray = value_before.strip_edges().split(" ", false)
	var active: int = tokens.size()
	if not tokens.is_empty() and not value_before.ends_with(" ") and not value_before.ends_with("\t"):
		active -= 1
	active = clampi(active, 0, prop_def.composite_of.size() - 1)
	var parts: PackedStringArray = []
	for i: int in prop_def.composite_of.size():
		var side: String = prop_def.composite_of.get(i).trim_prefix(prop_def.name + "_")
		parts.append("[" + side + "]" if i == active else side)
	_show_hint(prop_def.name + ": " + "  ".join(parts))
	return true


func _ensure_hint_panel() -> void:
	if _hint_panel != null:
		return
	var theme: Theme = EditorInterface.get_editor_theme()
	_hint_panel = PanelContainer.new()
	_hint_panel.top_level = true
	_hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_panel.visible = false
	if theme.has_stylebox(&"panel", &"TooltipPanel"):
		_hint_panel.add_theme_stylebox_override(&"panel", theme.get_stylebox(&"panel", &"TooltipPanel"))
	else:
		var sb: StyleBoxFlat = StyleBoxFlat.new()
		sb.bg_color = theme.get_color(&"base_color", &"Editor") if theme.has_color(&"base_color", &"Editor") else Color(0.13, 0.14, 0.17)
		sb.border_color = theme.get_color(&"accent_color", &"Editor") if theme.has_color(&"accent_color", &"Editor") else Color(0.3, 0.3, 0.35)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
		sb.set_content_margin_all(6.0)
		_hint_panel.add_theme_stylebox_override(&"panel", sb)
	_hint_label = Label.new()
	_hint_label.add_theme_font_override(&"font", theme.get_font(&"source", &"EditorFonts"))
	_hint_label.add_theme_font_size_override(&"font_size", theme.get_font_size(&"source_size", &"EditorFonts"))
	_hint_label.add_theme_color_override(&"font_color", theme.get_color(&"font_color", &"Editor") if theme.has_color(&"font_color", &"Editor") else Color.WHITE)
	_hint_panel.add_child(_hint_label)
	editor.add_child(_hint_panel)


func _complete_method_enum_arg(word: String) -> bool:
	var line: String = editor.get_line(editor.get_caret_line())
	var col: int = editor.get_caret_column()
	var paren: int = line.rfind("(", col - 1)
	if paren == -1 or line.find(")", paren) != -1 and line.find(")", paren) < col - 1:
		return false
	var name_start: int = paren - 1
	while name_start >= 0 and (line[name_start] == "_" or line[name_start].is_valid_identifier()):
		name_start -= 1
	var method: GdssMethod = GDSS._get_gdss_methods().get(line.substr(name_start + 1, paren - name_start - 1).strip_edges())
	if method == null:
		return false
	var inside: String = line.substr(paren + 1, col - paren - 1)
	var active: int = inside.count(",")
	if active >= method.parameters.size():
		return false
	var param: GdssMethod.Param = method.parameters.get(active)
	if param.type != GdssMethod.ParamType.ENUM:
		return false
	for key: String in param.enum_keys:
		if _matches(key, word):
			editor.add_code_completion_option(CodeEdit.KIND_ENUM, key, key, _completion_color, _get_icon(&"Curve"))
	return true


func _show_hint(text: String) -> void:
	_ensure_hint_panel()
	_hint_label.text = text
	_hint_panel.visible = true
	_hint_panel.reset_size()
	var caret: Vector2 = editor.get_global_position() + editor.get_caret_draw_pos()
	var bounds: Vector2 = editor.get_viewport_rect().size
	var pos: Vector2 = Vector2(caret.x, caret.y + 4.0)
	pos.x = clampf(pos.x, 4.0, maxf(bounds.x - _hint_panel.size.x - 4.0, 4.0))
	pos.y = clampf(pos.y, 4.0, maxf(bounds.y - _hint_panel.size.y - 4.0, 4.0))
	_hint_panel.global_position = pos


func _hide_hint() -> void:
	if _hint_panel != null:
		_hint_panel.visible = false


func _on_caret_changed() -> void:
	_update_code_hint("")


func _on_scrolled(_value: float) -> void:
	if _hint_panel != null and _hint_panel.visible:
		_update_code_hint("")


func _update_completions(word: String) -> void:
	if word.begins_with("$"):
		_complete_values(word, "", "")
		editor.update_code_completion_options(true)
		return
	
	var scheme_header: Dictionary = _scheme_header_mode()
	var scheme_mode: String = scheme_header.get("mode", "")
	if scheme_mode == "keyword":
		if word.is_empty() or "extends".begins_with(word):
			editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "extends", "extends ", _completion_color, _get_icon(&"MemberAnnotation"))
		editor.update_code_completion_options(true)
		return
	if scheme_mode == "parent":
		var own_name: String = scheme_header.get("name", "")
		for scheme_name: String in GdssStylesheet.schemes:
			if scheme_name != own_name and _matches(scheme_name, word):
				editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, scheme_name, scheme_name + " ", _completion_color, _get_icon(&"BlitMaterial"))
		editor.update_code_completion_options(true)
		return
	
	var annotation: Dictionary = _annotation_call()
	if not annotation.is_empty():
		if annotation.get("name") == "until_signal":
			_complete_signal_names(annotation.get("partial"))
		editor.update_code_completion_options(true)
		return
	
	var context: Dictionary = _get_context()
	
	match context.get("type", "top_level"):
		"top_level":
			if ":" in word:
				var parts: PackedStringArray = word.split(":")
				_complete_node_states(parts.get(0), parts.get(1) if parts.size() > 1 else "")
			else:
				_complete_nodes(word)
				_complete_at_directives(word)
		"property_key":
			if word.begins_with(">") or _after_combinator():
				_complete_nodes(_strip_combinator(word))
			elif word.begins_with(":"):
				_complete_states(word.trim_prefix(":"), context.get("style", ""))
			elif word.begins_with("@"):
				_complete_event_annotations(word)
			else:
				_complete_properties(word, context.get("style", ""))
				_complete_events(word, context.get("style", ""))
		"variant_decl":
			_complete_states(word.trim_prefix(":"), context.get("style", ""))
		"property_value", "property_value_filled":
			_complete_values(word, context.get("style", ""), context.get("property", ""))
		"variant_block":
			_complete_properties(word, context.get("style", ""))
		"scheme_block":
			_complete_scheme_vars(word)
		"meta_block":
			_complete_meta_keys(word)
		"resources_block":
			_complete_resource_loaders(word)
		"config_block":
			_complete_config(word)
	
	editor.update_code_completion_options(true)


func _after_combinator() -> bool:
	var line: String = editor.get_line(editor.get_caret_line())
	var col: int = mini(editor.get_caret_column(), line.length())
	var head: String = line.substr(0, col)
	var word: String = _get_current_word()
	if not word.is_empty() and head.length() >= word.length():
		head = head.substr(0, head.length() - word.length())
	return head.strip_edges().ends_with(">")


func _strip_combinator(word: String) -> String:
	var result: String = word
	while result.begins_with(">"):
		result = result.substr(1)
	return result.strip_edges()


func _complete_nodes(word: String) -> void:
	for node: String in _nodes:
		if _matches(node, word):
			editor.add_code_completion_option(CodeEdit.KIND_CLASS, node, node, _completion_color, _get_icon(node))


func _complete_node_states(node: String, partial: String) -> void:
	var states: PackedStringArray = _states.get(node, PackedStringArray())
	for v: String in states:
		if partial.is_empty() or v.begins_with(partial):
			editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, v, v + " ", _completion_color, _get_icon(&"Signal"))


func _complete_properties(word: String, style_name: String) -> void:
	var props: Array[String] = []
	
	if style_name != "" and _properties.has(style_name):
		props.assign(_properties.get(style_name))
	else:
		for key: String in _properties:
			for p: String in _properties.get(key):
				if not props.has(p):
					props.append(p)
	
	for prop: String in props:
		var meta: Dictionary = _property_meta.get(style_name, {})
		var prop_def: GdssProp = meta.get(prop, null)
		var icon: Texture2D = _get_prop_icon(prop_def)
		
		if _matches(prop, word):
			editor.add_code_completion_option(CodeEdit.KIND_MEMBER, prop, prop + ": ", _completion_color, icon)
		
		if prop_def == null or not prop_def.is_composite() or prop_def.type == GDSS.Type.COMPOSITE:
			continue
		var sub_icon: Texture2D = _get_prop_icon(prop_def) if prop_def.type == GDSS.Type.COLOR \
			else (_get_icon(&"float") if prop_def.type == GDSS.Type.VECTOR2 else _get_icon(&"int"))
		
		for idx: int in range(prop_def.composite_of.size()):
			var sub: String = prop_def.composite_of.get(idx)
			if _matches(sub, word):
				editor.add_code_completion_option(CodeEdit.KIND_MEMBER, sub, sub + ": ", _completion_color, sub_icon)


func _annotation_call() -> Dictionary:
	var line: String = editor.get_line(editor.get_caret_line())
	var found: RegExMatch = _re_annotation_args.search(line.substr(0, mini(editor.get_caret_column(), line.length())))
	if found == null or not GdssValue.EVENT_ANNOTATIONS.has(found.get_string(1)) or _get_context().get("type", "top_level") == "top_level":
		return {}
	return {"name": found.get_string(1), "partial": found.get_string(2).strip_edges()}


func _annotation_hint(name: String) -> String:
	match GdssValue.EVENT_ANNOTATIONS.get(name):
		"time":
			return "@%s(time), like 0.3s or 300ms" % name
		"signal":
			return "@%s(\"signal\")" % name
		"count":
			return "@%s(times)" % name
	return "@" + name


func _complete_signal_names(partial: String) -> void:
	var style_name: String = _get_context().get("style", "")
	var signals: Array[String] = _get_user_events(style_name)
	signals.append_array(_events.get(style_name, []))
	var typed: String = GdssValue.unquote(partial.trim_prefix("\"").trim_prefix("'"))
	for sig: String in signals:
		if _matches(sig, typed):
			editor.add_code_completion_option(CodeEdit.KIND_SIGNAL, sig, "\"%s\"" % sig, _completion_color, _get_icon(&"Signal"))


func _complete_event_annotations(word: String) -> void:
	for name: String in GdssValue.EVENT_ANNOTATIONS:
		if _matches("@" + name, word):
			var insert: String = name + (" " if (GdssValue.EVENT_ANNOTATIONS.get(name) as String).is_empty() else "(")
			editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@" + name, insert, _completion_color, _get_icon(&"MemberAnnotation"))


func _complete_events(word: String, style_name: String) -> void:
	for event_name: String in _get_user_events(style_name):
		_add_event_option(event_name, word, CodeEdit.LOCATION_LOCAL)
	for event_name: String in _events.get(style_name, []):
		_add_event_option(event_name, word, CodeEdit.LOCATION_OTHER)


func _add_event_option(event_name: String, word: String, location: int) -> void:
	if _matches(event_name, word):
		editor.add_code_completion_option(CodeEdit.KIND_SIGNAL, event_name + "()", event_name + "() ", _completion_color, _get_icon(&"Signal"), null, location)


func _get_user_events(style_name: String) -> Array[String]:
	var root: Node = EditorInterface.get_edited_scene_root()
	var scene: int = root.get_instance_id() if root != null else 0
	if scene != _user_events_scene:
		_user_events.clear()
		_user_events_scene = scene
	var events: Array[String] = []
	if _user_events.has(style_name):
		events.assign(_user_events.get(style_name))
		return events
	var node_type: GdssNodeType = GDSS._get_node_types().get(style_name)
	var found: Dictionary = {}
	if node_type != null:
		var classes: Dictionary = {}
		for info: Dictionary in ProjectSettings.get_global_class_list():
			classes.set(str(info.get("class")), info)
		for script_class: String in classes:
			if ClassDB.is_parent_class(_native_base(script_class, classes), node_type.base_type):
				_collect_script_signals(load(classes.get(script_class).get("path")) as Script, found)
		if root != null:
			_collect_scene_signals(root, node_type.base_type, found)
	for event_name: String in _events.get(style_name, []):
		found.erase(event_name)
	events.assign(found.keys())
	events.sort()
	_user_events.set(style_name, events)
	return events


func _invalidate_user_events() -> void:
	_user_events.clear()


func _native_base(script_class: String, classes: Dictionary) -> String:
	var current: String = script_class
	while classes.has(current):
		current = str(classes.get(current).get("base"))
	return current


func _collect_scene_signals(node: Node, base_type: String, found: Dictionary) -> void:
	if node.is_class(base_type):
		_collect_script_signals(node.get_script() as Script, found)
	for child: Node in node.get_children():
		_collect_scene_signals(child, base_type, found)


func _collect_script_signals(script: Script, found: Dictionary) -> void:
	if script == null:
		return
	for info: Dictionary in script.get_script_signal_list():
		found.set(str(info.get("name")), true)


func _complete_states(word: String, style_name: String) -> void:
	var states: PackedStringArray = _states.get(style_name, PackedStringArray())
	
	for v: String in states:
		var display: String = ":" + v
		if word.is_empty() or display.begins_with(word) or v.begins_with(word):
			editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, display, v + " ", _completion_color, _get_icon(&"Signal"))


func _complete_values(word: String, style_name: String, prop: String) -> void:
	if _complete_method_enum_arg(word):
		return
	if word.begins_with("$"):
		var partial: String = word.substr(1)
		for name: String in _resource_variables:
			if partial.is_empty() or name.to_lower().begins_with(partial.to_lower()):
				editor.add_code_completion_option(CodeEdit.KIND_VARIABLE, "$" + name, name + " ", _completion_color, _get_icon(&"MemberMethod"))
		for v: String in _user_variables:
			if v.begins_with("$"):
				var name: String = v.substr(1)
				if partial.is_empty() or name.begins_with(partial):
					editor.add_code_completion_option(CodeEdit.KIND_VARIABLE, v, name +" ", _completion_color, _get_icon(&"LocalVariable"))
		return
	
	var meta: Dictionary = _property_meta.get(style_name, {})
	if meta.is_empty():
		for key: String in _property_meta:
			var m: Dictionary = _property_meta.get(key)
			if m.has(prop):
				meta = m
				break
	
	var prop_def: GdssProp = meta.get(prop, null)
	var effective_type: GDSS.Type = GDSS.Type.INT
	
	if prop_def == null:
		for key: String in meta:
			var raw: Variant = meta.get(key)
			if not raw is GdssProp:
				continue
			var pd: GdssProp = raw
			if not pd.is_composite() or pd.type == GDSS.Type.COMPOSITE:
				continue
			var idx: int = pd.composite_of.find(prop)
			if idx == -1:
				continue
			var raw_default: Variant = pd.default_value
			var components: Array[Variant] = []
			if raw_default is Vector4i:
				var v4: Vector4i = raw_default
				components = [v4.x, v4.y, v4.z, v4.w]
			elif raw_default is Vector2:
				var v2: Vector2 = raw_default
				components = [v2.x, v2.y]
			if idx < components.size():
				var hint: String = str(components.get(idx))
				editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, hint, hint, _completion_color, _get_icon(&"MemberProperty"))
			match pd.type:
				GDSS.Type.COLOR: effective_type = GDSS.Type.COLOR
				GDSS.Type.VECTOR2: effective_type = GDSS.Type.FLOAT
				_: effective_type = GDSS.Type.INT
			break
	else:
		effective_type = prop_def.type
	
	for method: GdssMethod in _methods:
		if not method.supported_prop_types.has(effective_type):
			continue
		if _matches(method.method_name, word):
			var has_params: bool = method.parameters.size() > 0
			var display: String = method.method_name + ("(...)" if has_params else "()")
			editor.add_code_completion_option(
				CodeEdit.KIND_FUNCTION,
				display,
				method.method_name + "(",
				_completion_color,
				_get_icon(&"MemberMethod")
			)
	
	if effective_type == GDSS.Type.INT or effective_type == GDSS.Type.FLOAT or effective_type == GDSS.Type.COMPOSITE4:
		if _matches("calc", word):
			editor.add_code_completion_option(CodeEdit.KIND_FUNCTION, "calc(...)", "calc(", _completion_color, _get_icon(&"MemberMethod"))
	
	if prop_def == null:
		if effective_type == GDSS.Type.COLOR:
			_complete_named_colors(word)
		return
	
	match prop_def.type:
		GDSS.Type.COLOR:
			_complete_named_colors(word)
		GDSS.Type.CURSOR:
			for cursor_key: String in GDSS.CursorType:
				if _matches(cursor_key, word):
					editor.add_code_completion_option(CodeEdit.KIND_ENUM, cursor_key, cursor_key, _completion_color, _get_icon(&"Mouse"))
		GDSS.Type.TRANSITION_TYPE:
			for trans_type: String in GDSS.TransitionType:
				if _matches(trans_type, word):
					editor.add_code_completion_option(CodeEdit.KIND_ENUM, trans_type, trans_type, _completion_color, _get_icon(&"Curve"))
		GDSS.Type.TRANSITION_FUNC:
			for trans_func: String in GDSS.TransitionFunc:
				if _matches(trans_func, word):
					editor.add_code_completion_option(CodeEdit.KIND_ENUM, trans_func, trans_func, _completion_color, _get_icon(&"Curve"))
		GDSS.Type.COMPOSITE4:
			var default: Variant = prop_def.default_value
			if default != null:
				var v4: Vector4i = default
				var hint: String = "%d %d %d %d" % [v4.x, v4.y, v4.z, v4.w]
				editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, hint, hint, _completion_color, _get_icon(&"MemberProperty"))
		GDSS.Type.ICON, GDSS.Type.FONT:
			pass
		_:
			var default: Variant = prop_def.default_value
			if default != null:
				editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, str(default), str(default), _completion_color, _get_icon(&"MemberProperty"))


func _complete_named_colors(word: String) -> void:
	for c: String in GdssColors.NAMED:
		if _matches(c, word):
			editor.add_code_completion_option(CodeEdit.KIND_CONSTANT, c, c, _completion_color, _get_icon(&"Color"))


func _complete_at_directives(word: String) -> void:
	if word.is_empty() or "@global".begins_with(word):
		editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@global var", "global var ", _completion_color, _get_icon(&"MemberAnnotation"))
	if word.is_empty() or "@instance".begins_with(word):
		editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@instance var", "instance var ", _completion_color, _get_icon(&"MemberAnnotation"))
	if word.is_empty() or "@scheme".begins_with(word):
		editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@scheme", "scheme ", _completion_color, _get_icon(&"MemberAnnotation"))
	if word.is_empty() or "@meta".begins_with(word):
		editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@meta", "meta {", _completion_color, _get_icon(&"MemberAnnotation"))
	if word.is_empty() or "@import".begins_with(word):
		editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@import", "import \"", _completion_color, _get_icon(&"MemberAnnotation"))
	if word.is_empty() or "@config".begins_with(word):
		editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@config", "config {", _completion_color, _get_icon(&"MemberAnnotation"))
	if word.is_empty() or "@resources".begins_with(word):
		editor.add_code_completion_option(CodeEdit.KIND_PLAIN_TEXT, "@resources", "resources {", _completion_color, _get_icon(&"MemberAnnotation"))


func _get_prop_icon(prop_def: GdssProp) -> Texture2D:
	if prop_def == null:
		return _get_icon(&"MemberProperty")
	match prop_def.type:
		GDSS.Type.COLOR:
			return _get_icon(&"Color")
		GDSS.Type.INT:
			return _get_icon(&"int")
		GDSS.Type.FLOAT, GDSS.Type.TIME:
			return _get_icon(&"float")
		GDSS.Type.BOOLEAN:
			return _get_icon(&"bool")
		GDSS.Type.COMPOSITE4:
			return _get_icon(&"Vector4i")
		GDSS.Type.CURSOR:
			return _get_icon(&"Mouse")
		GDSS.Type.TRANSITION_TYPE, GDSS.Type.TRANSITION_FUNC:
			return _get_icon(&"Animation")
		GDSS.Type.ICON:
			return _get_icon(&"ImageTexture")
		_:
			return _get_icon(&"MemberProperty")


func _get_context() -> Dictionary:
	var annotation: String = _annotation_block_context()
	if annotation == "scheme":
		return {"type": "scheme_block"}
	if annotation == "meta":
		return {"type": "meta_block"}
	if annotation == "resources":
		return {"type": "resources_block"}
	if annotation == "config":
		return {"type": "config_block"}
	var caret_line: int = editor.get_caret_line()
	var lines: PackedStringArray = editor.text.split("\n")
	
	var stack: Array[Dictionary] = []
	
	for i: int in range(caret_line):
		var line: String = lines.get(i).strip_edges()
		var comment_idx: int = line.find("#")
		if comment_idx != -1:
			line = line.substr(0, comment_idx).strip_edges()
		line = GdssValue.strip_annotations(line)
		if line.is_empty():
			continue
		
		var m: RegExMatch = _re_node_open.search(line)
		if m:
			var raw_selector: String = m.get_string(1)
			var first_selector: String = raw_selector.get_slice(",", 0).strip_edges()
			stack.push_back({
				"style": first_selector,
				"variant": m.get_string(2),
				"in_variant": m.get_string(2) != ""
			})
			continue
		
		var vm: RegExMatch = _re_variant_open.search(line)
		if vm:
			var raw_variant: String = vm.get_string(1)
			var first_variant: String = raw_variant.get_slice(",", 0).strip_edges().trim_prefix(":")
			var top: Dictionary = stack.back() if stack.size() > 0 else {}
			stack.push_back({
				"style": top.get("style", ""),
				"variant": first_variant,
				"in_variant": true
			})
			continue
		
		if line.ends_with("{"):
			var head: String = line.substr(0, line.length() - 1).strip_edges()
			var paren: int = head.find("(")
			if paren > 0 and head.ends_with(")") and head.substr(0, paren).is_valid_identifier():
				var top: Dictionary = stack.back() if stack.size() > 0 else {}
				stack.push_back({
					"style": top.get("style", ""),
					"variant": head.substr(0, paren),
					"in_variant": true
				})
				continue
		
		if "}" in line:
			if stack.size() > 0:
				stack.pop_back()
	
	var caret_text: String = lines.get(caret_line) if caret_line < lines.size() else ""
	var stripped: String = caret_text.strip_edges()
	var comment_idx: int = stripped.find("#")
	if comment_idx != -1:
		stripped = stripped.substr(0, comment_idx).strip_edges()
	
	if stack.is_empty():
		return {"type": "top_level"}
	
	var current: Dictionary = stack.back()
	var current_style: String = current.get("style", "")
	var current_variant: String = current.get("variant", "")
	var in_variant_block: bool = current.get("in_variant", false)
	
	if not _property_meta.has(current_style):
		for idx: int in range(stack.size() - 1, -1, -1):
			var s: String = stack.get(idx).get("style", "")
			if _property_meta.has(s):
				current_style = s
				break
	
	if stripped.begins_with(":"):
		return {
			"type": "variant_decl",
			"style": current_style,
			"variant": current_variant
		}
	
	var colon_pos: int = GdssLexer.find_unquoted(stripped, ":=")
	if colon_pos != -1:
		var value_part: String = stripped.substr(colon_pos + 1).strip_edges()
		if not value_part.is_empty():
			return {
				"type": "property_value_filled",
				"style": current_style,
				"variant": current_variant,
				"property": stripped.substr(0, colon_pos).strip_edges()
			}
		return {
			"type": "property_value",
			"style": current_style,
			"variant": current_variant,
			"property": stripped.substr(0, colon_pos).strip_edges()
		}
	
	return {
		"type": "variant_block" if in_variant_block else "property_key",
		"style": current_style,
		"variant": current_variant
	}


func _parse_user_variables() -> void:
	_user_variables.clear()
	_resource_variables.clear()
	_variable_lines.clear()
	var source: String = gdss_editor.get_full_source() if gdss_editor != null else editor.text
	var lines: PackedStringArray = source.split("\n")
	var in_resources: bool = false
	for line_number: int in lines.size():
		var stripped: String = lines.get(line_number).strip_edges()
		if in_resources:
			if stripped.begins_with("}"):
				in_resources = false
				continue
			var resource_entry: RegExMatch = _re_entry.search(stripped)
			if resource_entry:
				_resource_variables.append(resource_entry.get_string(1))
				_variable_lines.set(resource_entry.get_string(1), line_number)
			continue
		if _re_resources.search(stripped) != null:
			in_resources = true
			continue
		var gm: RegExMatch = _re_global.search(stripped)
		if gm:
			_record_variable(gm.get_string(1), line_number)
			continue
		var im: RegExMatch = _re_instance.search(stripped)
		if im:
			_record_variable(im.get_string(1), line_number)
			continue
		var lm: RegExMatch = _re_local.search(stripped)
		if lm:
			_record_variable(lm.get_string(1), line_number)


func _record_variable(var_name: String, line_number: int) -> void:
	_user_variables.append("$" + var_name)
	_variable_lines.set(var_name, line_number)


func _on_symbol_validate(symbol: String) -> void:
	var name: String = symbol.trim_prefix("$").trim_prefix("%")
	if gdss_editor == null:
		_parse_user_variables()
		editor.set_symbol_lookup_word_as_valid(_variable_lines.has(name))
		return
	var found: GdssSymbols.Symbol = gdss_editor.symbol_index().find_by_name(name)
	editor.set_symbol_lookup_word_as_valid(found != null and found.declaration() != null)


func _on_symbol_lookup(symbol: String, line: int, column: int) -> void:
	if gdss_editor != null:
		gdss_editor.goto_symbol_at(line, column, symbol)
		return
	var var_name: String = symbol.trim_prefix("$")
	if not _variable_lines.has(var_name):
		return
	var target: int = _variable_lines.get(var_name)
	editor.set_caret_line(target)
	editor.set_caret_column(editor.get_line(target).length())
	editor.center_viewport_to_caret()


func _on_editor_gui_input(event: InputEvent) -> void:
	if not event is InputEventMouseMotion:
		return
	var at: Vector2i = editor.get_line_column_at_pos((event as InputEventMouseMotion).position)
	var word: String = _word_at(at.y, at.x)
	if word == _last_hover_word:
		return
	_last_hover_word = word
	editor.tooltip_text = _hover_doc(word)


func _word_at(line: int, column: int) -> String:
	if line < 0 or line >= editor.get_line_count():
		return ""
	var text: String = editor.get_line(line)
	if column < 0 or column > text.length():
		return ""
	var start: int = column
	while start > 0 and _is_identifier_char(text[start - 1]):
		start -= 1
	var end: int = column
	while end < text.length() and _is_identifier_char(text[end]):
		end += 1
	return text.substr(start, end - start)


func _hover_doc(word: String) -> String:
	if word.is_empty():
		return ""
	if word == "calc":
		return "calc( expression ): arithmetic with + - * / and $variables"
	var method: GdssMethod = GDSS._get_gdss_methods().get(word)
	if method != null:
		return method.get_code_hint()
	for style_name: String in _property_meta:
		var meta: Dictionary = _property_meta.get(style_name)
		if meta.has(word):
			var prop: GdssProp = meta.get(word)
			return "%s: %s" % [word, GDSS.Type.find_key(prop.type).to_lower()]
	return ""


func _is_identifier_char(c: String) -> bool:
	return (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c == "_"


func _get_current_word() -> String:
	var line: String = editor.get_line(editor.get_caret_line())
	var col: int = editor.get_caret_column()
	var word: String = ""
	
	for i: int in range(col - 1, -1, -1):
		var c: String = line[i]
		if c == " " or c == "\t" or c in ["{", "}", "\n", ","]:
			break
		if c == "=":
			break
		if c == "$":
			word = c + word
			break
		if c == ":" and word.length() > 0 and not word.begins_with(":"):
			var before_colon: String = line.substr(0, i).strip_edges()
			var last_char: String = before_colon[before_colon.length() - 1] if before_colon.length() > 0 else ""
			var last_is_word: bool = (last_char >= "a" and last_char <= "z") or (last_char >= "A" and last_char <= "Z") or last_char == "_"
			if last_is_word:
				word = c + word
				continue
			break
		word = c + word
	
	return word


func _matches(candidate: String, word: String) -> bool:
	return word.is_empty() or candidate.to_lower().contains(word.to_lower())


func _get_icon(icon_name: StringName) -> Texture2D:
	var theme: Theme = EditorInterface.get_editor_theme()
	if not theme.has_icon(icon_name, &"EditorIcons"):
		icon_name = &"Node"
	return theme.get_icon(icon_name, &"EditorIcons")


func _annotation_block_context() -> String:
	var caret: int = editor.get_caret_line()
	var lines: PackedStringArray = editor.text.split("\n")
	var depth: int = 0
	var kind: String = ""
	for i: int in mini(caret + 1, lines.size()):
		var stripped: String = GdssLexer.cut_comment(lines.get(i)).strip_edges()
		if depth == 0:
			if _re_scheme_open.search(stripped) != null and stripped.contains("{"):
				kind = "scheme"
				depth += GdssLexer.brace_delta(stripped)
			elif _re_meta_open.search(stripped) != null and stripped.contains("{"):
				kind = "meta"
				depth += GdssLexer.brace_delta(stripped)
			elif _re_resources.search(stripped) != null and stripped.contains("{"):
				kind = "resources"
				depth += GdssLexer.brace_delta(stripped)
			elif _re_config.search(stripped) != null and stripped.contains("{"):
				kind = "config"
				depth += GdssLexer.brace_delta(stripped)
		else:
			depth += GdssLexer.brace_delta(stripped)
			if depth <= 0:
				kind = ""
	return kind if depth > 0 else ""


func _scheme_header_mode() -> Dictionary:
	var line: String = editor.get_line(editor.get_caret_line())
	var head: String = line.substr(0, mini(editor.get_caret_column(), line.length()))
	var parent_match: RegExMatch = _re_scheme_head_parent.search(head)
	if parent_match != null:
		if head.ends_with(" ") and not parent_match.get_string(2).is_empty():
			return {}
		if head.ends_with(" ") and not head.strip_edges().ends_with("extends"):
			return {}
		return {"mode": "parent", "name": parent_match.get_string(1)}
	var tail_match: RegExMatch = _re_scheme_head_tail.search(head)
	if tail_match != null and "extends".begins_with(tail_match.get_string(1)):
		if head.ends_with(" ") and not tail_match.get_string(1).is_empty():
			return {}
		return {"mode": "keyword"}
	return {}


func _complete_scheme_vars(word: String) -> void:
	var names: Array[String] = []
	for key: String in GdssStylesheet._global_defaults:
		if not names.has(key):
			names.append(key)
	for key: String in GdssStylesheet._instance_scheme_base:
		if not names.has(key):
			names.append(key)
	for name: String in names:
		if word.is_empty() or name.begins_with(word):
			editor.add_code_completion_option(CodeEdit.KIND_VARIABLE, name, name + ": ", _completion_color, _get_icon(&"LocalVariable"))


func _complete_config(word: String) -> void:
	var line: String = editor.get_line(editor.get_caret_line())
	var colon: int = line.find(":")
	if colon != -1 and editor.get_caret_column() > colon:
		_complete_config_values(line.substr(0, colon).strip_edges(), word)
		return
	for key: String in GDSS.CONFIG_KEYS:
		if _matches(key, word):
			editor.add_code_completion_option(CodeEdit.KIND_MEMBER, key, key + ": ", _completion_color, _get_icon(&"MemberProperty"))


func _complete_config_values(key: String, word: String) -> void:
	match str(GDSS.CONFIG_KEYS.get(key, "")):
		"bool":
			for value: String in ["true", "false"]:
				if _matches(value, word):
					editor.add_code_completion_option(CodeEdit.KIND_CONSTANT, value, value, _completion_color, _get_icon(&"bool"))
		"BlurQuality":
			for value: String in GDSS.BlurQuality.keys():
				if _matches(value, word):
					editor.add_code_completion_option(CodeEdit.KIND_ENUM, value, value, _completion_color, _get_icon(&"Curve"))


func _complete_resource_loaders(word: String) -> void:
	for name: String in GdssAnnotations.resource_methods():
		if _matches(name, word):
			editor.add_code_completion_option(CodeEdit.KIND_FUNCTION, name + "(...)", name + "(\"", _completion_color, _get_icon(&"MemberMethod"))


func _complete_meta_keys(word: String) -> void:
	for key: String in ["name", "description", "author", "version", "default_scheme"]:
		if word.is_empty() or key.begins_with(word):
			editor.add_code_completion_option(CodeEdit.KIND_MEMBER, key, key + ": ", _completion_color, _get_icon(&"MemberProperty"))
