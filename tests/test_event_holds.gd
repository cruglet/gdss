extends RefCounted


const TC: GDScript = preload("res://tests/gdss_test_context.gd")

const FIXTURE: String = """
Button {
	@hold(200ms)
	pressed() {
		modulate: "#ff0000"
	}

	@delay(0.1s) @until_signal("mouse_exited")
	mouse_entered() {
		modulate: "#00ff00"
	}

	@until_next resized() {
		modulate: "#0000ff"
	}

	@while_true toggled() {
		modulate: "#ffff00"
	}

	@cooldown(300ms) @hold(50ms)
	item_rect_changed() {
		modulate: "#00ffff"
	}

	focus_entered() {
		modulate: "#ffffff"
	}
}
"""

const TIMES: String = """
Button {
	transition_time: 200ms
	:hover {
		transition_time: 0.15s "bg_color"
	}
	:pressed {
		transition_time: 0.3
	}
	@repeat(2)
	pressed() {
		transition_time: 100ms
		modulate: "#ff0000"
	}
}
"""

const INVALID: String = """
Button {
	@hold
	pressed() {
	}

	@hold(0.3)
	pressed() {
	}

	@until_next(2) pressed() {
	}

	@until_signal
	pressed() {
	}

	@forever pressed() {
	}

	@hold(1s) on_show() {
	}

	@repeat(2) @hold(1s) resized() {
	}

	@delay(1s) @delay(2s) toggled() {
	}

	@cooldown(1s)
	modulate: "#ffffff"

	mouse_entered(HOLD, 1) {
	}

	transition_time: 2x
}
"""

const RED: Color = Color("#ff0000")
const GREEN: Color = Color("#00ff00")
const BLUE: Color = Color("#0000ff")
const YELLOW: Color = Color("#ffff00")
const CYAN: Color = Color("#00ffff")


func run(t: TC) -> void:
	_check_parse(t)
	_check_errors(t)
	t.apply_fixture(FIXTURE)
	var button: Button = await t.make_drawn_button()
	await _check_holds(t, button)
	await _check_delay(t, button)
	await _check_while_true(t, button)
	await _check_cooldown(t, button)
	button.free()
	t.apply_fixture(TIMES)
	var repeating: Button = await t.make_drawn_button()
	repeating.pressed.emit()
	await t.await_seconds(0.15)
	t.check(repeating.modulate != Color.WHITE, "@repeat plays the event again after the first pulse")
	await t.await_seconds(0.2)
	t.check_eq(repeating.modulate, Color.WHITE, "@repeat settles after its last pulse")
	repeating.free()


func _check_parse(t: TC) -> void:
	var button: Dictionary = t.parse_fixture(FIXTURE).get("Button")
	t.check_eq(GdssValue.event_options(button, "pressed()"), {"hold": 0.2}, "@hold reads milliseconds")
	t.check_eq(GdssValue.event_options(button, "mouse_entered()"), {"delay": 0.1, "until_signal": "mouse_exited"}, "annotations on one line combine")
	t.check_eq(GdssValue.event_options(button, "resized()"), {"until_next": true}, "@until_next sits on the header line")
	t.check_eq(GdssValue.event_options(button, "focus_entered()"), {}, "a bare event has no options")
	t.check(t.validate_fixture(FIXTURE).is_empty(), "valid annotations pass the checker")
	var timed: Dictionary = t.parse_fixture(TIMES).get("Button")
	t.check_eq(timed.get("all").get("transition_time"), 0.2, "transition_time takes milliseconds")
	t.check_eq(timed.get("hover").get("transition_time"), {GdssValue.SCOPED_TIME_KEY: {"bg_color": 0.15}}, "scoped transition_time takes seconds")
	t.check_eq(timed.get("pressed").get("transition_time"), 0.3, "a bare number is still seconds")
	t.check_eq(GdssValue.event_options(timed, "pressed()"), {"repeat": 2}, "@repeat reads its count")
	t.check(t.validate_fixture(TIMES).is_empty(), "time literals pass the checker")
	t.check_eq(GdssValue.parse_time("1.5s"), 1.5, "seconds parse")
	t.check_eq(GdssValue.parse_time("250ms"), 0.25, "milliseconds parse")
	t.check_eq(GdssValue.parse_time("ms"), null, "a bare unit is not a time")
	t.check_eq(GdssValue.parse_time("0.4"), null, "a bare number is not a time literal")


func _check_errors(t: TC) -> void:
	var errors: Array[Array] = t.validate_fixture(INVALID)
	t.check(t.has_error_containing(errors, "@hold needs a time"), "@hold without a time is an error")
	t.check_eq(_count_containing(errors, "@hold needs a time"), 2, "@hold without a unit is an error")
	t.check(t.has_error_containing(errors, "@until_next takes no arguments"), "@until_next with arguments is an error")
	t.check(t.has_error_containing(errors, "@until_signal needs a signal name"), "@until_signal without a signal is an error")
	t.check(t.has_error_containing(errors, "Unknown annotation '@forever'"), "an unknown annotation is an error")
	t.check(t.has_error_containing(errors, "'on_show()' doesn't take annotations"), "visibility events reject annotations")
	t.check(t.has_error_containing(errors, "@repeat can't be combined"), "@repeat with a hold is an error")
	t.check(t.has_error_containing(errors, "@delay is used twice"), "a repeated annotation is an error")
	t.check(t.has_error_containing(errors, "@cooldown only works right before an event block"), "an annotation before a property is an error")
	t.check(t.has_error_containing(errors, "Hold modes are annotations now"), "the old hold syntax is an error")
	t.check(t.has_error_containing(errors, "expects a time like 0.2s or 200ms, got '2x'"), "a bad transition_time is an error")


func _check_holds(t: TC, button: Button) -> void:
	button.pressed.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, RED, "@hold applies the event block")
	await t.await_seconds(0.08)
	t.check_eq(button.modulate, RED, "@hold keeps the event block inside its time")
	await t.await_seconds(0.25)
	t.check_eq(button.modulate, Color.WHITE, "@hold releases after its time")
	button.resized.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, BLUE, "@until_next applies the event block")
	await t.await_seconds(0.25)
	t.check_eq(button.modulate, BLUE, "@until_next has no timeout")
	button.focus_entered.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, Color.WHITE, "@until_next releases on the next event")
	button.resized.emit()
	button.pressed.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, RED, "a new hold replaces the current one")
	button.disabled = true
	await t.await_frames(2)
	t.check_eq(button.modulate, RED, "a state change during @hold keeps the hold")
	await t.await_seconds(0.25)
	button.disabled = false
	await t.await_frames(2)


func _check_delay(t: TC, button: Button) -> void:
	button.mouse_entered.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, Color.WHITE, "@delay waits before playing")
	await t.await_seconds(0.15)
	t.check_eq(button.modulate, GREEN, "@delay plays after its time")
	button.toggled.emit(false)
	await t.await_frames(1)
	t.check_eq(button.modulate, GREEN, "@until_signal outlasts unrelated events")
	button.mouse_exited.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, Color.WHITE, "@until_signal releases on its signal")
	button.mouse_entered.emit()
	await t.await_seconds(0.03)
	button.mouse_exited.emit()
	await t.await_seconds(0.15)
	t.check_eq(button.modulate, Color.WHITE, "@until_signal cancels a pending @delay")


func _check_while_true(t: TC, button: Button) -> void:
	button.toggled.emit(true)
	await t.await_frames(1)
	t.check_eq(button.modulate, YELLOW, "@while_true holds on a true argument")
	await t.await_seconds(0.25)
	t.check_eq(button.modulate, YELLOW, "@while_true has no timeout")
	button.toggled.emit(false)
	await t.await_frames(1)
	t.check_eq(button.modulate, Color.WHITE, "@while_true releases on a false argument")


func _check_cooldown(t: TC, button: Button) -> void:
	button.item_rect_changed.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, CYAN, "@cooldown lets the first event through")
	await t.await_seconds(0.1)
	button.item_rect_changed.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, Color.WHITE, "@cooldown ignores events inside its time")
	await t.await_seconds(0.3)
	button.item_rect_changed.emit()
	await t.await_frames(1)
	t.check_eq(button.modulate, CYAN, "@cooldown lets events through after its time")
	await t.await_seconds(0.1)


func _count_containing(errors: Array[Array], text: String) -> int:
	var count: int = 0
	for error: Array in errors:
		if str(error.get(0)).contains(text):
			count += 1
	return count
