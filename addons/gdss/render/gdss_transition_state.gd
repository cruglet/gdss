@tool
class_name GdssTransitionState
extends RefCounted

const UNSET_STATE: String = "\uffff"

var tween: Tween = null
var values: Dictionary = {}
var args: Dictionary = {}
var style_values: Dictionary = {}
var style_live: Array[GdssProp] = []
var style_state: String = UNSET_STATE
var live_generation: int = -1
var needs_apply: bool = false
