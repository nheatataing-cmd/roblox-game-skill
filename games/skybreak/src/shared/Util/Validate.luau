--!strict
-- Validation helpers for RemoteEvent payloads. Every value that arrives from a
-- client is attacker-controlled, so check type, finiteness and range.

local Validate = {}

function Validate.number(value: any, min: number?, max: number?): boolean
	if type(value) ~= "number" then
		return false
	end
	if value ~= value or value == math.huge or value == -math.huge then
		return false
	end
	if min and value < min then
		return false
	end
	if max and value > max then
		return false
	end
	return true
end

function Validate.integer(value: any, min: number?, max: number?): boolean
	return Validate.number(value, min, max) and math.floor(value) == value
end

function Validate.string(value: any, maxLength: number?): boolean
	if type(value) ~= "string" then
		return false
	end
	return #value <= (maxLength or 64)
end

function Validate.vector3(value: any, maxMagnitude: number?): boolean
	if typeof(value) ~= "Vector3" then
		return false
	end
	local v = value :: Vector3
	if not (Validate.number(v.X) and Validate.number(v.Y) and Validate.number(v.Z)) then
		return false
	end
	if maxMagnitude and v.Magnitude > maxMagnitude then
		return false
	end
	return true
end

-- A direction vector: finite and roughly unit length.
function Validate.direction(value: any): boolean
	if not Validate.vector3(value) then
		return false
	end
	local m = (value :: Vector3).Magnitude
	return m > 0.9 and m < 1.1
end

function Validate.instance(value: any, className: string?): boolean
	if typeof(value) ~= "Instance" then
		return false
	end
	if className then
		return (value :: Instance):IsA(className)
	end
	return true
end

function Validate.boolean(value: any): boolean
	return type(value) == "boolean"
end

return Validate
