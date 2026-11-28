extends Control

const DESIGN_SIZE: Vector2 = Vector2(1280, 820)
const BENCHMARK_SCENE: String = "res://benchmark/gdss_benchmark.tscn"
const KINDS: PackedStringArray = ["info", "warning", "error"]
const STATES: PackedStringArray = ["one", "two", "three"]
const WHEEL_STEP: float = 40.0
const PAN_STEP: float = 24.0

@export var scroll: ScrollContainer
@export var scheme_button: Button
@export var randomize_button: Button
@export var slider: HSlider
@export var slider_value: Label
@export var progress: ProgressBar
@export var blur_pane: PanelContainer
@export var blur_slider: HSlider
@export var blur_value: Label
@export var refraction_pane: PanelContainer
@export var refraction_slider: HSlider
@export var refraction_value: Label
@export var state_tabs: TabBar
@export var state_swatch: PanelContainer
@export var state_label: Label
@export var search: LineEdit
@export var add_item_button: Button
@export var dismiss_all_button: Button
@export var list: VBoxContainer
@export var bench_data: JSON
@export var bench_tabs: TabBar
@export var bench_title: Label
@export var bench_bars: Array[Panel]
@export var bench_values: Array[Label]
@export var replay_button: Button
@export var benchmark_button: Button
@export var modal: Panel
@export var modal_cancel: Button
@export var modal_confirm: Button
@export var toast: PanelContainer
@export var toast_label: Label
@export var row_scene: PackedScene

var _dark: bool = true
var _next_item: int = 4
var _toast_id: int = 0
var _metrics: Array = []
var _metric: int = 0
var _bench_tween: Tween = null


func _ready() -> void:
	var screen_scale: float = DisplayServer.screen_get_scale()
	get_window().content_scale_factor = screen_scale
	get_window().gui_embed_subwindows = true
	get_window().size = Vector2i((DESIGN_SIZE * screen_scale).min(Vector2(DisplayServer.screen_get_usable_rect().size) * 0.94))
	get_window().move_to_center()
	GDSS.set_scheme("dark")
	scroll.gui_input.connect(_on_scroll_input)
	scheme_button.pressed.connect(_on_switch_pressed)
	randomize_button.pressed.connect(_on_randomize_pressed)
	slider.value_changed.connect(_on_slider_changed)
	blur_slider.value_changed.connect(_on_blur_changed)
	refraction_slider.value_changed.connect(_on_refraction_changed)
	state_tabs.tab_changed.connect(_set_swatch_state)
	search.text_changed.connect(_filter_list)
	search.text_submitted.connect(_on_search_submitted)
	add_item_button.pressed.connect(_add_item)
	dismiss_all_button.pressed.connect(_dismiss_all)
	for row: Node in list.get_children():
		row.connect(&"dismissed", _on_row_dismissed)
	replay_button.pressed.connect(_animate_benchmark)
	benchmark_button.pressed.connect(GDSS.show.bind(modal))
	modal_cancel.pressed.connect(GDSS.hide.bind(modal))
	modal_confirm.pressed.connect(_run_benchmark)
	_on_slider_changed(slider.value)
	_on_blur_changed(blur_slider.value)
	_on_refraction_changed(refraction_slider.value)
	_setup_benchmark()


func _on_scroll_input(event: InputEvent) -> void:
	var bar: VScrollBar = scroll.get_v_scroll_bar()
	if event is InputEventPanGesture:
		bar.value += (event as InputEventPanGesture).delta.y * PAN_STEP
		scroll.accept_event()
	elif event is InputEventMouseButton and event.is_pressed():
		var button: InputEventMouseButton = event
		if button.button_index == MOUSE_BUTTON_WHEEL_UP or button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			bar.value += WHEEL_STEP * button.factor * (-1.0 if button.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0)
			scroll.accept_event()


func _on_switch_pressed() -> void:
	_dark = not _dark
	scheme_button.text = "Switch to light" if _dark else "Switch to dark"
	GDSS.set_scheme("dark" if _dark else "light2", 0.25)


func _on_randomize_pressed() -> void:
	var to: Color = Color.from_hsv(randf(), 0.65, 0.95)
	GDSS.tween_global_vars({"accent": to, "accent_dark": to.darkened(0.25)}, 0.35)


func _run_benchmark() -> void:
	get_tree().root.set_meta(&"gdss_return_scene", scene_file_path)
	get_tree().change_scene_to_file(BENCHMARK_SCENE)


func _setup_benchmark() -> void:
	var data: Dictionary = bench_data.data
	var versions: Array = data.get("versions")
	var previous: Dictionary = versions.get(versions.size() - 2)
	var current: Dictionary = versions.back()
	_metrics = (data.get("metrics") as Array).duplicate()
	_metrics.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _gain(a, previous, current) > _gain(b, previous, current))
	bench_tabs.clear_tabs()
	for metric: Dictionary in _metrics:
		bench_tabs.add_tab(metric.get("short"))
	bench_tabs.tab_changed.connect(_show_metric)
	_show_metric(0)
	_animate_benchmark()


func _gain(metric: Dictionary, previous: Dictionary, current: Dictionary) -> float:
	return float(previous.get(metric.get("key"))) / float(current.get(metric.get("key")))


func _show_metric(index: int) -> void:
	_metric = index
	var data: Dictionary = bench_data.data
	var versions: Array = data.get("versions")
	var metric: Dictionary = _metrics.get(index)
	var key: String = metric.get("key")
	var unit: String = metric.get("unit")
	var peak: float = 0.0
	for version: Dictionary in versions:
		peak = maxf(peak, float(version.get(key)))
	bench_title.text = metric.get("label")
	_kill_bench_tween()
	_bench_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	for i: int in bench_bars.size():
		var value: float = float((versions.get(i) as Dictionary).get(key))
		bench_values.get(i).text = "%.1f %s" % [value, unit]
		bench_bars.get(i).set_meta(&"ratio", value / peak)
		_bench_tween.tween_property(bench_bars.get(i), "anchor_right", value / peak, 0.45)


func _animate_benchmark() -> void:
	_kill_bench_tween()
	_bench_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	for i: int in bench_bars.size():
		var bar: Panel = bench_bars.get(i)
		bar.anchor_right = 0.0
		_bench_tween.tween_property(bar, "anchor_right", float(bar.get_meta(&"ratio", 1.0)), 0.8).set_delay(0.1 + i * 0.08)


func _kill_bench_tween() -> void:
	if _bench_tween != null:
		_bench_tween.kill()


func _on_slider_changed(value: float) -> void:
	slider_value.text = "%d" % value
	create_tween().set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT).tween_property(progress, "value", value, 0.3)


func _on_blur_changed(value: float) -> void:
	GDSS.set_instance_var(blur_pane, "glass_strength", value)
	GDSS.set_instance_var(refraction_pane, "glass_strength", value)
	blur_value.text = "%.1f" % value


func _on_refraction_changed(value: float) -> void:
	GDSS.set_instance_var(refraction_pane, "refraction", value)
	refraction_value.text = "%.2f" % value


func _set_swatch_state(index: int) -> void:
	GDSS.set_state(state_swatch, STATES.get(index))
	state_label.text = "GDSS.set_state(swatch, \"%s\")" % STATES.get(index)


func _filter_list(query: String) -> void:
	var needle: String = query.strip_edges().to_lower()
	for row: Node in list.get_children():
		(row as Control).visible = row.call(&"matches", needle)


func _on_search_submitted(query: String) -> void:
	for row: Node in list.get_children():
		if (row as Control).visible:
			return
	search.emit_signal(&"no_match")
	_show_toast("Nothing matches \"%s\"" % query.strip_edges())


func _add_item() -> void:
	var kind: String = KINDS.get(_next_item % KINDS.size())
	var row: PanelContainer = row_scene.instantiate()
	row.name = "Item%d" % _next_item
	row.set("kind", kind)
	row.set("title", "Item %d" % _next_item)
	row.set("detail", "%s example" % kind.capitalize())
	_next_item += 1
	row.visible = false
	row.connect(&"dismissed", _on_row_dismissed)
	list.add_child(row)
	list.move_child(row, 0)
	GDSS.show(row)
	if kind == "error":
		await get_tree().process_frame
		row.emit_signal(&"flagged")


func _on_row_dismissed(row: PanelContainer) -> void:
	await get_tree().create_timer(0.65).timeout
	GDSS.hide(row)
	await get_tree().create_timer(0.3).timeout
	row.queue_free()


func _dismiss_all() -> void:
	for row: Node in list.get_children():
		row.call(&"dismiss")
		await get_tree().create_timer(0.08).timeout


func _show_toast(text: String) -> void:
	_toast_id += 1
	var id: int = _toast_id
	toast_label.text = text
	toast.reset_size()
	if not toast.visible:
		GDSS.show(toast)
	await get_tree().create_timer(2.5).timeout
	if id == _toast_id:
		GDSS.hide(toast)
