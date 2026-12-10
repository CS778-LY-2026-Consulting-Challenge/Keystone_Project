extends "res://screens/start/modal_window.gd"
## A short reference before joining a room: the controls and four tips, and an Items page where each item
## has a description and a short demo. Each button in game_rules_panel.tscn carries its item code and
## description in its metadata. The full player guide lives in shared/game-rules.md.

const ItemDemo = preload("res://screens/start/item_guide_demo.gd")
const MapView = preload("res://match/map/map.gd")

@onready var close_button: Button = %Close
@onready var page_button: Button = %PageButton

@onready var _title: Label = %Title
@onready var _quick_page: Control = %QuickPage
@onready var _items_page: Control = %ItemsPage
@onready var _item_title: Label = %ItemTitle
@onready var _item_description: Label = %ItemDescription
@onready var _demo: ItemDemo = %ItemDemo
var _item_buttons: Dictionary[String, Button] = {}


func _ready() -> void:
	super()
	close_button.pressed.connect(close)
	page_button.pressed.connect(func() -> void: _show_items(not _items_page.visible))
	for button: Button in %ItemButtons.get_children():
		var code: String = button.get_meta(&"item")
		_item_buttons[code] = button
		button.pressed.connect(_select_item.bind(code))
	_item_buttons["b"].set_pressed_no_signal(true)
	_select_item("b")
	_set_page(false)


func open() -> void:
	_set_page(false)
	_pop_in()
	close_button.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if is_open() and is_visible_in_tree() and _items_page.visible and event.is_action_pressed("ui_cancel"):
		_show_items(false)
		get_viewport().set_input_as_handled()
		return
	super(event)


func _set_page(show_items: bool) -> void:
	_title.text = "Items" if show_items else "How to Play"
	page_button.text = "Back" if show_items else "Items"
	close_button.tooltip_text = "Close" if show_items else "Close (Esc)"
	_quick_page.visible = not show_items
	_items_page.visible = show_items


func _show_items(show_items: bool) -> void:
	_set_page(show_items)
	if show_items:
		var selected := _item_buttons[_demo.item_code]
		_demo.play(_demo.item_code)
		selected.grab_focus()
	else:
		page_button.grab_focus()


func _select_item(code: String) -> void:
	var selected := _item_buttons[code]
	_item_title.text = selected.text
	if MapView.RARE_POWER_UPS.contains(code):
		_item_title.text += " · Rare"
	elif MapView.CURSED_POWER_UPS.contains(code):
		_item_title.text += " · Cursed"
	_item_description.text = selected.get_meta(&"description")
	_demo.play(code)
