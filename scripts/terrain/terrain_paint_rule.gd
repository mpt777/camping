@tool
extends Resource
class_name TerrainPaintRule
## One auto-paint rule: "use texture N where height and slope are in these ranges".
## Rules are applied in order, so later rules paint over earlier ones.

## Display name, only used to make the rule list readable.
@export var label := "":
	set(v):
		label = v
		resource_name = v

## Index into the TerraBrush texture sets (0 = first texture).
@export var texture_index := 0

## How strongly this rule paints over what's below it (1 = fully).
@export_range(0.0, 1.0, 0.01) var strength := 1.0

@export_group("Height (meters)")
## Leave at -1000 for "no lower limit".
@export var min_height := -1000.0
## Leave at 1000 for "no upper limit".
@export var max_height := 1000.0
## Width of the soft transition at each height limit.
@export_range(0.0, 20.0, 0.05) var height_blend := 1.0

@export_group("Slope (degrees)")
## Leave at 0 for "no lower limit".
@export_range(0.0, 90.0, 0.5) var min_slope := 0.0
## Leave at 90 for "no upper limit".
@export_range(0.0, 90.0, 0.5) var max_slope := 90.0
## Width of the soft transition at each slope limit.
@export_range(0.0, 45.0, 0.5) var slope_blend := 5.0


static func make(p_label: String, p_texture: int, p_min_h := -1000.0, p_max_h := 1000.0, p_min_s := 0.0, p_max_s := 90.0, p_h_blend := 1.0, p_s_blend := 5.0) -> TerrainPaintRule:
	var r := TerrainPaintRule.new()
	r.label = p_label
	r.texture_index = p_texture
	r.min_height = p_min_h
	r.max_height = p_max_h
	r.min_slope = p_min_s
	r.max_slope = p_max_s
	r.height_blend = p_h_blend
	r.slope_blend = p_s_blend
	return r


## 0..1 weight of this rule at a given height (m) and slope (deg).
func weight(height: float, slope: float) -> float:
	return strength \
		* _band(height, min_height, max_height, height_blend, min_height <= -1000.0, max_height >= 1000.0) \
		* _band(slope, min_slope, max_slope, slope_blend, min_slope <= 0.0, max_slope >= 90.0)


static func _band(v: float, lo: float, hi: float, blend: float, no_lo: bool, no_hi: bool) -> float:
	var half := maxf(blend, 0.0001) * 0.5
	var lower := 1.0 if no_lo else smoothstep(lo - half, lo + half, v)
	var upper := 1.0 if no_hi else 1.0 - smoothstep(hi - half, hi + half, v)
	return lower * upper
