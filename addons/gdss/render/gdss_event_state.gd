@tool
class_name GdssEventState
extends RefCounted

var held: String = ""
var hold_next: bool = false
var hold_id: int = 0
var hold_signal: StringName = &""
var hold_release: Callable = Callable()
var delay_id: int = 0
var delay_event: String = ""
var delay_signal: StringName = &""
var delay_cancel: Callable = Callable()
var ready_at: Dictionary = {}
var callables: Dictionary = {}
var self_toggle: bool = false
var last_visible: bool = true
var exiting: bool = false
var exit_id: int = 0
