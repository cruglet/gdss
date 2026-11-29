extends RefCounted


const TC: GDScript = preload("res://tests/gdss_test_context.gd")

const FIXTURE: String = """
CheckBox {
	bg_color: "#202020"
	transition_time: 0.2
	toggled() {
		font_color: "#00ff00"
		bg_color: "#ffffff"
	}
	toggled( true ) {
		bg_color: "#ff0000"
	}
	toggled(false) {
		bg_color: "#0000ff"
	}
}
OptionButton {
	bg_color: "#202020"
	item_selected(1) {
		bg_color: "#ff0000"
	}
}
LineEdit {
	bg_color: "#202020"
	text_submitted("go") {
		bg_color: "#ff0000"
	}
}
"""


func run(t: TC) -> void:
	var result: Dictionary = t.parse_fixture(FIXTURE)
	var entry: Dictionary = result.get("CheckBox")
	t.check(entry.has("toggled(true)"), "argument blocks get a canonical key")
	t.check_eq(t.entry_val(result, "CheckBox", "toggled(true)", "bg_color"), Color("#ff0000"), "an argument block keeps its own values")
	t.check_eq(t.entry_val(result, "CheckBox", "toggled(true)", "font_color"), Color("#00ff00"), "an argument block layers over the bare block")
	t.check_eq(t.entry_val(result, "CheckBox", "toggled()", "bg_color"), Color("#ffffff"), "the bare block is untouched")
	t.check(t.has_error_containing(t.validate_fixture("CheckBox {\n\ttoggled(FOO) {\n\t\tbg_color: red\n\t}\n}"), "Event arguments must be"), "a non-literal argument is an error")
	t.check(t.has_error_containing(t.validate_fixture("CheckBox {\n\ton_show(true) {\n\t\topacity: 0\n\t}\n}"), "takes no arguments"), "on_show takes no arguments")
	t.check(t.validate_fixture(FIXTURE).is_empty(), "literal arguments validate")
	t.apply_fixture(FIXTURE)
	var box: CheckBox = CheckBox.new()
	t.add_styled(box)
	await t.await_frames(1)
	var stylebox: GdssStylebox = GdssNodeBinder.get_primary_stylebox(box)
	t.check_eq(stylebox._match_event("toggled", [true]), "toggled(true)", "true picks the true block")
	t.check_eq(stylebox._match_event("toggled", [false]), "toggled(false)", "false picks the false block")
	box.button_pressed = true
	t.check(stylebox._transition != null, "emitting the signal plays the matching block")
	var option: OptionButton = OptionButton.new()
	t.add_styled(option)
	await t.await_frames(1)
	var option_box: GdssStylebox = GdssNodeBinder.get_primary_stylebox(option)
	t.check_eq(option_box._match_event("item_selected", [1]), "item_selected(1)", "an int argument matches")
	t.check_eq(option_box._match_event("item_selected", [2]), "", "a different int doesn't match")
	var line: LineEdit = LineEdit.new()
	t.add_styled(line)
	await t.await_frames(1)
	var line_box: GdssStylebox = GdssNodeBinder.get_primary_stylebox(line)
	t.check_eq(line_box._match_event("text_submitted", ["go"]), "text_submitted(\"go\")", "a string argument matches")
	t.check_eq(line_box._match_event("text_submitted", [&"go"]), "text_submitted(\"go\")", "a StringName argument matches a string")
	t.check_eq(line_box._match_event("text_submitted", ["stop"]), "", "a different string doesn't match")
	box.free()
	option.free()
	line.free()
