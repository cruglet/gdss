# GDSS (Godot Stylesheets)

> GDSS is experimental and under active development, so expect rough edges. Please report any issues you come across!

A CSS-like styling system for Godot 4. You can write your UI theme as a stylesheet, target nodes by type and state, share values through variables, and animate between states*. GDSS is opt-in per node by default, so it won't interfere with any existing Godot theme. I'd actually encourage using it in *tandem* with Godot's vanilla styling system rather than replacing that outright, especially while the plugin is in beta. GDSS is powerful, but it's not native, so it relies on a lot of imperfect workarounds and compromises*.

> \* One unfortunate compromise is that GDSS can't animate between "states" on certain nodes. It's disabled there because of the way Godot renders styleboxes internally, and it mostly affects nodes that draw multiple instances of the same stylebox, such as Tree, ItemList and TabBar. There's no straightforward fix short of making custom versions of those nodes. This pull request to the Godot engine might help a lot, though: https://github.com/godotengine/godot/pull/114285.

## Why?

Godot themes are often tedious to edit and hard to keep consistent, especially at a large scale. GDSS lets you describe your styling in one place, in a clean and familiar CSS-like language, and your changes propagate everywhere automatically. Variables and style methods are at the center of GDSS, since they let you reuse theme values and change them quickly:

```gdscript
@global var accent: "#8e00ff"

Button {
	bg_color: linear_gradient($accent, darken($accent, 0.3), -45)
	corner_radius: 10 10 10 10
	padding: 12 12 6 6
	font_color: "#fff"
	transition_time: 0.2
	transition_func: QUINT
	transition_type: EASE_OUT
	:hover {
		expand: 2 2 2 2
	}
	:pressed, :hover_pressed {
		bg_color: $accent
	}
	GhostButton {
		bg_color: rgba(0, 0, 0, 0)
		border_color: $accent
		border: 2 2 2 2
	}
}

Panel, PanelContainer {
	bg_color: "#101027"
	corner_radius: 10 10 10 10
}
```

GDSS builds on the theme variables already in the engine, so it feels familiar while leaving room to expand. Sub-properties, like those of styleboxes, go straight into the node's theme definition, so you don't have to go through `stylebox.property`.

Unlike GDScript, you assign properties with `:` instead of `=`. That keeps a clear difference from GDScript and gives the sheet more of a CSS-like structure.

## How does it work?

Godot's theming system, in its current form, isn't very extensible or easy to hook into. GDSS works by using theme overrides to force the values defined in the sheet. For styleboxes, that meant remaking every feature currently supported by `StyleboxFlat` and `StyleboxTexture` in GDScript. The upside is practically *full* control over how the stylebox is drawn, which is what makes transitions and post effects like `bg_color: blur()` possible.

Unfortunately, this is still quite the compromise, since the approach needs much more attention and polish. Bug reports, contributions, and donations are always welcome and appreciated!

## Getting started

1. Download the GDSS plugin from the asset library or copy `addons/gdss` into your project and enable GDSS in Project Settings > Plugins. Reload the project when prompted.
2. Open the GDSS editor. It starts as a bottom dock, but you can switch it to a full main-screen tab from the editor toolbar if you want.
3. Select a themable control node and set its **GDSS** mode in the Inspector (under the "Theme" group): **Enable** styles the node, **Inherit** follows its parent, and **Disable** opts out. Enable a container and leave its children on Inherit to style a whole subtree at once. The inspector shows the resolved "Effective" state beneath the dropdown.
4. Edit the stylesheet. Changes apply live in the editor!

The stylesheet is saved to `res://theme.tgdss` by default. You can change that in `Project Settings > GDSS > Storage`.

## Language

- Selectors target a node type, like `Button { ... }`.

- You can also target several node types at once: `Panel, PanelContainer { ... }`.

- State blocks restyle interaction states like `:hover`, `:pressed`, `:focus`, and `:disabled`. You can group them too: `:hover, :pressed { ... }`.

- Event blocks play once when a signal fires, like `mouse_exited() { sfx: $UNHOVER }`. Any signal on the node works, including your script's own (`my_signal() { ... }`), and only the signals a sheet actually uses get connected. `on_show()` and `on_hide()` animate visibility changes, including a parent being shown or hidden. Hide with `GDSS.hide()` and every `on_hide()` inside the node plays before it disappears, even when the node itself isn't styled.

- Event blocks can match a signal's arguments. `toggled(true) { }` plays only when `toggled` passes `true`, and `item_selected(2) { }` only for the third item. Arguments can be `true`, `false`, numbers or strings, compared in order, and any you leave out match anything. When several blocks match, the one with the most arguments plays, on top of the plain `toggled() { }` block's values.

- Annotations above an event block (or in front of it on the same line) change how it plays, and they combine freely:

	```
	@delay(400ms) @until_signal("mouse_exited")
	mouse_entered() { ... }
	
	@while_true toggled() { ... }
	
	@cooldown(0.1s)
	value_changed() { sfx: $TICK }
	```

	| Annotation | Effect |
	| --- | --- |
	| `@hold(time)` | holds the style for a while, counted from the signal |
	| `@until_next` | holds until another event or a state change |
	| `@until_signal("name")` | holds until that signal fires |
	| `@while_true` | holds while the signal's first argument is true |
	| `@delay(time)` | waits before playing; `@until_signal` firing first cancels it |
	| `@cooldown(time)` | ignores the signal again until the time passes |
	| `@repeat(count)` | plays the event several times in a row |

	A held event tweens into the block with its `transition_time`, stays there, then tweens back. When a hold has several conditions, the first one to happen ends it. A held event replaces any hold that's already running. A plain event that fires during a hold plays on top of the held style, unless the hold uses `@until_next`, in which case it ends the hold. `@repeat` doesn't combine with the hold annotations, and none of them apply to `on_show()` and `on_hide()`.

- Times are written with a unit, like `0.3s` or `300ms`. `transition_time` takes them too, and a bare number there still means seconds.

- Classes are named variants nested inside a selector, like `GhostButton { ... }`. You assign them to individual nodes in the Inspector, and they cascade on top of the base selector.

- "Composite" types have multiple components. `border`, for example, can be set with something like `border: 2 2 2 2` or with `border_left: 2`, `border_right: 2`, and so on. Composite types also take a shorthand, so `border: 2` expands into `border: 2 2 2 2`.

- `border_color` and `shadow` work per side too. Name a side to override just that one, like `border_color_top: RED` or `shadow_bottom: 8`; sides you leave out keep the shorthand's value, and a shorthand written afterwards resets all four. Per-side border colors meet on the corner diagonal, and a shadow tapers out around corners where the neighboring side is 0.

- Variables come in three kinds: `@global` is shared and settable from code, `@instance` can be overridden per node, and `var` is simply local. Reference any of them with `$name`.

- Methods are supported too, with plenty of handy ones for computation and styling: `linear_gradient`, `radial_gradient`, `mix`, `lighten`, `darken`, `saturate`, `desaturate`, `grayscale`, `invert`, `complement`, `contrast`, `hsv`, `hsv_shift`, `alpha`, `rgba`, `clamp`, `blur`, and `texture`.

- Pass `pass` for an argument to explicitly fall back to its default, like `linear_gradient($a, $b, pass, 0.2, 0.8)`. Methods can be nested, like `linear_gradient(alpha(BLACK, 0.2), TRANSPARENT_BLACK)`.

- Liquid Glass-style blur and refraction is available through `liquid_blur()`, ported from [OverShifted/LiquidGlass](https://github.com/OverShifted/LiquidGlass) (MIT).

- Transitions animate between states with `transition_time`, `transition_func` (LINEAR, QUINT, ELASTIC, and so on), and `transition_type` (EASE_IN, EASE_OUT, EASE_IN_OUT, EASE_OUT_IN).

- Schemes are named sets of variable overrides, declared with `@scheme name { ... }`. A scheme only lists the variables that differ from the base, so everything it omits falls back to the base `@global` value. Switch or animate between them from code with `GDSS.set_scheme(...)`.

- Theme metadata lives in a `@meta { ... }` block (`name`, `description`, `default_scheme`, and so on) and is readable from code with `GDSS.get_theme_meta(...)`.

- Colors accept hex like `"#8e00ff"`, `"#fff"`, or `"#ffffff22"`, and named colors like `RED` and `BLACK`, plus the GDSS aliases `TRANSPARENT_BLACK` and `TRANSPARENT_WHITE`.

- Lines starting with `#` are comments and get ignored. When you toggle a line off in the editor, it is written without a space, like `#bg_color: RED`.

The editor panel also has a documentation button with more detail on all of this.

## Editor

The built-in stylesheet editor has syntax highlighting, error checking with click-to-jump, and autocompletion. It also includes:

- Chunks: split one stylesheet into named tabs to stay organized. It's still a single file under the hood.
- Rename symbol and proper go-to-definition
- Type hints, extended further by the Resource panel
- The same shortcuts and theming as Godot's GDScript editor

## Runtime API

You can set `@global` and `@instance` variables from GDScript, and the nodes that use them update on their own.

Global variables can be set from anywhere, and every node that references one restyles automatically:

```gdscript
GDSS.set_global_var("accent", c)
```

Instance variables need a reference to the node that uses them. That way, multiple nodes can use the same instance variable with different values.

```gdscript
GDSS.set_instance_var(my_button, "card_color", Color.RED)
```

### Schemes

Schemes let you define a "color scheme" or "palette" for your theme. They aren't limited to colors, though; a scheme can set any supported GDSS variable:

```gdscript
@global var bg: "#0d0d14"
@global var text: "#ffffff"
@global var font_size: 16

@meta {
	default_scheme: dark
}

# Dark is the base theme in this case, so it doesn't need to be redefined.
@scheme dark {} 

@scheme light {
	bg: "#eceef5"
	text: "#1b1e28"
	font_size: 20
}
```

You can switch and list schemes from GDScript:

```gdscript
GDSS.set_scheme("light")          # instant
GDSS.set_scheme("dark", 0.25)     # tween over 0.25s (colors/numbers interpolate)

var active: String = GDSS.get_scheme()
for name: String in GDSS.get_schemes():
	print(name)
```

The runtime applies the theme's `default_scheme` on start, and a `GdssRuntime.scheme_changed(name)` signal fires whenever the scheme changes. Theme metadata is available too, via `GDSS.get_theme_meta("name")` or `GDSS.get_theme_info()`.

## TODO

> UI polish, performance optimizations, and better stability are always a work in progress.

## Showcase

- [dev #1](https://youtu.be/0vPR0N9wa-M)
- [dev #2](https://youtu.be/HSPjfHhVoIQ)
- [dev #3](https://youtu.be/9HrSvX_Mqbo)
- [dev #4](https://youtu.be/JoT_QkDIMgE)
- [dev #5](https://www.youtube.com/watch?v=BR3UW3jRbD8)
