extends RefCounted


const TC: GDScript = preload("res://tests/gdss_test_context.gd")

const FIXTURE: String = """
Button {
	bg_color: "#202020"
	transition_time: 0.2
	Popping {
		on_show() {
			opacity: 0.0
		}
		on_hide() {
			opacity: 0.0
		}
		pressed() {
			bg_color: "#ff0000"
		}
	}
}
"""


const NESTED: String = """
Panel {
	bg_color: "#101010"
	Fading {
		on_hide() {
			opacity: 0.0
			transition_time: 0.1
		}
	}
}
Button {
	bg_color: "#202020"
	transform_enabled: true
	Popping {
		on_show() {
			transform_scale: 0.5 0.5
			transition_time: 0.2
		}
		on_hide() {
			transform_scale: 0.5 0.5
			transition_time: 0.3
		}
	}
}
"""


func _gdss_listens(node: Node, sig: StringName) -> bool:
	for connection: Dictionary in node.get_signal_connection_list(sig):
		var target: Object = (connection.get("callable") as Callable).get_object()
		if target is GdssStylebox or target == GDSS._runtime:
			return true
	return false


func run(t: TC) -> void:
	t.apply_fixture(FIXTURE)
	var button: Button = await t.make_drawn_button()
	t.check(not _gdss_listens(button, &"visibility_changed"), "a node without show or hide rules has no visibility hook")
	GDSS.add_class(button, "Popping")
	t.check(_gdss_listens(button, &"visibility_changed"), "adding a class with show or hide rules hooks visibility")
	t.check(_gdss_listens(button, &"pressed"), "adding a class with a signal event hooks that signal")
	button.visible = false
	t.check(button.visible, "on_hide keeps the node visible while it animates out")
	await t.await_seconds(0.35)
	t.check(not button.visible, "the node hides once on_hide finishes")
	button.visible = true
	t.check(GdssNodeBinder.get_primary_stylebox(button)._transition != null, "showing plays on_show")
	await t.await_seconds(0.35)
	GDSS.remove_class(button, "Popping")
	t.check(not _gdss_listens(button, &"visibility_changed"), "removing the class drops the visibility hook")
	t.check(not _gdss_listens(button, &"pressed"), "removing the class drops the signal event hook")
	button.visible = false
	t.check(not button.visible, "without on_hide a node hides immediately")
	button.visible = true
	GDSS.add_class(button, "Popping")
	GdssNodeBinder.unbind(button)
	t.check(not _gdss_listens(button, &"visibility_changed"), "unbinding drops the visibility hook")
	t.check(not _gdss_listens(button, &"pressed"), "unbinding drops signal event hooks")
	button.free()
	await _run_nested(t)


func _run_nested(t: TC) -> void:
	t.apply_fixture(NESTED)
	var parent: Panel = Panel.new()
	parent.visible = false
	GDSS.add_class(parent, "Fading")
	var child: Button = Button.new()
	GDSS.add_class(child, "Popping")
	parent.add_child(child)
	t.add_styled(parent)
	await t.await_frames(2)
	var stylebox: GdssStylebox = GdssNodeBinder.get_primary_stylebox(child)
	t.check(stylebox._transition == null, "a child under a hidden parent plays nothing at bind")
	parent.visible = true
	t.check(stylebox._transition != null, "a child plays on_show when its parent appears")
	await t.await_seconds(0.3)
	GDSS.hide(parent)
	t.check(stylebox._transition != null, "hiding the parent plays the child's on_hide")
	await t.await_seconds(0.18)
	t.check(parent.visible, "the parent stays visible until the child's on_hide ends")
	t.check(child.offset_transform_scale.x < 0.9, "the child holds its exit pose while the parent waits")
	await t.await_seconds(0.25)
	t.check(not parent.visible, "the parent hides after the longest exit")
	t.check(child.visible, "the child's own visibility is untouched")
	t.check_eq(child.offset_transform_scale, Vector2.ONE, "the child resets once hidden")
	GDSS.show(parent)
	await t.await_seconds(0.3)
	GDSS.hide(parent)
	await t.await_seconds(0.05)
	GDSS.show(parent)
	t.check(stylebox._events.held != GdssStylebox.EXIT_KEY, "showing again cancels the child's exit")
	await t.await_seconds(0.45)
	t.check(parent.visible, "a cancelled exit leaves the parent visible")
	t.check_eq(child.offset_transform_scale, Vector2.ONE, "a cancelled exit returns the child to rest")
	GDSS.remove_class(parent, "Fading")
	parent.visible = false
	t.check(not parent.visible, "a parent without on_hide hides at once")
	t.check_eq(child.offset_transform_scale, Vector2.ONE, "a child with no time to exit stays at rest")
	parent.visible = true
	t.check(stylebox._transition != null, "the child plays on_show again after a plain toggle")
	parent.free()
	var box: Node2D = Node2D.new()
	var inner: Button = Button.new()
	GDSS.add_class(inner, "Popping")
	box.add_child(inner)
	t.add_styled(box)
	await t.await_frames(2)
	t.check(GdssNodeBinder.get_primary_stylebox(box) == null, "the container itself is unstyled")
	GDSS.hide(box)
	t.check(box.visible, "an unstyled container waits for its children's on_hide")
	await t.await_seconds(0.4)
	t.check(not box.visible, "the container hides after the exit")
	t.check_eq(inner.offset_transform_scale, Vector2.ONE, "the container's child resets once hidden")
	GDSS.show(box)
	t.check(GdssNodeBinder.get_primary_stylebox(inner)._transition != null, "showing the container plays the child's on_show")
	box.free()
