class_name WaterChunks extends Node3D
## Builds the water surface out of square chunks, so that those outside of the camera's view are
## culled by the engine. Detail is halved with every ring of chunks further away from the center.
##
## Each ring is a 4x4 grid of chunks twice as large as the previous ring's, without its inner 2x2
## chunks (which are covered by the previous rings). Hence, the same few meshes are shared by all.

const NUM_RINGS := 4
const INNER_HALF_EXTENT := 32.0 # Half extent of the innermost ring (in meters), doubles every ring.
const CULL_MARGIN := 20.0       # Waves move vertices away from the flat chunks (in meters).

enum Side { NONE, LEFT, RIGHT, BACK, FRONT } # Side which touches a more detailed ring (-X, +X, -Z, +Z).

## Size of the largest cells for a given size of the smallest cells (in meters).
static func get_coarsest_cell_size(cell_size : float) -> float:
	return cell_size * (1 << (NUM_RINGS - 1))

## (Re)builds all chunks. The settings of the provided [GeometryInstance3D] are applied to each one.
func build(cell_size : float, source : GeometryInstance3D) -> void:
	for child in get_children():
		child.queue_free()

	var resolution := roundi(INNER_HALF_EXTENT / 2.0 / cell_size)
	var meshes := {}
	for side in Side.values():
		meshes[side] = _create_chunk_mesh(resolution, side)

	for ring in NUM_RINGS:
		var scale_factor := cell_size * (1 << ring)
		var chunk_size := resolution * scale_factor
		for z in range(-2, 2):
			for x in range(-2, 2):
				var is_inner_x := x == -1 or x == 0
				var is_inner_z := z == -1 or z == 0
				if ring > 0 and is_inner_x and is_inner_z: continue

				var side := Side.NONE
				if ring > 0 and is_inner_z: side = Side.RIGHT if x < 0 else Side.LEFT
				elif ring > 0 and is_inner_x: side = Side.FRONT if z < 0 else Side.BACK

				var chunk := MeshInstance3D.new()
				chunk.mesh = meshes[side]
				chunk.material_override = source.material_override
				chunk.cast_shadow = source.cast_shadow
				chunk.sorting_offset = source.sorting_offset
				chunk.extra_cull_margin = CULL_MARGIN
				chunk.position = Vector3(x, 0.0, z) * chunk_size
				chunk.scale = Vector3(scale_factor, 1.0, scale_factor)
				add_child(chunk)

## Creates a flat grid of 1x1 cells. Cells along `stitched_side` get an additional vertex in the middle
## of their edge to line up with the neighboring ring's smaller cells, which avoids cracks.
static func _create_chunk_mesh(resolution : int, stitched_side : Side) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var row := resolution + 1
	for z in row:
		for x in row:
			vertices.push_back(Vector3(x, 0.0, z))

	for z in resolution:
		for x in resolution:
			# Corners in clockwise order (seen from above). Edge i goes from corner i to corner i+1.
			var corners := [z*row + x, z*row + x + 1, (z + 1)*row + x + 1, (z + 1)*row + x]
			var edge := -1
			if   stitched_side == Side.BACK  and z == 0:              edge = 0
			elif stitched_side == Side.RIGHT and x == resolution - 1: edge = 1
			elif stitched_side == Side.FRONT and z == resolution - 1: edge = 2
			elif stitched_side == Side.LEFT  and x == 0:              edge = 3

			if edge == -1:
				indices.append_array([corners[0], corners[1], corners[2], corners[0], corners[2], corners[3]])
			else:
				var middle := vertices.size()
				vertices.push_back((vertices[corners[edge]] + vertices[corners[(edge + 1) % 4]]) * 0.5)
				for i in range(1, 4):
					indices.append_array([middle, corners[(edge + i) % 4], corners[(edge + i + 1) % 4]])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
