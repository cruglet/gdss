extends RefCounted


const TC: GDScript = preload("res://tests/gdss_test_context.gd")

const SHARED_FIXTURE: String = """
@global var accent: "#3b82f6"
@instance var ink: "#000000"
Button {
	bg_color: $accent
	border_color: mix($accent, $ink, 0.5)
}
"""

const TRANSITION_FIXTURE: String = """
Button {
	bg_color: "#202020"
	font_color: "#111111"
	transition_time: 0.3
	:disabled {
		bg_color: "#ff0000"
	}
}
"""

const STATE_FONT_FIXTURE: String = """
Button {
	font_color: "#111111"
	:disabled {
		font_color: "#ff0000"
	}
}
"""


const CLASS_FIXTURE: String = """
Button {
	font_color: "#111111"
	Loud {
		font_color: "#ff0000"
	}
}
"""


const SKEW_FIXTURE: String = """
Button {
	font: font("res://demo/fonts/mono.tres")
	:disabled {
		char_skew: 0.3 0
	}
}
"""

const OPACITY_FIXTURE: String = """
Button {
	opacity: 0.5
	:disabled {
		modulate: "#ffcccc"
	}
}
"""

const SUB_COLOR_FIXTURE: String = """
Button {
	font_color: "#111111"
	font_hover_color: "#123456"
	:disabled {
		font_color: "#222222"
	}
}
"""

const COMBINATOR_FIXTURE: String = """
Button {
	:disabled {
		bg_color: "#222222"
	}
}
PanelContainer {
	> Button {
		font_color: "#ff0000"
	}
}
"""

func _stylebox(button: Button) -> GdssStylebox:
	return GdssNodeBinder.get_primary_stylebox(button)


func _vals(button: Button) -> Dictionary:
	var stylebox: GdssStylebox = _stylebox(button)
	return stylebox._build_style_vals(stylebox._resolve_gdss_node(), stylebox._resolve_entry(), stylebox._get_state())


func run(t: TC) -> void:
	_check_default_sharing(t)
	await _check_draw_state_switch(t)
	await _check_state_font(t)
	await _check_lockstep_materials(t)
	await _check_prebind(t)
	await _check_prebind_enter_tree_change(t)
	await _check_font_after_skew(t)
	await _check_opacity_after_modulate(t)
	await _check_sub_color_after_catch_all(t)
	await _check_reparent_clears_combinator(t)


func _check_default_sharing(t: TC) -> void:
	t.apply_fixture(SHARED_FIXTURE)
	var a: Button = t.make_styled_button()
	var b: Button = t.make_styled_button()
	t.check(is_same(_vals(a), _vals(b)), "nodes without instance vars share one values dictionary")
	GDSS.set_instance_var(b, "ink", Color.WHITE)
	t.check(not is_same(_vals(a), _vals(b)), "an instance var gives that node its own values")
	t.check(_vals(a).get("border_color") != _vals(b).get("border_color"), "the instance var reaches the node's values")
	GDSS.clear_instance_vars(b)
	t.check(is_same(_vals(a), _vals(b)), "clearing the instance var rejoins the shared values")
	a.free()
	b.free()


func _check_draw_state_switch(t: TC) -> void:
	t.apply_fixture(TRANSITION_FIXTURE)
	var button: Button = await t.make_drawn_button()
	await t.await_frames(1)
	var stylebox: GdssStylebox = _stylebox(button)
	button.disabled = true
	await t.await_frames(1)
	t.check_eq(stylebox.current_state, "disabled", "a style-only state change lands during the draw")
	t.check(not stylebox._state_sync_queued, "no deferred sync is left queued")
	button.free()


func _check_state_font(t: TC) -> void:
	t.apply_fixture(STATE_FONT_FIXTURE)
	var button: Button = await t.make_drawn_button()
	await t.await_frames(1)
	button.disabled = true
	await t.await_frames(2)
	t.check_eq(button.get_theme_color("font_color"), Color("#ff0000"), "a state that sets a theme color still applies it")
	button.disabled = false
	await t.await_frames(2)
	t.check_eq(button.get_theme_color("font_color"), Color("#111111"), "leaving the state restores the theme color")
	button.free()


func _check_lockstep_materials(t: TC) -> void:
	if not GDSS.gpu_panels_enabled():
		return
	t.apply_fixture(TRANSITION_FIXTURE)
	var a: Button = await t.make_drawn_button()
	var b: Button = await t.make_drawn_button()
	await t.await_frames(2)
	a.disabled = true
	b.disabled = true
	await t.await_frames(3)
	var gpu_a: GdssStylebox = _stylebox(a)
	var gpu_b: GdssStylebox = _stylebox(b)
	t.check(gpu_a._gpu_own != null and gpu_a._gpu_own == gpu_b._gpu_own, "buttons animating in step share one material")
	a.disabled = false
	await t.await_frames(3)
	t.check(gpu_a._gpu_own != gpu_b._gpu_own, "a button that diverges gets its own material")
	await t.await_seconds(0.45)
	await t.await_frames(2)
	t.check(gpu_a._gpu_own == null and gpu_b._gpu_own == null, "settled buttons drop their animation materials")
	t.check_eq(gpu_b.gpu_params().get(&"u_fill_a"), Color("#ff0000"), "the settled material holds the target color")
	t.check_eq(gpu_a.gpu_params().get(&"u_fill_a"), Color("#202020"), "the reversed button settles on its own color")
	a.free()
	b.free()


func _check_prebind(t: TC) -> void:
	t.apply_fixture(STATE_FONT_FIXTURE)
	var group: VBoxContainer = VBoxContainer.new()
	for i: int in 3:
		var button: Button = Button.new()
		button.name = "Prebound%d" % i
		group.add_child(button)
	t.add_styled(group)
	await t.await_frames(1)
	for child: Node in group.get_children():
		var button: Button = child as Button
		t.check(button.get_theme_stylebox("normal") is GdssStylebox, "a child added with its parent is styled")
		t.check_eq(button.get_theme_color("font_color"), Color("#111111"), "a child added with its parent gets its theme colors")
	t.check(GDSS._runtime._prebound.is_empty(), "prebound bookkeeping is released once children enter")
	group.free()


class ClassOnEnter extends Button:
	func _enter_tree() -> void:
		set_meta(GDSS.CLASSES_META, PackedStringArray(["Loud"]))


func _check_prebind_enter_tree_change(t: TC) -> void:
	t.apply_fixture(CLASS_FIXTURE)
	var group: VBoxContainer = VBoxContainer.new()
	var button: Button = ClassOnEnter.new()
	button.name = "ClassOnEnter"
	group.add_child(button)
	t.add_styled(group)
	await t.await_frames(1)
	t.check_eq(button.get_theme_color("font_color"), Color("#ff0000"), "classes set in _enter_tree still apply to a prebound child")
	group.free()


func _toggle_disabled(button: Button) -> void:
	button.disabled = true
	await _settle(button)
	button.disabled = false
	await _settle(button)


func _settle(button: Button) -> void:
	await button.get_tree().process_frame
	await button.get_tree().process_frame
	await button.get_tree().process_frame


func _check_font_after_skew(t: TC) -> void:
	t.apply_fixture(SKEW_FIXTURE)
	var button: Button = await t.make_drawn_button()
	await _toggle_disabled(button)
	t.check_eq(button.get_theme_font("font").resource_path, "res://demo/fonts/mono.tres", "leaving a char_skew state keeps the stylesheet font")
	button.free()


func _check_opacity_after_modulate(t: TC) -> void:
	t.apply_fixture(OPACITY_FIXTURE)
	var button: Button = await t.make_drawn_button()
	button.disabled = true
	await _settle(button)
	t.check(is_equal_approx(button.modulate.a, 0.5), "opacity survives a state that sets modulate")
	button.disabled = false
	await _settle(button)
	t.check(is_equal_approx(button.modulate.a, 0.5), "opacity survives leaving that state")
	button.free()


func _check_sub_color_after_catch_all(t: TC) -> void:
	t.apply_fixture(SUB_COLOR_FIXTURE)
	var button: Button = await t.make_drawn_button()
	await _toggle_disabled(button)
	t.check_eq(button.get_theme_color("font_hover_color"), Color("#123456"), "an individual sub-color outlives a catch-all color change")
	button.free()


func _check_reparent_clears_combinator(t: TC) -> void:
	t.apply_fixture(COMBINATOR_FIXTURE)
	var panel: PanelContainer = PanelContainer.new()
	t.add_styled(panel)
	var button: Button = Button.new()
	panel.add_child(button)
	await _settle(button)
	t.check_eq(button.get_theme_color("font_color"), Color("#ff0000"), "the child rule applies inside the panel")
	button.reparent(panel.get_parent())
	await _settle(button)
	await _toggle_disabled(button)
	t.check(not button.has_theme_color_override("font_color"), "a child rule's override goes away after reparenting out")
	button.free()
	panel.free()
