extends RefCounted
## Единый подземный пиксель-арт стиль: каменные панели, медные и золотые рамки.

const BG_PANEL = Color(0.078, 0.071, 0.114, 0.96)   # #14121d
const BG_DEEP = Color(0.047, 0.039, 0.078, 0.98)    # #0c0a14
const BORDER_COPPER = Color("#8b6b43")
const BORDER_GOLD = Color("#d9a455")
const BORDER_BRIGHT = Color("#f5c85c")


static func box(bg: Color, border: Color, width: int = 2) -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(width)
	style.set_content_margin_all(7.0)
	style.anti_aliasing = false
	return style


static func make() -> Theme:
	var theme = Theme.new()
	theme.default_font_size = 15
	theme.set_stylebox("panel", "PanelContainer", box(BG_PANEL, BORDER_COPPER, 2))
	theme.set_stylebox("panel", "TooltipPanel", box(BG_DEEP, BORDER_GOLD, 2))
	for kind in ["Button", "OptionButton"]:
		theme.set_stylebox("normal", kind, box(Color("#211c2b"), BORDER_COPPER, 2))
		theme.set_stylebox("hover", kind, box(Color("#31283a"), BORDER_GOLD, 2))
		theme.set_stylebox("pressed", kind, box(Color("#171320"), BORDER_BRIGHT, 2))
		theme.set_stylebox("disabled", kind, box(Color("#16141e"), Color("#3b3446"), 2))
		theme.set_stylebox("focus", kind, StyleBoxEmpty.new())
		theme.set_color("font_color", kind, Color("#f2ece4"))
		theme.set_color("font_hover_color", kind, Color("#fff4d2"))
		theme.set_color("font_pressed_color", kind, Color("#ffd878"))
		theme.set_color("font_disabled_color", kind, Color("#736b80"))
	theme.set_stylebox("normal", "LineEdit", box(BG_DEEP, Color("#6e5538"), 2))
	theme.set_stylebox("focus", "LineEdit", box(BG_DEEP, BORDER_GOLD, 2))
	theme.set_stylebox("panel", "ItemList", box(BG_DEEP, Color("#6e5538"), 2))
	theme.set_stylebox("focus", "CheckBox", StyleBoxEmpty.new())
	return theme


static func label(text: String, size: int = 15, color: Color = Color(0.94, 0.91, 0.96)) -> Label:
	var node = Label.new()
	node.text = text
	node.add_theme_font_size_override("font_size", size)
	node.add_theme_color_override("font_color", color)
	node.add_theme_color_override("font_outline_color", Color.BLACK)
	node.add_theme_constant_override("outline_size", 3)
	return node


static func button(text: String, on_press: Callable) -> Button:
	var node = Button.new()
	node.text = text
	node.focus_mode = Control.FOCUS_NONE
	node.pressed.connect(on_press)
	return node
