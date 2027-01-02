-- plugins/local/adm/modules/json.lua — Minimal pure-Lua JSON decoder for ADM.
-- Contains ZERO game-specific values.

local M = {}

local function decode_str(s, i)
  local out = {}
  i = i + 1 -- skip opening quote
  while i <= #s do
    local c = s:sub(i, i)
    if c == '"' then
      return table.concat(out), i + 1
    elseif c == "\\" then
      local n = s:sub(i + 1, i + 1)
      if n == "n" then out[#out + 1] = "\n"; i = i + 2
      elseif n == "r" then out[#out + 1] = "\r"; i = i + 2
      elseif n == "t" then out[#out + 1] = "\t"; i = i + 2
      elseif n == '"' or n == "\\" or n == "/" then out[#out + 1] = n; i = i + 2
      elseif n == "b" then out[#out + 1] = "\b"; i = i + 2
      elseif n == "f" then out[#out + 1] = "\f"; i = i + 2
      elseif n == "u" then
        local hex = s:sub(i + 2, i + 5)
        local code = tonumber(hex, 16) or 32
        if code < 128 then
          out[#out + 1] = string.char(code)
        else
          out[#out + 1] = "?"
        end
        i = i + 6
      else
        error("invalid escape \\" .. n .. " at " .. i)
      end
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  error("unterminated string")
end

local function skip_ws(s, i)
  while i <= #s do
    local c = s:byte(i)
    if c == 32 or c == 9 or c == 10 or c == 13 then
      i = i + 1
    else
      break
    end
  end
  return i
end

local parse_val

local function parse_array(s, i)
  local arr = {}
  i = skip_ws(s, i + 1)
  if s:sub(i, i) == "]" then return arr, i + 1 end
  while i <= #s do
    local v
    v, i = parse_val(s, i)
    arr[#arr + 1] = v
    i = skip_ws(s, i)
    local c = s:sub(i, i)
    if c == "]" then return arr, i + 1 end
    if c ~= "," then error("expected ',' or ']' at " .. i) end
    i = skip_ws(s, i + 1)
  end
  error("unterminated array")
end

local function parse_object(s, i)
  local obj = {}
  i = skip_ws(s, i + 1)
  if s:sub(i, i) == "}" then return obj, i + 1 end
  while i <= #s do
    if s:sub(i, i) ~= '"' then error("expected string key at " .. i) end
    local k
    k, i = decode_str(s, i)
    i = skip_ws(s, i)
    if s:sub(i, i) ~= ":" then error("expected ':' at " .. i) end
    i = skip_ws(s, i + 1)
    local v
    v, i = parse_val(s, i)
    obj[k] = v
    i = skip_ws(s, i)
    local c = s:sub(i, i)
    if c == "}" then return obj, i + 1 end
    if c ~= "," then error("expected ',' or '}' at " .. i) end
    i = skip_ws(s, i + 1)
  end
  error("unterminated object")
end

parse_val = function(s, i)
  i = skip_ws(s, i)
  local c = s:sub(i, i)
  if c == '"' then return decode_str(s, i)
  elseif c == "{" then return parse_object(s, i)
  elseif c == "[" then return parse_array(s, i)
  elseif s:sub(i, i + 3) == "true" then return true, i + 4
  elseif s:sub(i, i + 4) == "false" then return false, i + 5
  elseif s:sub(i, i + 3) == "null" then return nil, i + 4
  else
    local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    if num and #num > 0 then
      local val = tonumber(num)
      if val ~= nil then return val, i + #num end
    end
    error("unexpected token at " .. i .. ": " .. s:sub(i, i + 12))
  end
end

function M.decode(s)
  local val, _ = parse_val(s, 1)
  return val
end

function M.load_file(path)
  local f, err = io.open(path, "r")
  if not f then return nil, err end
  local content = f:read("*a")
  f:close()
  local ok, res = pcall(M.decode, content)
  if not ok then return nil, res end
  return res, content
end

return M
