"""Exports the generator assets in this folder to glTF (.glb) models for the Godot 3D game.

Run: `python tools/blender/export_glb.py --asset <name>[,<name>...]|trees|minerals|deposits|buildings|colonist|all`
(needs `pip install bpy pillow numpy`, headless, no Blender install). Names: see ASSETS below.
Output goes to assets/models/{trees,deposits,buildings,characters}/. 1 unit = 1 m, Y-up in the glb;
the front of a model faces +Z (toward the camera). Cycles bakes colour + normal into one atlas per
material group (decimated) for vegetation. Minerals use flat facets with vertex colours.
Buildings and the colonist keep plain Principled materials.

Use --asset lods after exporting the near models.
Use --asset meadow to export the vertex-coloured ground cover to assets/models/meadow/.
"""
import bpy
import os
import sys
import math

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(REPO, "assets", "models")
sys.path.insert(0, HERE)
import foliage

BAKE_SAMPLES = 16  # low: diffuse colour and normals only need a few samples
THREADS = 4  # CPU budget for the container


def _load(name):
	g = {}
	exec(open(os.path.join(REPO, "tools", "blender", name)).read(), g)
	return g


def _cycles(scene):
	scene.render.engine = "CYCLES"
	scene.cycles.device = "CPU"
	scene.cycles.samples = BAKE_SAMPLES
	scene.cycles.use_denoising = False
	scene.render.threads_mode = "FIXED"
	scene.render.threads = THREADS


def _select(obj):
	bpy.ops.object.select_all(action="DESELECT")
	obj.select_set(True)
	bpy.context.view_layer.objects.active = obj


def _bake_group(scene, highs, name, target_tris, size, ao_fold=False):
	"""Joins `highs` into one object, decimates a copy, bakes colour + normal into an atlas."""
	for o in highs:
		_select(o)
		bpy.ops.object.convert(target="MESH") if o.type != "MESH" else None
	bpy.ops.object.select_all(action="DESELECT")
	for o in highs:
		o.select_set(True)
	bpy.context.view_layer.objects.active = highs[0]
	dup = [o.copy() for o in highs]
	for d, o in zip(dup, highs):
		d.data = o.data.copy()
		scene.collection.objects.link(d)
	bpy.ops.object.select_all(action="DESELECT")
	for d in dup:
		d.select_set(True)
	bpy.context.view_layer.objects.active = dup[0]
	bpy.ops.object.join()
	low = bpy.context.view_layer.objects.active
	low.name = name
	tris = sum(len(p.vertices) - 2 for p in low.data.polygons)
	mod = low.modifiers.new("dec", "DECIMATE")
	mod.ratio = min(1.0, target_tris / max(tris, 1))
	_select(low)
	bpy.ops.object.modifier_apply(modifier="dec")
	bpy.ops.object.mode_set(mode="EDIT")
	bpy.ops.mesh.select_all(action="SELECT")
	bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.01)
	bpy.ops.object.mode_set(mode="OBJECT")
	low.data.materials.clear()
	mat = bpy.data.materials.new(name + "_baked")
	mat.use_nodes = True
	nt = mat.node_tree
	col_img = bpy.data.images.new(name + "_col", size, size)
	nrm_img = bpy.data.images.new(name + "_nrm", size, size)
	nrm_img.colorspace_settings.name = "Non-Color"
	tex = nt.nodes.new("ShaderNodeTexImage")
	tex.image = col_img
	low.data.materials.append(mat)
	nt.nodes.active = tex
	bpy.ops.object.select_all(action="DESELECT")
	for o in highs:
		o.select_set(True)
	low.select_set(True)
	bpy.context.view_layer.objects.active = low
	bpy.ops.object.bake(type="DIFFUSE", pass_filter={"COLOR"}, use_selected_to_active=True,
		cage_extrusion=0.03, max_ray_distance=0.2, margin=8)
	if ao_fold:
		_fold_ao(col_img, low, highs, size, bpy.data.images.new(name + "_ao", size, size))
	tex.image = nrm_img
	bpy.ops.object.bake(type="NORMAL", use_selected_to_active=True, cage_extrusion=0.03,
		max_ray_distance=0.2, margin=8)
	# Final material: baked colour + normal map into Principled.
	bsdf = nt.nodes["Principled BSDF"]
	t_col = nt.nodes.new("ShaderNodeTexImage")
	t_col.image = col_img
	t_n = nt.nodes.new("ShaderNodeTexImage")
	t_n.image = nrm_img
	nm = nt.nodes.new("ShaderNodeNormalMap")
	nt.links.new(t_col.outputs["Color"], bsdf.inputs["Base Color"])
	nt.links.new(t_n.outputs["Color"], nm.inputs["Color"])
	nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
	nt.nodes.remove(tex)
	bsdf.inputs["Roughness"].default_value = 0.8
	return low


def _fold_ao(col_img, low, highs, size, ao_img):
	"""Bakes ambient occlusion and multiplies it into the colour atlas; also tames saturated specks."""
	import numpy as np
	mat = low.data.materials[0]
	tex = [n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE"][0]
	tex.image = ao_img
	bpy.ops.object.bake(type="AO", use_selected_to_active=True, cage_extrusion=0.03, max_ray_distance=0.2, margin=8)
	c = np.array(col_img.pixels[:], dtype=np.float32).reshape(-1, 4)
	a = np.array(ao_img.pixels[:], dtype=np.float32).reshape(-1, 4)
	occ = 0.55 + 0.45 * a[:, 0:1]
	rgb = c[:, :3]
	lum = (rgb * np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)).sum(axis=1, keepdims=True)
	sat_cap = 0.55  # pull very saturated specks toward grey: azurite baked as bright blue dots
	hi = rgb.max(axis=1, keepdims=True)
	lo = rgb.min(axis=1, keepdims=True)
	sat = (hi - lo) / np.maximum(hi, 1e-4)
	k = np.where(sat > sat_cap, sat_cap / np.maximum(sat, 1e-4), 1.0)
	rgb = lum + (rgb - lum) * k
	c[:, :3] = np.clip(rgb * occ, 0.0, 1.0)
	col_img.pixels.foreach_set(c.ravel())
	tex.image = col_img


def _export(objs, path, image_format="JPEG"):
	bpy.ops.object.select_all(action="DESELECT")
	for o in objs:
		o.select_set(True)
	bpy.context.view_layer.objects.active = objs[0]
	bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True,
		export_yup=True, export_image_format=image_format, export_image_quality=90, export_apply=True)
	print("exported", path, os.path.getsize(path) // 1024, "KB",
		sum(len(o.data.polygons) for o in objs), "faces")


def _meshes(scene):
	"""The model's own meshes. `res_*` is the sprite scene's ground contact (shadow catcher, soil mound,
	grass, pebbles): in 3D the terrain shader draws the soil ring, so none of it is exported."""
	return [o for o in scene.collection.all_objects
		if o.type == "MESH" and not o.name.startswith("res_") and len(o.data.materials) > 0]


def _out(category, name):
	d = os.path.join(OUT, category)
	os.makedirs(d, exist_ok=True)
	return os.path.join(d, name + ".glb")


def export_resource(kind, tris_by_mat, size, outname, category, single=False, variant=0):
	g = _load("resource_sprites.py")
	g["setup"]()
	g["build"](kind, variant)
	scene = g["S"]["scene"]
	_cycles(scene)
	if bpy.context.window:
		bpy.context.window.scene = scene
	highs = _meshes(scene)
	groups = {}
	for o in highs:
		groups.setdefault("all" if single else (o.data.materials[0].name if o.data.materials else "x"), []).append(o)
	lows = []
	for i, (mname, objs) in enumerate(groups.items()):
		lows.append(_bake_group(scene, objs, "%s_%d" % (outname, i), tris_by_mat(mname), size, ao_fold=single))
	for o in highs:
		o.hide_set(True)
		o.hide_viewport = True
	_export(lows, _out(category, outname))


TREE_LEAF_STOPS = {
	"tree_jungle": [(0.0, (0.015, 0.12, 0.03)), (0.45, (0.04, 0.28, 0.06)), (0.8, (0.12, 0.42, 0.06)), (1.0, (0.3, 0.5, 0.08))],
	"tree_golden": [(0.0, (0.42, 0.14, 0.02)), (0.45, (0.78, 0.40, 0.03)), (0.85, (0.95, 0.66, 0.10)), (1.0, (1.0, 0.82, 0.3))],
}


def export_tree_cards(kind, outname, tris_trunk=2500, size=1024, seed=0):
	"""Tree with a baked trunk and a crown of alpha leaf cards (see foliage.py)."""
	import random as _r
	g = _load("resource_sprites.py")
	stops = TREE_LEAF_STOPS[kind]
	tex_path = os.path.join(bpy.app.tempdir, outname + "_leaves.png")
	g["setup"]()
	leaf_mat = g["mat_leaf"](kind + "_cluster_leaf", stops, translucency=0.35)
	foliage.render_cluster(g, leaf_mat, tex_path, seed)
	crowns = []
	leaf_size = [0.17]

	def fake_leaf_cloud(leaves, rng, center, radii, count, size_, **kw):
		crowns.append((tuple(center), tuple(radii), count))
		leaf_size[0] = size_
	g["leaf_cloud"] = fake_leaf_cloud
	g["setup"]()
	g["build"](kind, 0)
	scene = g["S"]["scene"]
	_cycles(scene)
	if bpy.context.window:
		bpy.context.window.scene = scene
	trunks = _meshes(scene)
	low = _bake_group(scene, trunks, outname + "_trunk", tris_trunk, size // 2)
	mat = foliage.foliage_material(tex_path, "foliage_" + outname)
	cards = foliage.make_cards(crowns, mat, outname + "_crown", _r.Random(seed), leaf_size[0])
	scene.collection.objects.link(cards)
	for o in trunks:
		o.hide_set(True)
	_export([low, cards], _out("trees", outname), image_format="AUTO")


# ---------------------------------------------------------------- colonist

def export_colonist():
	import colonist_model
	import colonist_motion

	rig = colonist_model.build()
	colonist_motion.animate(rig)
	path = _out("characters", "colonist")
	bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_yup=True,
		export_animations=True, export_animation_mode="NLA_TRACKS", export_force_sampling=True,
		export_frame_range=False, export_def_bones=False, export_vertex_color="ACTIVE")
	print("exported", path, os.path.getsize(path) // 1024, "KB")


# ---------------------------------------------------------------- registry

import minerals

MINERALS = list(minerals.MINERALS)
ASSETS = {}
for _k in MINERALS:
	ASSETS[_k] = (lambda k=_k: _export([minerals.build(k)], _out("deposits", k)))
for _v in range(3):
	ASSETS["plant_%d" % _v] = (lambda v=_v: export_resource("plant", lambda m: 2500, 512, "plant_%d" % v, "deposits", single=True, variant=v))
ASSETS["tree_jungle"] = lambda: export_tree_cards("tree_jungle", "tree_jungle")
ASSETS["tree_golden"] = lambda: export_tree_cards("tree_golden", "tree_golden", tris_trunk=2000)
ASSETS["tree_palm"] = lambda: export_resource("tree_palm", lambda m: 7000 if "leaf" in m else 2500, 1024, "tree_palm", "trees")
ASSETS["colonist"] = export_colonist


def _building(name):
	import building_models
	building_models.export(name, _out("buildings", name), _export_plain)


def _export_plain(objs, path):
	bpy.ops.object.select_all(action="DESELECT")
	for o in objs:
		o.select_set(True)
	bpy.context.view_layer.objects.active = objs[0]
	bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True,
		export_apply=True, export_image_format="JPEG", export_extras=True)
	print("exported", path, os.path.getsize(path) // 1024, "KB")


BUILDINGS = ["crate", "smelter", "drill", "drone_hub", "solar", "battery", "crash_pod", "drone",
	"refinery", "fabricator", "shore_pump", "silo", "burner_gen", "vein_extractor", "grow_dome", "habitat", "signal_spire"]
for _b in BUILDINGS:
	ASSETS[_b] = (lambda b=_b: _building(b))

def export_stones(kind):
	from meadow_stones import stone_model
	_export([stone_model(kind)], _out("meadow", kind))


STONES = ["pebbles", "rock_skirt"]
for _k in STONES:
	ASSETS[_k] = (lambda k=_k: export_stones(k))

for _k in foliage.MEADOW:
	ASSETS[_k] = (lambda k=_k: _export([foliage.meadow_model(k)], _out("meadow", k)))

import model_lods

for _category, _models in model_lods.RATIOS.items():
	for _name in _models:
		ASSETS[_name + "_lod"] = lambda c=_category, n=_name: model_lods.export_lod(OUT, c, n)

GROUPS = {
	"lods": [k for k in ASSETS if k.endswith("_lod")],
	"meadow": list(foliage.MEADOW) + STONES,
	"trees": [k for k in ASSETS if k.startswith("tree_")],
	"minerals": MINERALS,
	"deposits": MINERALS + ["plant_0", "plant_1", "plant_2"],
	"buildings": BUILDINGS,
	"all": list(ASSETS),
}

if __name__ == "__main__":
	which = sys.argv[sys.argv.index("--asset") + 1] if "--asset" in sys.argv else "all"
	names = []
	for w in which.split(","):
		names += GROUPS.get(w, [w])
	for n in names:
		print("== exporting", n)
		ASSETS[n]()
