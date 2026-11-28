@tool
extends PanelContainer

signal flagged
signal dismissed(row: PanelContainer)

@export_enum("info", "warning", "error") var kind: String = "info":
	set(value):
		kind = value
		_refresh()
@export var title: String = "":
	set(value):
		title = value
		_refresh()
@export var detail: String = "":
	set(value):
		detail = value
		_refresh()
@export var kind_label: Label
@export var title_label: Label
@export var detail_label: Label
@export var dismiss_button: Button


func _ready() -> void:
	_refresh()
	if not Engine.is_editor_hint():
		dismiss_button.pressed.connect(_on_dismiss_pressed)


func dismiss() -> void:
	if not dismiss_button.disabled:
		dismiss_button.pressed.emit()


func matches(query: String) -> bool:
	return query.is_empty() or title.to_lower().contains(query) or detail.to_lower().contains(query)


func _refresh() -> void:
	if not is_node_ready():
		return
	var pill: String = {"info": "Pill", "warning": "PillWarn", "error": "PillBad"}.get(kind, "Pill")
	if not GDSS.has_class(kind_label, pill):
		GDSS.set_classes(kind_label, PackedStringArray([pill]))
	kind_label.text = kind.capitalize()
	title_label.text = title
	detail_label.text = detail


func _on_dismiss_pressed() -> void:
	dismiss_button.text = "Done"
	dismiss_button.disabled = true
	dismissed.emit(self)
