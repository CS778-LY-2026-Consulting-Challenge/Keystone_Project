extends LobbyScreen
## Keep the local squad above the scrolling list, retaining the server's squad numbers.
## Also provides a tap / long-press callout so touch devices can read truncated usernames
## and the readiness summary in full (#449).

const COMPACT_SQUAD := preload("res://screens/lobby/compact_squad.tscn")
const CompactSquad = preload("res://screens/lobby/compact_squad.gd")

const TAP_MAX_DRAG := 16.0
const LONG_PRESS_SEC := 0.45
const CALLOUT_HIDE_SEC := 4.0
const CALLOUT_GAP := 10.0
const CALLOUT_MARGIN := 16.0
const CALLOUT_MAX_WIDTH := 880.0
const TOUCH_MOUSE_GUARD_MSEC := 150

var _callout: PanelContainer
var _callout_label: Label
var _callout_target: Control
var _callout_anchor: Control
var _long_press_timer: Timer
var _hide_timer: Timer

var _press_target: Control
var _press_anchor: Control
var _press_pos := Vector2.ZERO
var _press_scroll := 0
var _press_long_shown := false
var _press_touch_index := -1
var _touch_active := false
var _last_touch_msec := -1000

@onready var _squad_grid: GridContainer = %SquadGrid
@onready var _readiness: Label = %Readiness
@onready var _own_card: SquadCard = %OwnCard
@onready var _others: Label = %Others
@onready var _scroll: ScrollContainer = $Margin/Layout/Squads


func _ready() -> void:
	super()
	_build_callout()
	squads_changed.connect(_show_squads)
	visibility_changed.connect(_on_pinned_visibility_changed)
	_scroll.get_v_scroll_bar().value_changed.connect(_on_scroll_changed)
	_settings_button.pressed.connect(_reset_touch_callout)


func set_tutorial_open(open: bool) -> void:
	super(open)
	if open:
		_reset_touch_callout()


func _build_callout() -> void:
	_callout = PanelContainer.new()
	_callout.name = "NameCallout"
	_callout.theme_type_variation = &"TooltipPanel"
	_callout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_callout.visible = false

	_callout_label = Label.new()
	_callout_label.name = "Text"
	_callout_label.theme_type_variation = &"TooltipLabel"
	_callout_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_callout_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_callout.add_child(_callout_label)

	add_child(_callout)
	if _settings_panel != null:
		move_child(_callout, _settings_panel.get_index())

	_long_press_timer = Timer.new()
	_long_press_timer.one_shot = true
	_long_press_timer.wait_time = LONG_PRESS_SEC
	_long_press_timer.timeout.connect(_on_long_press_timeout)
	add_child(_long_press_timer)

	_hide_timer = Timer.new()
	_hide_timer.one_shot = true
	_hide_timer.wait_time = CALLOUT_HIDE_SEC
	_hide_timer.timeout.connect(_hide_callout)
	add_child(_hide_timer)


func _on_pinned_visibility_changed() -> void:
	if not visible:
		_reset_touch_callout()


func _reset_touch_callout() -> void:
	_cancel_press()
	_hide_callout()
	_touch_active = false
	_press_touch_index = -1


func _on_scroll_changed(_value: float) -> void:
	_cancel_press()
	_hide_callout()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _settings_panel.is_open() or _tutorial_open:
		return

	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if _callout.visible:
			_hide_callout()
		return

	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		_last_touch_msec = Time.get_ticks_msec()
		if touch.pressed:
			if _press_touch_index == -1:
				_touch_active = true
				_press_touch_index = touch.index
				_begin_press(touch.position)
		elif touch.index == _press_touch_index:
			_touch_active = false
			_press_touch_index = -1
			_end_press(touch.position)
		return

	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _press_touch_index:
			_last_touch_msec = Time.get_ticks_msec()
			if drag.position.distance_to(_press_pos) > TAP_MAX_DRAG:
				_cancel_press()
				_hide_callout()
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		# Ignore emulated mouse events synthesized right after a real touch event.
		if _touch_active or (Time.get_ticks_msec() - _last_touch_msec) < TOUCH_MOUSE_GUARD_MSEC:
			return
		if mb.pressed:
			_begin_press(mb.position)
		else:
			_end_press(mb.position)
		return

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _touch_active or (Time.get_ticks_msec() - _last_touch_msec) < TOUCH_MOUSE_GUARD_MSEC:
			return
		if _press_target != null and mm.position.distance_to(_press_pos) > TAP_MAX_DRAG:
			_cancel_press()
		if _callout.visible and _callout_anchor != null and is_instance_valid(_callout_anchor):
			if not _callout_anchor.get_global_rect().has_point(mm.position):
				_hide_callout()


func _begin_press(pos: Vector2) -> void:
	_cancel_press()
	var hit := _find_inspect_target(pos)
	if hit.is_empty():
		_hide_callout()
		return
	var target: Control = hit.target
	var anchor: Control = hit.anchor
	if _callout.visible and _callout_target != target:
		_hide_callout()
	_press_target = target
	_press_anchor = anchor
	_press_pos = pos
	_press_scroll = _scroll.scroll_vertical
	_press_long_shown = false
	_long_press_timer.start()


func _end_press(pos: Vector2) -> void:
	_long_press_timer.stop()
	var target := _press_target
	var anchor := _press_anchor
	var long_shown := _press_long_shown
	var stationary := pos.distance_to(_press_pos) <= TAP_MAX_DRAG and _scroll.scroll_vertical == _press_scroll
	_press_target = null
	_press_anchor = null
	_press_long_shown = false
	if target == null or not is_instance_valid(target) or anchor == null or not is_instance_valid(anchor):
		return
	if long_shown:
		if _callout.visible:
			_hide_timer.start()
		return
	if not stationary:
		return
	if _callout.visible and _callout_target == target:
		_hide_callout()
	else:
		_show_callout(target, anchor, true)


func _on_long_press_timeout() -> void:
	if _press_target == null or not is_instance_valid(_press_target) or _press_anchor == null or not is_instance_valid(_press_anchor):
		_cancel_press()
		return
	if _scroll.scroll_vertical != _press_scroll:
		_cancel_press()
		return
	if _press_target.tooltip_text.is_empty():
		_cancel_press()
		return
	_press_long_shown = true
	_show_callout(_press_target, _press_anchor, false)


func _cancel_press() -> void:
	if _long_press_timer != null:
		_long_press_timer.stop()
	_press_target = null
	_press_anchor = null
	_press_long_shown = false


func _find_inspect_target(pos: Vector2) -> Dictionary:
	if _readiness.visible and not _readiness.tooltip_text.is_empty() and _readiness.get_global_rect().has_point(pos):
		return {"target": _readiness, "anchor": _readiness}
	if _own_card.visible:
		for seat in _own_card._seats:
			if seat.visible and not seat.name_label.tooltip_text.is_empty() and seat.get_global_rect().has_point(pos):
				return {"target": seat.name_label, "anchor": seat}
	if _scroll.visible and _scroll.get_global_rect().has_point(pos):
		for child in _squad_grid.get_children():
			var card := child as CompactSquad
			if card == null or not card.visible:
				continue
			for seat in card._seats:
				if seat.visible and not seat.name_label.tooltip_text.is_empty() and seat.get_global_rect().has_point(pos):
					return {"target": seat.name_label, "anchor": seat}
	return {}


func _show_callout(target: Control, anchor: Control, auto_hide: bool) -> void:
	var text := target.tooltip_text
	if text.is_empty():
		_hide_callout()
		return
	_callout_target = target
	_callout_anchor = anchor
	_apply_callout_text(text)
	_place_callout(anchor)
	_callout.visible = true
	if auto_hide:
		_hide_timer.start()
	else:
		_hide_timer.stop()


func _apply_callout_text(text: String) -> void:
	_callout_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_callout_label.custom_minimum_size.x = 0.0
	_callout_label.size = Vector2.ZERO
	_callout_label.text = text
	var natural_size := _callout.get_combined_minimum_size()
	if natural_size.x > CALLOUT_MAX_WIDTH:
		var inner_width := CALLOUT_MAX_WIDTH - 24.0
		_callout_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_callout_label.custom_minimum_size.x = inner_width
		_callout_label.size = Vector2(inner_width, 0.0)
	_callout.reset_size()


func _place_callout(anchor: Control) -> void:
	var anchor_rect := anchor.get_global_rect()
	var callout_size := _callout.get_combined_minimum_size()
	_callout.size = callout_size
	var bounds := size
	var local_pos := anchor_rect.position - global_position
	var x := local_pos.x + (anchor_rect.size.x - callout_size.x) * 0.5
	var y := local_pos.y - callout_size.y - CALLOUT_GAP
	if y < CALLOUT_MARGIN:
		y = local_pos.y + anchor_rect.size.y + CALLOUT_GAP
	x = clampf(x, CALLOUT_MARGIN, maxf(CALLOUT_MARGIN, bounds.x - callout_size.x - CALLOUT_MARGIN))
	y = clampf(y, CALLOUT_MARGIN, maxf(CALLOUT_MARGIN, bounds.y - callout_size.y - CALLOUT_MARGIN))
	_callout.position = Vector2(roundf(x), roundf(y))


func _hide_callout() -> void:
	if _hide_timer != null:
		_hide_timer.stop()
	if _callout != null:
		_callout.visible = false
	_callout_target = null
	_callout_anchor = null


func _show_squads(squads: Array, own_squad_id: int, host_id: int, local_id: int, can_join: bool) -> void:
	var waiting := PackedStringArray()
	var total := 0
	var host := ""
	var slot := 0
	var found := false
	for index in squads.size():
		var squad: Dictionary = squads[index]
		for member: Dictionary in squad.members:
			total += 1
			if int(member.playerId) == host_id:
				host = member.displayName
			if not member.ready:
				waiting.append("%s (Squad %d)" % [member.displayName, index + 1])

		if int(squad.squadId) == own_squad_id:
			_own_card.show_squad(index + 1, squad, own_squad_id, host_id, local_id, can_join)
			found = true
			continue

		# Reuse rows as players join, leave or switch. Only a room size change needs more rows.
		if slot == _squad_grid.get_child_count():
			var row: CompactSquad = COMPACT_SQUAD.instantiate()
			row.join_pressed.connect(_request_switch)
			_squad_grid.add_child(row)
		var card: CompactSquad = _squad_grid.get_child(slot)
		card.show_squad(index + 1, squad, host_id, local_id, can_join)
		slot += 1

	_own_card.visible = found
	_others.visible = slot > 0
	_readiness.visible = total > 0
	var summary := "%d / %d ready" % [total - waiting.size(), total]
	if not waiting.is_empty():
		summary += "   ·   Waiting for " + ", ".join(waiting)
	if not host.is_empty() and host_id != local_id:
		summary += "   ·   Host: " + host
	_readiness.text = summary
	_readiness.tooltip_text = summary
	while _squad_grid.get_child_count() > slot:
		var extra := _squad_grid.get_child(-1)
		_squad_grid.remove_child(extra)
		extra.queue_free()
	if slot == 0:
		_scroll.scroll_vertical = 0

	if _callout != null and _callout.visible:
		if _callout_target == null or not is_instance_valid(_callout_target) or _callout_anchor == null or not is_instance_valid(_callout_anchor) \
				or not _callout_target.is_visible_in_tree() or _callout_target.tooltip_text.is_empty():
			_hide_callout()
		else:
			_apply_callout_text(_callout_target.tooltip_text)
			_place_callout(_callout_anchor)
