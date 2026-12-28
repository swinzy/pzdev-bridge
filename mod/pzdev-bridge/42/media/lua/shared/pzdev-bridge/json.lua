-- Writes a value as JSON. What it refuses is listed in PROTOCOL.md, "Values".
local MAX_DEPTH = 20
local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function quote(text)
	return '"' .. text:gsub('[%c"\\]', function(char)
		return ESCAPES[char] or string.format("\\u%04x", string.byte(char))
	end) .. '"'
end

-- "list", "object", or nil for a table that JSON cannot hold
local function kindOf(value)
	local count, strings = 0, 0
	for key in pairs(value) do
		count = count + 1
		if type(key) == "string" then strings = strings + 1 end
	end
	if strings == count then return "object" end
	if strings > 0 then return nil end
	for i = 1, count do
		if value[i] == nil then return nil end
	end
	return "list"
end

local encode

local function encodeTable(value, path, above, depth)
	if above[value] then error(path .. " contains itself", 0) end
	if depth > MAX_DEPTH then error(path .. " has more than " .. MAX_DEPTH .. " levels", 0) end
	local kind = kindOf(value)
	if not kind then error(path .. " is neither a list without gaps nor a table with only string keys", 0) end
	above[value] = true
	local parts = {}
	if kind == "list" then
		for i, entry in ipairs(value) do
			parts[i] = encode(entry, path .. "[" .. i .. "]", above, depth + 1)
		end
	else
		for key, entry in pairs(value) do
			parts[#parts + 1] = quote(key) .. ": " .. encode(entry, path .. "." .. key, above, depth + 1)
		end
	end
	above[value] = nil
	local text = table.concat(parts, ", ")
	return kind == "list" and "[" .. text .. "]" or "{" .. text .. "}"
end

function encode(value, path, above, depth)
	local kind = type(value)
	if kind == "nil" then return "null" end
	if kind == "boolean" then return tostring(value) end
	if kind == "string" then return quote(value) end
	if kind == "number" then
		if value ~= value or value == 1 / 0 or value == -1 / 0 then error(path .. " is " .. tostring(value), 0) end
		return tostring(value)
	end
	if kind == "table" then return encodeTable(value, path, above, depth) end
	error(path .. " is a " .. kind .. ", which cannot be sent", 0)
end

-- Raises an error that says which part of the value cannot be written.
local function encodeValue(value)
	return encode(value, "value", {}, 1)
end

return { quote = quote, encode = encodeValue }
