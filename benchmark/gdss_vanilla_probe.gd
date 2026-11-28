extends SceneTree

const NODES: int = 1000
const RUNS: int = 5
const TWEEN_SECONDS: float = 0.25

var _normal: StyleBoxFlat
var _themes: Array[Theme] = []


func _initialize() -> void:
	_themes.append(_make_theme(Color("#3b82f6"), Color.WHITE))
	_themes.append(_make_theme(Color("#2563eb"), Color("#0f111a")))
	_normal = _themes.front().get_stylebox(&"normal", &"Button")
	_run.call_deferred()


func _run() -> void:
	await _frames(10)
	var add: PackedFloat64Array = []
	var state: PackedFloat64Array = []
	var teardown: PackedFloat64Array = []
	for r: int in RUNS + 1:
		var host: Control = _build()
		var t0: int = Time.get_ticks_usec()
		root.add_child(host)
		await process_frame
		var add_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(6)
		t0 = Time.get_ticks_usec()
		for button: Node in host.get_children():
			(button as Button).disabled = true
		await process_frame
		var state_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(6)
		t0 = Time.get_ticks_usec()
		host.free()
		var free_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(6)
		if r > 0:
			add.append(add_ms)
			state.append(state_ms)
			teardown.append(free_ms)
	await _frames(10)
	var m0: float = Performance.get_monitor(Performance.MEMORY_STATIC)
	var kept: Control = _build()
	root.add_child(kept)
	await _frames(10)
	var memory_kib: float = (Performance.get_monitor(Performance.MEMORY_STATIC) - m0) / 1024.0 / NODES
	var scheme: PackedFloat64Array = []
	var global_var: PackedFloat64Array = []
	var instance: PackedFloat64Array = []
	var tween_frame: PackedFloat64Array = []
	for r: int in RUNS + 1:
		var t0: int = Time.get_ticks_usec()
		kept.theme = _themes.back()
		await process_frame
		var scheme_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(4)
		kept.theme = _themes.front()
		await _frames(4)
		t0 = Time.get_ticks_usec()
		_normal.bg_color = Color.from_hsv(r * 0.17, 0.6, 0.9)
		await process_frame
		var var_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(4)
		t0 = Time.get_ticks_usec()
		for button: Node in kept.get_children():
			var own: StyleBoxFlat = _normal.duplicate()
			own.border_color = Color(1, 1, 1, 0.2 + (r % 2) * 0.4)
			(button as Button).add_theme_stylebox_override(&"normal", own)
		await process_frame
		var instance_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(4)
		for button: Node in kept.get_children():
			(button as Button).remove_theme_stylebox_override(&"normal")
		await _frames(4)
		var theme: Theme = _themes.front()
		var text_from: Color = theme.get_color(&"font_color", &"Button")
		var text_to: Color = Color("#0f111a") if r % 2 == 0 else Color.WHITE
		var tween: Tween = create_tween().set_parallel(true)
		tween.tween_property(_normal, "bg_color", Color.from_hsv(r * 0.29, 0.6, 0.9), TWEEN_SECONDS)
		tween.tween_method(func(c: Color) -> void: theme.set_color(&"font_color", &"Button", c), text_from, text_to, TWEEN_SECONDS)
		t0 = Time.get_ticks_usec()
		var frames: int = 0
		while Time.get_ticks_usec() - t0 < TWEEN_SECONDS * 1000000.0:
			await process_frame
			frames += 1
		var frame_ms: float = (Time.get_ticks_usec() - t0) / 1000.0 / maxi(frames, 1)
		await _frames(4)
		if r > 0:
			scheme.append(scheme_ms)
			global_var.append(var_ms)
			instance.append(instance_ms)
			tween_frame.append(frame_ms)
	print("VANILLA_PROBE ", JSON.stringify({
		"instance_var_ms": _best(instance),
		"tween_frame_ms": _best(tween_frame),
		"add_ms": _best(add),
		"state_ms": _best(state),
		"scheme_ms": _best(scheme),
		"global_var_ms": _best(global_var),
		"teardown_ms": _best(teardown),
		"memory_kib": memory_kib,
	}))
	quit()


func _make_theme(accent: Color, text: Color) -> Theme:
	var theme: Theme = Theme.new()
	for state: Array in [[&"normal", accent], [&"hover", accent.lightened(0.08)], [&"pressed", accent.darkened(0.1)], [&"disabled", accent.darkened(0.3)], [&"focus", Color.TRANSPARENT]]:
		var box: StyleBoxFlat = StyleBoxFlat.new()
		box.bg_color = state.get(1)
		box.border_color = Color(text, 0.0)
		box.set_border_width_all(1)
		box.set_corner_radius_all(12)
		box.content_margin_left = 14
		box.content_margin_right = 14
		box.content_margin_top = 9
		box.content_margin_bottom = 9
		theme.set_stylebox(state.get(0), &"Button", box)
	theme.set_color(&"font_color", &"Button", text)
	return theme


func _build() -> Control:
	var host: Control = Control.new()
	host.theme = _themes.front()
	for i: int in NODES:
		var button: Button = Button.new()
		button.text = "Button %d" % i
		host.add_child(button)
	return host


func _best(samples: PackedFloat64Array) -> float:
	var sorted: PackedFloat64Array = samples.duplicate()
	sorted.sort()
	return sorted.get(0)


func _frames(count: int) -> void:
	for i: int in count:
		await process_frame
