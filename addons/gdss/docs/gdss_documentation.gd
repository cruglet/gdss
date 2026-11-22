class_name GDSSDocumentation
extends Object
## A reference sheet for GDSS.

## To enable GDSS, select a themable node and find the [b]GDSS[/b] mode dropdown under the "Theme"
## property group. It works like [enum Node.ProcessMode]:[br]
## - [b]Enable[/b]: always style this node.[br]
## - [b]Disable[/b]: never style this node.[br]
## - [b]Inherit[/b] (default): follow the nearest ancestor that is explicitly Enabled or Disabled.[br][br]
## Because of Inherit, you can set one container to [b]Enable[/b] and leave its children on Inherit to
## style a whole subtree at once. Newly instantiated or reparented nodes take the GDSS state of
## wherever they land. A dimmed line under the dropdown shows the resolved "Effective" state and where it
## comes from. With nothing set anywhere, GDSS stays off (you can change this in
## [code]Project Settings > Gdss > Binding > Root Default[/code]).[br][br]
## From code, set the mode with [method GDSS.set_gdss_mode], [method GDSS.enable_gdss] or
## [method GDSS.disable_gdss], and check it with [method GDSS.is_gdss_enabled].
var HowToEnable: GDSSDocumentation

## GDSS stylesheets are plain-text [b].tgdss[/b] files, so they work well with version control and
## open directly in the built-in editor.[br][br]
## When you export your project, GDSS compiles the active stylesheet into a compact binary
## [b].gdssc[/b] file that ships in the build and is read at runtime. You don't manage that file
## yourself: it is regenerated on save and injected into exports.[br][br]
## Switch the active stylesheet from the editor's [b]File[/b] menu (New, Open, Open Recent, Save As,
## Rename) or in [code]Project > Project Settings > Gdss > Storage > Save Path[/code]. Only one
## stylesheet is loaded at a time.
var FileFormat: GDSSDocumentation

## GDSS syntax is similar to CSS, with some Godot elements mixed in.[br][br]
## Start by declaring any themable node (see [member SupportedNodes]):
## [codeblock]
##
## Button {
##
## }
## [/codeblock][br]
## Then enter any of that node's theme properties. To see a list, press [kbd]Ctrl+Space[/kbd] on an empty line or start typing.[br]
## For example:
## [codeblock]
## Button {
##     bg_color: BLACK
##     border_color: "#f0f0f0"
##     corner_radius: 8 8 8 8
##     font_size: 16
## }
## [/codeblock]
## Each line is the property name, a colon, then the value.[br][br]
## Some nodes have "states", or alternate styleboxes. You reach them with a [code]:[/code]
## inside a block (recommended) or after a node declaration:
## [codeblock]
## Button {
##     bg_color: RED
##     :hover {
##         border_color: ORANGE
##     }
## }
## [/codeblock]
## or
## [codeblock]
## Button {
##     bg_color: RED
## }
## Button:hover {
##     border_color: ORANGE
## }
## [/codeblock]
## A block nested inside another inherits its ancestor's properties.
## So in both snippets above, the hover state has a bg_color of [b]RED[/b] [u]and[/u] a
## border_color of [b]ORANGE[/b]. [br][br]
## You can also define variables. There are three kinds: [code]local[/code],
## [code]instance[/code], and [code]global[/code]. Define them in the top scope the way you would a property:
## [codeblock]
## var border_col: "#444"
## @instance var corner_rad: 8
## @global var accent_col: CYAN
## [/codeblock]
## Use a variable on any property of the same type by prefixing its name with [code]$[/code]:
## [codeblock]
## Button {
##     bg_color: $accent_col
##     border_color: $border_col
##     corner_radius: $corner_rad $corner_rad $corner_rad $corner_rad
##     font_size: 16
## }
## [/codeblock]
## The three kinds differ in how GDScript can change them:[br][br]
## - [b]Local[/b] variables only exist in GDSS. Use them for values you want to tweak in the
## stylesheet without having to keep them updated from GDScript.[br][br]
## - [b]Instance[/b] variables can be set per node instance, so two [Button]s that share the
## same style definition can still look different (see [method GDSS.get_instance_var] and [method GDSS.set_instance_var]).[br][br]
## - [b]Global[/b] variables affect every node instance (see [method GDSS.get_global_var] and [method GDSS.set_global_var]).[br][br]
##
## GDSS also has [b]classes[/b]. Declare one by nesting a custom name inside a base type:
## [codeblock]
## Button {
##     bg_color: "#444"
##
##     RoundedButton {
##         corner_radius: 8 8 8 8
##     }
## }
## [/codeblock]
## Classes can hold states and nest other classes:
## [codeblock]
## Button {
##     bg_color: rgba(0.2, 0.2, 0.2)
##
##     :hover {
##         expand: 3 3 3 3
##     }
##
##     RoundedButton {
##         corner_radius: 8 8 8 8
##
##         RoundedSkewButton {
##             skew_y: 0.2
##
##             :pressed {
##                 skew_y: -0.2
##             }
##         }
##     }
## }
## [/codeblock]
## To give a node a class, make sure its GDSS mode resolves to Enabled, then type the class name under
## [code]Theme > Classes[/code] in the inspector.[br][br]
## A node can have several classes, separated by spaces in the input box. Their properties are applied
## from left to right.
## [br][br]
## A class is assigned to a node directly. A [b]combinator[/b] instead matches a node by where it sits:
## [code]>[/code] matches a direct child and [code]>>[/code] matches a descendant at any depth, both by node type:
## [codeblock]
## PanelContainer {
##     bg_color: "#222"
##
##     > Label {
##         font_color: WHITE
##     }
##
##     >> Button {
##         font_size: 12
##     }
## }
## [/codeblock]
## A combinator block works like a top-level type block, so states, classes and further
## combinators nest inside it the same way:
## [codeblock]
## PanelContainer {
##     > Label {
##         font_color: WHITE
##
##         Heading {       # only Labels this rule already matched
##             font_size: 24
##         }
##
##         > Button { }    # a Button directly under that Label
##     }
## }
## [/codeblock]
## A combinator inside a [i]state[/i] block styles the match while the [b]ancestor[/b] holds that
## state. This is how you make a child react to its parent being hovered:
## [codeblock]
## Button {
##     > Label {
##         font_color: "#aaa"
##     }
##
##     :hover {
##         > Label {
##             font_color: WHITE    # applies while the BUTTON is hovered
##         }
##     }
## }
## [/codeblock]
## A state nested [i]inside[/i] a combinator block ([code]> Label { :hover { } }[/code]) is the
## matched Label's own state, while a combinator nested inside a state block
## ([code]:hover { > Label { } }[/code]) uses the ancestor's state. Both tween with the matched node's
## [code]transition_time[/code].[br][br]
## Combinators layer above a node's type and variation but below its own classes, the same way CSS
## ranks a class above type selectors: an explicit class on the node wins over a rule that only
## describes where it sits. Between two combinators, the nearer ancestor wins, and [code]>[/code] beats
## [code]>>[/code] at the same depth.
## [br][br]
## A [code]var[/code] declared [i]inside[/i] a block is scoped to it, and a nested class can redeclare
## the name to shadow it, much like a CSS custom property. One rule written against the variable
## then renders differently per class, so each button in a family that differs only by colour
## takes a couple of lines:
## [codeblock]
## Button {
##     TitleButton {
##         var accent: WHITE
##
##         bg_color: $accent
##         border_color: darken($accent, 0.65)
##
##         > Label {
##             font_color: darken($accent, 0.65)
##         }
##
##         :hover {
##             > Label { font_color: $accent }
##         }
##
##         CampaignButton { var accent: "#FF5D5D" }
##         LDButton       { var accent: "#2FBF71" }
##     }
## }
## [/codeblock]
## Lookup runs innermost-first: the node's own classes from the most deeply nested outwards, then the
## base type's block, then any value a matched combinator's declaring block supplies, then file-level
## [code]var[/code]s. That third step is why [code]> Label { font_color: $accent }[/code] above reads
## the [i]button's[/i] accent and not the Label's: the rule resolves where it was written.[br][br]
## Because the name is scoped, sibling classes can each redeclare it without an error. Only two
## file-level declarations of the same name collide.
## [br][br]
## Comments start with [code]#[/code].
## [codeblock]
## Button {
##     bg_color: "#8e00ff" # This is my favorite color!
## }
## [/codeblock]
var WritingGDSS: GDSSDocumentation

## A [b]scheme[/b] is a named set of variable overrides, so one stylesheet can carry
## several palettes to switch between (light/dark, brand variants, and so on). Declare a
## scheme with the [code]@scheme[/code] annotation, listing only the variables that
## should differ from their base values:
## [codeblock]
## @global var bg: "#0d0d14"
## @global var text: "#ffffff"
##
## @scheme dark {}
##
## @scheme light {
##     bg: "#eceef5"
##     text: "#1b1e28"
## }
## [/codeblock]
## Anything a scheme omits falls back to the base [code]@global[/code] value, so the
## [code]dark[/code] scheme above (which matches the base) needs no entries.[br][br]
## A scheme can inherit another scheme's overrides with [code]extends[/code]; its own
## entries then layer on top of the parent chain:
## [codeblock]
## @scheme oled extends dark {
##     bg: "#000000"
## }
## [/codeblock]
## Switch schemes from GDScript with [method GDSS.set_scheme]. Passing a time animates
## the change; colors, numbers, and composite values interpolate while everything else
## snaps:
## [codeblock]
## GDSS.set_scheme("light")          # instant
## GDSS.set_scheme("dark", 0.25)     # tween over 0.25s
## [/codeblock]
## Read the active scheme with [method GDSS.get_scheme], list them all with
## [method GDSS.get_schemes], and react to changes by passing a callable to
## [method GDSS.on_scheme_changed].[br][br]
## A theme can also carry [b]metadata[/b] in an [code]@meta[/code] block. Use it for a
## name, description, author, version, or the [code]default_scheme[/code] applied when
## the game starts:
## [codeblock]
## @meta {
##     name: "Aurora"
##     description: "Dark and light schemes."
##     default_scheme: dark
## }
## [/codeblock]
## Read metadata from code with [method GDSS.get_theme_meta] or [method GDSS.get_theme_info].
var SchemesAndMetadata: GDSSDocumentation

## The nodes GDSS currently supports, in alphabetical order:
## [br](nodes in a [code]code[/code] block are "internal" to another node)
## [br](nodes marked with [b]>[/b] are transitionable)
## [br]
## [BoxContainer][br]
## > [Button][br]
## > [CheckBox][br]
## > [CheckButton][br]
## [CodeEdit][br]
## [ColorPicker][br]
## > [ColorPickerButton][br]
## [FlowContainer][br]
## [FoldableContainer][br]
## [GraphEdit][br]
## [code]GraphEditMinimap[/code][br]
## [GraphFrame][br]
## [GraphNode][br]
## [GridContainer][br]
## [HBoxContainer][br]
## [HFlowContainer][br]
## [HScrollBar][br]
## [HSeparator][br]
## [HSlider][br]
## [HSplitContainer][br]
## [ItemList][br]
## [Label][br]
## > [LineEdit][br]
## [LinkButton][br]
## [MarginContainer][br]
## [MenuBar][br]
## > [MenuButton][br]
## > [OptionButton][br]
## [Panel][br]
## [PanelContainer][br]
## [ProgressBar][br]
## [RichTextLabel][br]
## [ScrollContainer][br]
## [SpinBox][br]
## [SplitContainer][br]
## [TabBar][br]
## [TabContainer][br]
## > [TextEdit][br]
## [Tree][br]
## [VBoxContainer][br]
## [VFlowContainer][br]
## [VScrollBar][br]
## [VSeparator][br]
## [VSlider][br]
## [VSplitContainer][br]
var SupportedNodes: GDSSDocumentation
