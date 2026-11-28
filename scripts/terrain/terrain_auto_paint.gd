@tool
extends Node
class_name TerrainAutoPaint
## Auto-paints a TerraBrush terrain's splatmap from height and slope rules.
##
## Add this node as a child of your TerraBrush node, set up the rules, and press
## "Bake Splatmap" in the inspector. You can hand-paint touch-ups with TerraBrush
## afterwards, but baking again overwrites the whole splatmap (a backup of the
## previous splatmaps is saved to <dataPath>/autopaint_backup/ every bake).

## The TerraBrush node to paint. Defaults to this node's parent.
@export var terrabrush: Node

## Texture painted everywhere before any rule applies (0 = first texture set).
@export var base_texture := 0

## Applied top to bottom; later rules paint over earlier ones.
@export var rules: Array[TerrainPaintRule] = []

@export_group("Natural edges")
## Randomly shifts the height limits by up to this many meters so borders aren't perfectly straight.
@export_range(0.0, 10.0, 0.05) var height_jitter := 0.5
## Randomly shifts the slope limits by up to this many degrees.
@export_range(0.0, 30.0, 0.5) var slope_jitter := 4.0
## Size of the jitter pattern in meters (bigger = larger, smoother wiggles).
@export_range(1.0, 200.0, 1.0) var jitter_scale := 12.0
@export var jitter_seed := 1

@export_group("Options")
## TerraBrush's own slope texturing overrides the splatmap on slopes, which fights these rules.
@export var disable_terrabrush_slope_texturing := true
@export var save_backup := true

@export_tool_button("Bake Splatmap") var bake_button := bake


func _ready() -> void:
	if Engine.is_editor_hint() and rules.is_empty():
		rules = default_rules()


static func default_rules() -> Array[TerrainPaintRule]:
	var r: Array[TerrainPaintRule] = []
	# Sand is the base texture (index 0); grass above the beach, rock on steep ground.
	r.append(TerrainPaintRule.make("Grass above beach", 1, 1.5, 1000.0, 0.0, 90.0, 1.0, 5.0))
	r.append(TerrainPaintRule.make("Rock on steep slopes", 2, -1000.0, 1000.0, 35.0, 90.0, 1.0, 8.0))
	return r


func _get_terrabrush() -> Node:
	if terrabrush:
		return terrabrush
	var p := get_parent()
	if p and p.get_class() == "TerraBrush":
		return p
	return null


func bake() -> void:
	var tb := _get_terrabrush()
	if not tb:
		push_error("TerrainAutoPaint: set 'terrabrush' or make this node a child of a TerraBrush node.")
		return
	var result := compute(tb)
	if result.is_empty():
		return

	if save_backup:
		_backup_splatmaps(tb, result.zones)

	var saved := 0
	for z in result.zones:
		var images: Array = z.get("splatmapsImage")
		var new_images: Array = result.images[z]
		for i in new_images.size():
			var img: Image = images[i]
			img.copy_from(new_images[i])
			if img.resource_path != "":
				var err := ResourceSaver.save(img, img.resource_path)
				if err != OK:
					push_error("TerrainAutoPaint: failed to save %s (error %d)" % [img.resource_path, err])
				else:
					saved += 1

	if disable_terrabrush_slope_texturing and tb.get("slopeTexturing"):
		tb.set("slopeTexturing", false)
		print("TerrainAutoPaint: turned off TerraBrush 'slopeTexturing' so it doesn't override the rules (save the scene to keep it).")

	# Ask TerraBrush to rebuild from the updated images.
	if tb.has_method("onUpdateTerrainSettings"):
		tb.call("onUpdateTerrainSettings")

	print("TerrainAutoPaint: baked %d zone(s), saved %d splatmap image(s). Coverage: %s" % [result.zones.size(), saved, _coverage_text(result.coverage)])


## Computes new splatmap images without writing anything.
## Returns {zones: Array, images: {zone: Array[Image]}, coverage: Array[float]}.
func compute(tb: Node) -> Dictionary:
	var zones_res = tb.get("terrainZones")
	var texture_sets = tb.get("textureSets")
	if not zones_res or not texture_sets:
		push_error("TerrainAutoPaint: TerraBrush has no zones or texture sets.")
		return {}
	var zones: Array = zones_res.get("zones")
	var texture_count: int = texture_sets.get("textureSets").size()
	if texture_count == 0:
		push_error("TerrainAutoPaint: TerraBrush has no texture sets.")
		return {}
	if base_texture < 0 or base_texture >= texture_count:
		push_error("TerrainAutoPaint: base_texture is %d but there are only %d texture sets." % [base_texture, texture_count])
		return {}
	for r in rules:
		if r and (r.texture_index < 0 or r.texture_index >= texture_count):
			push_error("TerrainAutoPaint: rule '%s' uses texture %d but there are only %d texture sets." % [r.label, r.texture_index, texture_count])
			return {}

	var zones_size: float = float(tb.get("zonesSize"))
	var base_y: float = (tb as Node3D).global_position.y if tb is Node3D and tb.is_inside_tree() else 0.0

	# Heightmaps by zone position, for slope lookups that cross zone edges.
	var heightmaps := {}
	for z in zones:
		heightmaps[z.get("zonePosition")] = z.get("heightMapImage")

	var noise := FastNoiseLite.new()
	noise.seed = jitter_seed
	noise.frequency = 1.0 / jitter_scale

	var out_images := {}
	var coverage := []
	coverage.resize(texture_count)
	coverage.fill(0.0)
	var total_pixels := 0.0
	var image_count := int(ceil(texture_count / 4.0))

	for z in zones:
		var zpos: Vector2i = z.get("zonePosition")
		var hm: Image = z.get("heightMapImage")
		var splats: Array = z.get("splatmapsImage")
		if not hm or splats.size() < image_count:
			push_warning("TerrainAutoPaint: zone %s is missing a heightmap or splatmap image, skipped. (Paint it once with TerraBrush to create them.)" % [zpos])
			continue
		var w := hm.get_width()
		var h := hm.get_height()
		var cell := zones_size / float(w)  # meters per pixel

		var new_imgs: Array[Image] = []
		for i in image_count:
			new_imgs.append(Image.create_empty(w, h, false, Image.FORMAT_RGBA8))

		var weights := PackedFloat32Array()
		weights.resize(texture_count)
		for py in h:
			for px in w:
				var height := hm.get_pixel(px, py).r + base_y
				var gx := (_height_at(heightmaps, zpos, px + 1, py, w, h) - _height_at(heightmaps, zpos, px - 1, py, w, h)) / (2.0 * cell)
				var gz := (_height_at(heightmaps, zpos, px, py + 1, w, h) - _height_at(heightmaps, zpos, px, py - 1, w, h)) / (2.0 * cell)
				var slope := rad_to_deg(atan(sqrt(gx * gx + gz * gz)))

				# TerraBrush zones are centered on zonePosition * zonesSize.
				var world_x := (zpos.x - 0.5) * zones_size + px * cell
				var world_z := (zpos.y - 0.5) * zones_size + py * cell
				var n := noise.get_noise_2d(world_x, world_z)  # -1..1
				var jh := height + n * height_jitter
				var js := slope + n * slope_jitter

				weights.fill(0.0)
				weights[base_texture] = 1.0
				for r in rules:
					if not r:
						continue
					var f: float = r.weight(jh, js)
					if f <= 0.0:
						continue
					for t in texture_count:
						weights[t] *= (1.0 - f)
					weights[r.texture_index] += f

				for t in texture_count:
					coverage[t] += weights[t]
				total_pixels += 1.0
				for i in image_count:
					var c := Color(0, 0, 0, 0)
					for ch in 4:
						var t := i * 4 + ch
						if t < texture_count:
							c[ch] = weights[t]
					new_imgs[i].set_pixel(px, py, c)
		out_images[z] = new_imgs

	if total_pixels > 0.0:
		for t in texture_count:
			coverage[t] /= total_pixels
	return {"zones": out_images.keys(), "images": out_images, "coverage": coverage}


## Height at a pixel, looking into the neighbouring zone when past this zone's edge.
func _height_at(heightmaps: Dictionary, zpos: Vector2i, px: int, py: int, w: int, h: int) -> float:
	if px >= 0 and px < w and py >= 0 and py < h:
		return (heightmaps[zpos] as Image).get_pixel(px, py).r
	# Past this zone's edge: read from the neighbouring zone if there is one.
	var zp := zpos + Vector2i(floori(float(px) / w), floori(float(py) / h))
	var img: Image = heightmaps.get(zp)
	if img:
		return img.get_pixel(posmod(px, w), posmod(py, h)).r
	# No neighbour: clamp to this zone's edge.
	return (heightmaps[zpos] as Image).get_pixel(clampi(px, 0, w - 1), clampi(py, 0, h - 1)).r


func _backup_splatmaps(tb: Node, zones: Array) -> void:
	var dir: String = str(tb.get("dataPath")).path_join("autopaint_backup")
	DirAccess.make_dir_recursive_absolute(dir)
	for z in zones:
		for img in z.get("splatmapsImage"):
			if img and img.resource_path != "":
				ResourceSaver.save(img.duplicate(), dir.path_join(img.resource_path.get_file()))
	print("TerrainAutoPaint: backed up previous splatmaps to ", dir)


func _coverage_text(coverage: Array) -> String:
	var parts := []
	for t in coverage.size():
		parts.append("texture %d = %d%%" % [t, roundi(coverage[t] * 100.0)])
	return ", ".join(parts)
