-- Renders a song to a mono 16-bit WAV file.
local ffi = require("ffi")
local Engine = require("engine")

local function le(value, bytes)
  local out = {}
  for i = 1, bytes do out[i] = string.char(value % 256) value = math.floor(value / 256) end
  return table.concat(out)
end

return function(song, path, seconds)
  local frames = math.floor(seconds * Engine.RATE + 0.5)
  local file, err = io.open(path, "wb")
  if not file then return nil, err end
  local ok
  ok, err = file:write("RIFF", le(36 + frames * 2, 4), "WAVEfmt ", le(16, 4), le(1, 2), le(1, 2),
    le(Engine.RATE, 4), le(Engine.RATE * 2, 4), le(2, 2), le(16, 2), "data", le(frames * 2, 4))
  local engine, size = Engine.new(song), 65536
  local samples = ffi.new("int16_t[?]", size)
  while ok and frames > 0 do
    local count = math.min(size, frames)
    engine:render(samples, count)
    ok, err = file:write(ffi.string(samples, count * 2))
    frames = frames - count
  end
  local closed, close_err = file:close()
  if not (ok and closed) then return nil, err or close_err end
  return true
end
