extends RefCounted


const TC: GDScript = preload("res://tests/gdss_test_context.gd")

const FIXTURE: String = """
HSlider {
	:grabber_area {
		bg_color: "#ff0000"
		expand_top: 3
		expand_bottom: 3
	}
	:grabber_area_highlight {
		bg_color: "#00ff00"
		expand_top: 3
		expand_bottom: 3
	}
}
"""


func run(t: TC) -> void:
	t.apply_fixture(FIXTURE)
	var slider: HSlider = HSlider.new()
	slider.size = Vector2(200, 20)
	slider.value = 30
	t.add_styled(slider)
	await t.await_frames(2)
	var area: GdssStylebox = slider.get_theme_stylebox("grabber_area") as GdssStylebox
	var highlight: GdssStylebox = slider.get_theme_stylebox("grabber_area_highlight") as GdssStylebox
	t.check(_shown(area), "the grabber area draws while idle")
	slider.grab_focus()
	slider.value = 60
	await t.await_frames(2)
	t.check(_shown(highlight), "the highlight draws while focused")
	t.check(not _shown(area), "the undrawn grabber area quad hides while highlighted")
	slider.release_focus()
	slider.value = 80
	await t.await_frames(2)
	t.check(_shown(area), "the grabber area shows again once unfocused")
	t.check(not _shown(highlight), "the stale highlight quad hides once unfocused")
	slider.free()


func _shown(stylebox: GdssStylebox) -> bool:
	return stylebox._gpu != null and stylebox._gpu.canvas_item.is_valid() and stylebox._gpu._visible
