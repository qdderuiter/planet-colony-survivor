"""Opaque, vertex-coloured chips. Coordinates in metres relative to soil level."""
import math
import random

import bpy


# Linear RGB companions to the grey, teal and brown mineral facets.
PALETTE = ((.32, .31, .28), (.04, .29, .27), (.41, .23, .10))
# x, y, radius, palette index. Leave the skirt centre clear for the boulder.
LAYOUTS = {
	"pebbles": [(-.075, .015, .096, 0), (.089, -.047, .064, 1), (.105, .064, .043, 2)],
	"rock_skirt": [(-.45, -.22, .15, 1), (-.28, -.39, .091, 2),
		(-.135, -.48, .059, 0), (.24, -.43, .125, 0), (.42, -.34, .068, 1),
		(.49, .136, .094, 2), (-.15, .46, .11, 1), (-.32, .42, .057, 0)],
}


def stone_model(kind):
	rng = random.Random(109)
	verts, faces, colours = [], [], []
	for x, y, radius, tint in LAYOUTS[kind]:
		base = len(verts)
		angle = rng.random() * math.tau
		# A buried pentagon, chipped shoulder and offset crown. Each chip is closed.
		for i in range(5):
			a = angle + math.tau * i / 5
			r = radius * rng.uniform(.78, 1)
			dx, dy = r * math.cos(a), .79 * r * math.sin(a)
			k = .42 if i == 0 else .78
			verts.extend([(x + dx, y + dy, -.012),
				(x + k * dx, y + k * dy, radius * rng.uniform(.28, .54))])
		verts.append((x + .13 * radius, y, .69 * radius))
		for shade in [.56, .96] * 5 + [1.13]:
			colours.append(tuple(c * shade for c in PALETTE[tint]) + (1,))
		for i in range(5):
			a, b = base + 2 * i, base + 2 * ((i + 1) % 5)
			faces.extend([(a, b, b+1), (a, b+1, a+1), (a+1, b+1, base+10)])
		faces.append(tuple(range(base+8, base-1, -2)))

	mesh = bpy.data.meshes.new(kind)
	mesh.from_pydata(verts, [], faces)
	attr = mesh.color_attributes.new(name="Stone", type="FLOAT_COLOR", domain="POINT")
	for v, colour in zip(attr.data, colours):
		v.color = colour
	mat = bpy.data.materials.get("meadow_stone")
	if mat is None:
		mat = bpy.data.materials.new("meadow_stone")
		mat.use_nodes = True
		bsdf = mat.node_tree.nodes.get("Principled BSDF")
		bsdf.inputs["Roughness"].default_value = .92
		vertex = mat.node_tree.nodes.new("ShaderNodeVertexColor")
		vertex.layer_name = attr.name
		mat.node_tree.links.new(vertex.outputs["Color"], bsdf.inputs["Base Color"])
	mesh.materials.append(mat)
	obj = bpy.data.objects.new(kind, mesh)
	bpy.context.scene.collection.objects.link(obj)
	return obj
