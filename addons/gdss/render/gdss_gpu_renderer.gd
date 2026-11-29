@tool
class_name GdssGpuRenderer
extends StyleBox

const _SHADOW_CORNER_SPILL: float = 0.4
const _NONE: Dictionary = {}
static var _shader: Shader = null
static var _blur_shader: Shader = null
static var _shared_materials: Dictionary[int, SharedMaterial] = {}
static var _memo_vals: Dictionary = {}
static var _memo_params: Dictionary = {}
static var _memo_key: int = 0
static var _memo_pad: Vector4 = Vector4.ZERO
static var _memo_generation: int = -1
static var _content_memo: Dictionary[int, Array] = {}
static var _content_generation: int = -1
static var _content_seen: Dictionary[int, bool] = {}
static var _anim_memo: Dictionary[int, Array] = {}
static var _anim_frame: int = -1
static var _anim_generation: int = -1

static var _params: Dictionary = _NONE
static var _direct: bool = false
static var _warned_clip: Dictionary[int, bool] = {}

var _gpu_item: RID = RID()
var _gpu_parent: RID = RID()
var _gpu_blur: bool = false
var _gpu_own: OwnMaterial = null
var _gpu_shared: SharedMaterial = null
var _gpu_bound: ShaderMaterial = null
var _gpu_quad: Rect2 = Rect2()
var _gpu_xform: Transform2D = Transform2D.IDENTITY
var _gpu_emitted: bool = false
var _gpu_visible: bool = true
var _gpu_fade: GdssTextureFade = null
var _gpu_revision: int = -1
var _gpu_rect: Rect2 = Rect2()
var _gpu_generation: int = -1


class SharedMaterial extends RefCounted:
	var material: ShaderMaterial = ShaderMaterial.new()
	var key: int
	var is_blur: bool
	var params: Dictionary
	var users: int = 0
	
	func _init(p_key: int, p_shader: Shader, p_is_blur: bool, p_params: Dictionary) -> void:
		key = p_key
		is_blur = p_is_blur
		params = p_params
		params.make_read_only()
		material.shader = p_shader
		for key: StringName in p_params:
			material.set_shader_parameter(key, p_params.get(key))


class OwnMaterial extends RefCounted:
	var material: ShaderMaterial = ShaderMaterial.new()
	var params: Dictionary = {}
	var users: int = 1
	var memo_hash: int = 0
	var memo_frame: int = -1
	
	func _init(p_shader: Shader) -> void:
		material.shader = p_shader


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	if _gpu_item.is_valid():
		RenderingServer.free_rid(_gpu_item)
	if _gpu_own != null:
		_gpu_own.users -= 1
	if _gpu_shared != null:
		_gpu_shared.users -= 1
		if _gpu_shared.users <= 0:
			_shared_materials.erase(_gpu_shared.key)


static func shared_material_count() -> int:
	return _shared_materials.size()


func gpu_params() -> Dictionary:
	if _gpu_own != null:
		return _gpu_own.params
	return _gpu_shared.params if _gpu_shared != null else _NONE


func _safe_redraw() -> void:
	emit_changed()


static func _get_shared_shader() -> Shader:
	if _shader == null:
		_shader = load("res://addons/gdss/render/shaders/gdss_panel.gdshader") as Shader
	return _shader


static func _get_blur_shader() -> Shader:
	if _blur_shader == null:
		_blur_shader = load("res://addons/gdss/render/shaders/gdss_blur.gdshader") as Shader
	return _blur_shader


func _gpu_ensure_item(to_canvas_item: RID, want_blur: bool = false) -> void:
	if not _gpu_item.is_valid():
		_gpu_item = RenderingServer.canvas_item_create()
		_gpu_blur = want_blur
		RenderingServer.canvas_item_set_draw_behind_parent(_gpu_item, true)
		_gpu_visible = true
		RenderingServer.canvas_item_set_copy_to_backbuffer(_gpu_item, want_blur, Rect2())
		_gpu_parent = RID()
		_gpu_bound = null
	elif _gpu_blur != want_blur:
		_gpu_blur = want_blur
		RenderingServer.canvas_item_set_copy_to_backbuffer(_gpu_item, want_blur, Rect2())
		_gpu_release_own()
	if _gpu_parent != to_canvas_item:
		RenderingServer.canvas_item_set_parent(_gpu_item, to_canvas_item)
		_gpu_parent = to_canvas_item


func _gpu_in_clip_group(node: Node) -> bool:
	while node:
		if node is CanvasGroup:
			return true
		if node is CanvasItem and node.clip_children != CanvasItem.CLIP_CHILDREN_DISABLED:
			return true
		node = node.get_parent()
	return false


func _free_gpu_ci() -> void:
	if _gpu_item.is_valid():
		RenderingServer.free_rid(_gpu_item)
		_gpu_item = RID()
		_gpu_parent = RID()
	_gpu_release_shared()
	_gpu_release_own()
	_gpu_bound = null
	_gpu_emitted = false


func _gpu_set_visible(visible: bool) -> void:
	if _gpu_visible == visible or not _gpu_item.is_valid():
		return
	_gpu_visible = visible
	RenderingServer.canvas_item_set_visible(_gpu_item, visible)


func _gpu_set_param(key: StringName, value: Variant) -> void:
	if _direct:
		if _params.has(key):
			var current: Variant = _params.get(key)
			if typeof(current) == typeof(value) and current == value:
				return
		_params.set(key, value)
		_gpu_own.material.set_shader_parameter(key, value)
		return
	_params.set(key, value)


func _gpu_begin_direct() -> void:
	_gpu_release_shared()
	_params = _gpu_exclusive_own().params
	_direct = true


func _gpu_exclusive_own() -> OwnMaterial:
	if _gpu_own != null and _gpu_own.users > 1:
		_gpu_release_own()
	if _gpu_own == null:
		_gpu_own = OwnMaterial.new(_shader_for(_gpu_blur))
	elif _gpu_own.memo_hash != 0:
		if _gpu_own.memo_frame == _anim_frame:
			_anim_memo.erase(_gpu_own.memo_hash)
		_gpu_own.memo_hash = 0
	return _gpu_own


func _gpu_release_own() -> void:
	if _gpu_own == null:
		return
	_gpu_own.users -= 1
	if _gpu_own.users <= 0 and _gpu_own.memo_hash != 0 and _gpu_own.memo_frame == _anim_frame:
		_anim_memo.erase(_gpu_own.memo_hash)
	_gpu_own = null


func _gpu_join(own: OwnMaterial) -> void:
	_gpu_release_shared()
	if _gpu_own != own:
		_gpu_release_own()
		_gpu_own = own
		own.users += 1
	_params = own.params
	_gpu_bind(own.material)


func _gpu_commit(animating: bool) -> void:
	if _direct:
		_direct = false
		_gpu_bind(_gpu_own.material)
		return
	if animating or not _gpu_use_shared():
		_gpu_use_private()


func _gpu_use_shared() -> bool:
	return _gpu_use_shared_key(hash([_gpu_blur, _params]))


func _gpu_use_shared_key(key: int) -> bool:
	if _gpu_shared != null and _gpu_shared.key == key:
		_params = _gpu_shared.params
		_gpu_bind(_gpu_shared.material)
		return true
	var shared: SharedMaterial = _shared_materials.get(key)
	if shared != null and (shared.is_blur != _gpu_blur or (not is_same(shared.params, _params) and shared.params != _params)):
		return false
	if shared == null:
		shared = SharedMaterial.new(key, _shader_for(_gpu_blur), _gpu_blur, _params)
		_shared_materials.set(key, shared)
	shared.users += 1
	_gpu_release_shared()
	_gpu_shared = shared
	_params = shared.params
	_gpu_release_own()
	_gpu_bind(shared.material)
	return true


func _gpu_use_private() -> void:
	_gpu_release_shared()
	var own: OwnMaterial = _gpu_exclusive_own()
	for key: StringName in _params:
		var value: Variant = _params.get(key)
		if not own.params.has(key) or own.params.get(key) != value:
			own.params.set(key, value)
			own.material.set_shader_parameter(key, value)
	_gpu_bind(own.material)


func _gpu_release_shared() -> void:
	if _gpu_shared == null:
		return
	_gpu_shared.users -= 1
	if _gpu_shared.users <= 0:
		_shared_materials.erase(_gpu_shared.key)
	_gpu_shared = null


func _gpu_bind(material: ShaderMaterial) -> void:
	if _gpu_bound == material:
		return
	_gpu_bound = material
	RenderingServer.canvas_item_set_material(_gpu_item, material.get_rid())


static func _shader_for(blur: bool) -> Shader:
	return _get_blur_shader() if blur else _get_shared_shader()


func _gpu_is_current(to_canvas_item: RID, rect: Rect2, revision: int) -> bool:
	return _gpu_emitted and _gpu_parent == to_canvas_item and revision == _gpu_revision and rect == _gpu_rect \
		and _gpu_generation == GDSS._redraw_generation and (_gpu_fade == null or _gpu_fade.tween == null)


func _gpu_draw(to_canvas_item: RID, rect: Rect2, vals: Dictionary, node: Node, fade_duration: Variant, revision: int, animating: bool = false) -> void:
	_gpu_revision = revision
	_gpu_rect = rect
	_gpu_generation = GDSS._redraw_generation
	if not animating and _gpu_fade == null and _memo_generation == _gpu_generation and is_same(vals, _memo_vals):
		_gpu_ensure_item(to_canvas_item, false)
		_params = _memo_params
		if _gpu_use_shared_key(_memo_key):
			_gpu_emit_quad(rect, vals, _memo_pad)
			return
	var anim_hash: int = 0
	if animating and _gpu_fade == null and _gpu_is_plain(vals):
		var frame: int = Engine.get_process_frames()
		if _anim_frame != frame or _anim_generation != _gpu_generation:
			_anim_memo.clear()
			_anim_frame = frame
			_anim_generation = _gpu_generation
		anim_hash = hash(vals)
		var in_step: Array = _anim_memo.get(anim_hash, [])
		if not in_step.is_empty() and in_step.get(0) == vals:
			_gpu_ensure_item(to_canvas_item, false)
			_gpu_join(in_step.get(1))
			_gpu_emit_quad(rect, vals, in_step.get(2))
			return
	var content_hash: int = 0
	if not animating and _gpu_fade == null and not vals.is_read_only() and _gpu_is_plain(vals):
		if _content_generation != _gpu_generation:
			_content_memo.clear()
			_content_seen.clear()
			_content_generation = _gpu_generation
		content_hash = hash(vals)
		var hit: Array = _content_memo.get(content_hash, [])
		if not hit.is_empty() and hit.get(0) == vals:
			_gpu_ensure_item(to_canvas_item, false)
			_params = hit.get(1)
			if _gpu_use_shared_key(hit.get(2)):
				_gpu_emit_quad(rect, vals, hit.get(3))
				return
	_params = _NONE if animating else {}
	var bg: Variant = at_blur_quality(vals.get("bg_color", Color.TRANSPARENT))
	var border_raw: Variant = vals.get("border_color", Color.TRANSPARENT)
	var border_src: Variant = at_blur_quality(GdssRenderer.border_base(border_raw))
	var border_sides: Array = GdssRenderer.border_side_colors(border_raw)
	var has_blur: bool = bg is GdssBlur or border_src is GdssBlur
	var want_blur: bool = has_blur
	if want_blur and _gpu_in_clip_group(node):
		want_blur = false
		if not _warned_clip.has(node.get_instance_id()):
			_warned_clip.set(node.get_instance_id(), true)
			push_warning("[GDSS] Blur disabled on %s: a clip_children or CanvasGroup ancestor renders its children into the backbuffer, so the engine binds a solid white screen texture and the blur would draw pure white. Mask without a clip group to keep the blur." % node)
	_gpu_ensure_item(to_canvas_item, want_blur)
	if animating:
		_gpu_begin_direct()
	var shadow: Vector4 = Vector4(vals.get("shadow", Vector4i.ZERO))
	var shadow_offset: Vector2 = vals.get("shadow_offset", Vector2.ZERO)
	var pad: Vector4 = Vector4.ZERO
	if GdssRenderer.max_side(shadow) > 0.5:
		var spill_x: float = maxf(shadow.z, shadow.w) * _SHADOW_CORNER_SPILL
		var spill_y: float = maxf(shadow.x, shadow.y) * _SHADOW_CORNER_SPILL
		pad = Vector4(
			maxf(shadow.x, spill_x) + maxf(-shadow_offset.x, 0.0) + 2.0,
			maxf(shadow.y, spill_x) + maxf(shadow_offset.x, 0.0) + 2.0,
			maxf(shadow.z, spill_y) + maxf(-shadow_offset.y, 0.0) + 2.0,
			maxf(shadow.w, spill_y) + maxf(shadow_offset.y, 0.0) + 2.0,
		)
	var anti_aliasing: bool = vals.get("anti_aliasing", true)
	_gpu_set_param(&"u_pad", pad)
	_gpu_set_param(&"u_corner_radius", Vector4(vals.get("corner_radius", Vector4i.ZERO)))
	_gpu_set_param(&"u_border_widths", Vector4(vals.get("border", Vector4i.ZERO)))
	_gpu_set_param(&"u_shadow", shadow)
	_gpu_set_param(&"u_aa", 1.0 if anti_aliasing else 0.0)
	var clip_src: Variant = vals.get("clip_path")
	if clip_src is GdssClipPath:
		var clip_path: GdssClipPath = clip_src
		_gpu_set_param(&"u_clip_count", clip_path.count())
		_gpu_set_param(&"u_clip", clip_path.padded())
	else:
		_gpu_set_param(&"u_clip_count", 0)
	_gpu_set_param(&"u_shadow_blur", float(vals.get("shadow_blur", -1.0)))
	_gpu_set_param(&"u_shadow_offset", shadow_offset)
	var shadow_src: Variant = vals.get("shadow_color", GdssRenderer.DEFAULT_SHADOW_COLOR)
	_gpu_set_param(&"u_shadow_color", shadow_src if shadow_src is Color else GdssRenderer.DEFAULT_SHADOW_COLOR)
	if not _gpu_push_texture_fill(vals, bg, fade_duration, node):
		_gpu_push_fill(bg)
	_gpu_push_border(border_src, border_sides)
	_gpu_commit(animating or (_gpu_fade != null and _gpu_fade.tween != null))
	if not animating and bg is Color and border_src is Color and not clip_src is GdssClipPath and _gpu_fade == null and vals.is_read_only() and _gpu_shared != null:
		_memo_vals = vals
		_memo_params = _gpu_shared.params
		_memo_key = _gpu_shared.key
		_memo_pad = pad
		_memo_generation = _gpu_generation
	elif anim_hash != 0 and _gpu_own != null and _gpu_own.users == 1:
		_gpu_own.memo_hash = anim_hash
		_gpu_own.memo_frame = _anim_frame
		_anim_memo.set(anim_hash, [vals.duplicate(), _gpu_own, pad])
	elif content_hash != 0 and _gpu_shared != null:
		if not _content_seen.has(content_hash):
			if _content_seen.size() >= 4096:
				_content_seen.clear()
			_content_seen.set(content_hash, true)
		else:
			if _content_memo.size() >= 256:
				_content_memo.clear()
				_content_seen.clear()
			_content_memo.set(content_hash, [vals.duplicate(), _gpu_shared.params, _gpu_shared.key, pad])
	_gpu_emit_quad(rect, vals, pad)


static func _gpu_is_plain(vals: Dictionary) -> bool:
	var border: Variant = vals.get("border_color")
	return vals.get("bg_color") is Color and (border == null or border is Color) and vals.get("bg_texture") == null and not vals.get("clip_path") is GdssClipPath


func _gpu_emit_quad(rect: Rect2, vals: Dictionary, pad: Vector4) -> void:
	var quad: Rect2 = rect.grow_individual(pad.x, pad.z, pad.y, pad.w)
	var xform: Transform2D = GdssRenderer.skew_transform(rect, vals.get("skew_x", 0.0), vals.get("skew_y", 0.0))
	if not _gpu_emitted or quad != _gpu_quad or xform != _gpu_xform:
		_gpu_quad = quad
		_gpu_xform = xform
		_gpu_emitted = true
		var half: Vector2 = quad.size * 0.5
		RenderingServer.canvas_item_clear(_gpu_item)
		RenderingServer.canvas_item_set_transform(_gpu_item, xform)
		RenderingServer.canvas_item_add_primitive(_gpu_item,
			PackedVector2Array([quad.position, Vector2(quad.end.x, quad.position.y), quad.end, Vector2(quad.position.x, quad.end.y)]),
			PackedColorArray([Color.WHITE]),
			PackedVector2Array([-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)]),
			RID())


static func at_blur_quality(value: Variant) -> Variant:
	if not value is GdssBlur:
		return value
	match GDSS.blur_quality:
		GDSS.BlurQuality.OFF:
			return (value as GdssBlur).tint
		GDSS.BlurQuality.LOW:
			return (value as GdssBlur).to_plain()
	return value


func _gpu_push_texture_fill(vals: Dictionary, bg: Variant, duration: Variant, node: Node) -> bool:
	var src: Variant = vals.get("bg_texture")
	if not (src is GdssTexture or src is Texture2D):
		src = bg
	var target: Texture2D = null
	var aspect: bool = false
	var natural: bool = false
	var nearest: bool = false
	if src is GdssTexture:
		var wrapped: GdssTexture = src
		target = wrapped.texture
		aspect = wrapped.preserve_aspect
		natural = wrapped.repeat
		nearest = wrapped.is_nearest()
	elif src is Texture2D:
		target = src
	var texture: Texture2D = _gpu_fade_to(target, duration, node)
	if texture == null:
		return false
	var tint: Variant = vals.get("bg_tint", Color.WHITE)
	var scroll: Variant = vals.get("bg_scroll", Vector2.ZERO)
	var scale: Variant = vals.get("bg_texture_scale", Vector2.ZERO)
	if not scroll is Vector2:
		scroll = Vector2.ZERO
	if not scale is Vector2:
		scale = Vector2.ZERO
	var repeat: bool = natural or scroll != Vector2.ZERO or scale != Vector2.ZERO
	_gpu_set_param(&"u_fill_mode", 3)
	_gpu_set_param(&"u_tex", null if nearest else texture)
	_gpu_set_param(&"u_tex_nearest", texture if nearest else null)
	_gpu_set_param(&"u_fill_nearest", 1.0 if nearest else 0.0)
	_gpu_set_param(&"u_fill_repeat", 1.0 if repeat else 0.0)
	_gpu_set_param(&"u_fill_natural", 1.0 if natural else 0.0)
	_gpu_set_param(&"u_fill_fade", _gpu_fade.value)
	_gpu_set_param(&"u_fill_tint", tint if tint is Color else Color.WHITE)
	_gpu_set_param(&"u_fill_scroll", scroll)
	_gpu_set_param(&"u_fill_scale", scale)
	_gpu_set_param(&"u_fill_aspect", 1.0 if aspect else 0.0)
	_gpu_set_param(&"u_fill_a", bg if bg is Color else Color.TRANSPARENT)
	return true


func _gpu_fade_to(target: Texture2D, duration: Variant, node: Node) -> Texture2D:
	if _gpu_fade == null:
		if target == null:
			return null
		_gpu_fade = GdssTextureFade.new()
	var texture: Texture2D = _gpu_fade.texture
	if target != _gpu_fade.target:
		texture = _gpu_fade.fade_to(target, (duration as Callable).call() if duration is Callable else float(duration), node, _safe_redraw)
	if texture == null and _gpu_fade.tween == null:
		_gpu_fade = null
	return texture


func _gpu_push_fill(bg: Variant) -> void:
	if bg is GdssGradient:
		var grad: GdssGradient = bg as GdssGradient
		_gpu_set_param(&"u_fill_a", grad.color_a)
		_gpu_set_param(&"u_fill_b", grad.color_b)
		_gpu_set_param(&"u_grad_offsets", grad.offsets)
		_gpu_set_param(&"u_grad_p0", grad.p0)
		_gpu_set_param(&"u_grad_p1", grad.p1)
		_gpu_set_param(&"u_fill_mode", grad.mode)
	elif bg is GdssBlur:
		var blur: GdssBlur = bg as GdssBlur
		_gpu_set_param(&"u_fill_a", blur.tint)
		_gpu_set_param(&"u_fill_glass", Vector4(blur.strength, blur.refraction, blur.highlight, blur.saturation))
		if blur.strength_end != blur.strength:
			_gpu_set_param(&"u_fill_mode", 5)
			_gpu_set_param(&"u_fill_glass2", Vector4(blur.strength_end, blur.refraction, blur.highlight, blur.saturation))
			_gpu_set_param(&"u_grad_offsets", blur.grad_offsets)
			_gpu_set_param(&"u_grad_p0", blur.grad_p0)
			_gpu_set_param(&"u_grad_p1", blur.grad_p1)
		else:
			_gpu_set_param(&"u_fill_mode", 4)
	elif bg is Color:
		_gpu_set_param(&"u_fill_mode", 0)
		_gpu_set_param(&"u_fill_a", bg as Color)
	else:
		_gpu_set_param(&"u_fill_mode", 0)
		_gpu_set_param(&"u_fill_a", Color.TRANSPARENT)


func _gpu_push_border(border_src: Variant, border_sides: Array) -> void:
	if not border_sides.is_empty():
		_gpu_set_param(&"u_border_mode", 4)
		_gpu_set_param(&"u_border_left", border_sides.get(0))
		_gpu_set_param(&"u_border_right", border_sides.get(1))
		_gpu_set_param(&"u_border_top", border_sides.get(2))
		_gpu_set_param(&"u_border_bottom", border_sides.get(3))
		return
	if border_src is GdssGradient:
		var grad: GdssGradient = border_src as GdssGradient
		_gpu_set_param(&"u_border_mode", 1)
		_gpu_set_param(&"u_border_a", grad.color_a)
		_gpu_set_param(&"u_border_b", grad.color_b)
		_gpu_set_param(&"u_border_p0", grad.p0)
		_gpu_set_param(&"u_border_p1", grad.p1)
	elif border_src is GdssBlur:
		var blur: GdssBlur = border_src as GdssBlur
		_gpu_set_param(&"u_border_a", blur.tint)
		_gpu_set_param(&"u_border_glass", Vector4(blur.strength, blur.refraction, blur.highlight, blur.saturation))
		if blur.strength_end != blur.strength:
			_gpu_set_param(&"u_border_mode", 3)
			_gpu_set_param(&"u_border_glass2", Vector4(blur.strength_end, blur.refraction, blur.highlight, blur.saturation))
			_gpu_set_param(&"u_border_p0", blur.grad_p0)
			_gpu_set_param(&"u_border_p1", blur.grad_p1)
		else:
			_gpu_set_param(&"u_border_mode", 2)
	elif border_src is Color:
		_gpu_set_param(&"u_border_mode", 0)
		_gpu_set_param(&"u_border_a", border_src as Color)
	else:
		_gpu_set_param(&"u_border_mode", 0)
		_gpu_set_param(&"u_border_a", Color.TRANSPARENT)
