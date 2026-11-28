extends SceneTree

const NODES: int = 1000
const RUNS: int = 5
const TWEEN_SECONDS: float = 0.25


func _initialize() -> void:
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
	for r: int in RUNS + 1:
		var t0: int = Time.get_ticks_usec()
		GDSS.set_scheme("light" if r % 2 == 0 else "dark")
		await process_frame
		var scheme_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(4)
		t0 = Time.get_ticks_usec()
		GDSS.set_global_var("accent", Color.from_hsv(r * 0.17, 0.6, 0.9))
		await process_frame
		var var_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(4)
		if r > 0:
			scheme.append(scheme_ms)
			global_var.append(var_ms)
	var instance: PackedFloat64Array = []
	var tween_frame: PackedFloat64Array = []
	for r: int in RUNS + 1:
		var t0: int = Time.get_ticks_usec()
		for button: Node in kept.get_children():
			GDSS.set_instance_var(button, "glow", 0.2 + (r % 2) * 0.4)
		await process_frame
		var instance_ms: float = (Time.get_ticks_usec() - t0) / 1000.0
		await _frames(4)
		GDSS.set_scheme("light" if r % 2 == 0 else "dark", TWEEN_SECONDS)
		t0 = Time.get_ticks_usec()
		var frames: int = 0
		while Time.get_ticks_usec() - t0 < TWEEN_SECONDS * 1000000.0:
			await process_frame
			frames += 1
		var frame_ms: float = (Time.get_ticks_usec() - t0) / 1000.0 / maxi(frames, 1)
		await _frames(4)
		if r > 0:
			instance.append(instance_ms)
			tween_frame.append(frame_ms)
	print("GDSS_PROBE ", JSON.stringify({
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


func _build() -> Control:
	var host: Control = Control.new()
	host.set_meta(GDSS.MODE_META, GDSS.GdssMode.ENABLE)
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
