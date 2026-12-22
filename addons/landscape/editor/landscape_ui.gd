@tool
class_name LandscapeUI
extends RefCounted
## Small builders for option rows bound to a property of an object.


static func add_slider(parent: Control, label: String, target: Object, property: StringName, low: float, high: float, step: float, changed: Callable, tooltip: String = "", suffix: String = "", unbounded: bool = false, exponential: bool = false) -> EditorSpinSlider:
	var slider: EditorSpinSlider = EditorSpinSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.exp_edit = exponential
	slider.allow_greater = unbounded
	slider.allow_lesser = unbounded
	slider.suffix = suffix
	slider.value = target.get(property)
	slider.value_changed.connect(func(value: float) -> void:
		target.set(property, value)
		changed.call())
	add_row(parent, label, slider, tooltip)
	return slider


static func add_choice(parent: Control, label: String, target: Object, property: StringName, items: Array[String], changed: Callable, tooltip: String = "") -> OptionButton:
	var button: OptionButton = OptionButton.new()
	for item: String in items:
		button.add_item(item)
	button.select(target.get(property))
	button.item_selected.connect(func(index: int) -> void:
		target.set(property, index)
		changed.call())
	add_row(parent, label, button, tooltip)
	return button


static func add_check(parent: Control, label: String, target: Object, property: StringName, changed: Callable, tooltip: String = "") -> CheckBox:
	var check: CheckBox = CheckBox.new()
	check.button_pressed = target.get(property)
	check.toggled.connect(func(on: bool) -> void:
		target.set(property, on)
		changed.call())
	add_row(parent, label, check, tooltip)
	return check


## types is a comma-separated list of resource classes.
static func add_resource(parent: Control, label: String, target: Object, property: StringName, types: String, changed: Callable, tooltip: String = "") -> EditorResourcePicker:
	var picker: EditorResourcePicker = EditorResourcePicker.new()
	picker.base_type = types
	picker.edited_resource = target.get(property)
	picker.resource_changed.connect(func(resource: Resource) -> void:
		target.set(property, resource)
		changed.call())
	picker.resource_selected.connect(func(resource: Resource, _inspect: bool) -> void:
		if resource != null:
			EditorInterface.edit_resource(resource))
	add_row(parent, label, picker, tooltip)
	return picker


static func add_color(parent: Control, label: String, target: Object, property: StringName, changed: Callable, tooltip: String = "") -> ColorPickerButton:
	var picker: ColorPickerButton = ColorPickerButton.new()
	picker.color = target.get(property)
	picker.color_changed.connect(func(color: Color) -> void:
		target.set(property, color)
		changed.call())
	add_row(parent, label, picker, tooltip)
	return picker


static func add_button(parent: Control, text: String, action: Callable, enabled: bool = true, tooltip: String = "") -> Button:
	var button: Button = Button.new()
	button.text = text
	button.tooltip_text = tooltip
	button.disabled = not enabled
	button.pressed.connect(action)
	parent.add_child(button)
	return button


static func clear(container: Control) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.queue_free()


## A labelled row for any control.
static func add_row(parent: Control, label: String, control: Control, tooltip: String) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	var text: Label = Label.new()
	text.text = label
	text.tooltip_text = tooltip
	text.mouse_filter = Control.MOUSE_FILTER_STOP
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.clip_text = true
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.tooltip_text = tooltip
	row.add_child(text)
	row.add_child(control)
	parent.add_child(row)


static func layer_names(landscape: Landscape) -> Array[String]:
	var names: Array[String] = []
	if is_instance_valid(landscape) and landscape.material != null:
		for layer: LandscapeLayer in landscape.material.layers:
			names.append(layer.layer_name if layer != null else "Empty")
	return names
