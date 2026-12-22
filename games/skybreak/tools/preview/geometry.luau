--!nocheck
-- Flattens generated geometry for the preview renderer's JSON.

local Geometry = {}

local function round(v)
	return math.round(v * 1000) / 1000
end

function Geometry.pack(g, leafy)
	local out = { points = {}, faces = {}, normals = {}, corners = {}, size = { g.size.X, g.size.Y, g.size.Z }, leafy = leafy }
	for _, p in g.points do
		table.insert(out.points, round(p.X))
		table.insert(out.points, round(p.Y))
		table.insert(out.points, round(p.Z))
	end
	for _, n in g.normals do
		table.insert(out.normals, round(n.X))
		table.insert(out.normals, round(n.Y))
		table.insert(out.normals, round(n.Z))
	end
	for i, f in g.faces do
		for k = 1, 3 do
			table.insert(out.faces, f[k] - 1)
			table.insert(out.corners, g.corners[i][k] - 1)
		end
	end
	return out
end

return Geometry
