-- Song files: pattern parsing, the functions a song can call, and guarded loading.
local M = {}

local MAX_SECONDS = 0.1 -- CPU time for one load; must stay below the audio buffer in live.lua
local MAX_TRACKS = 64
local MAX_DELAY = 5 -- seconds; must fit the ring buffer in engine.lua

local RANGE = {
  gain = {0, 2}, attack = {0, 10}, decay = {0.005, 10}, sustain = {0, 1}, release = {0, 10},
  cutoff = {20, 20000}, delay = {0, 1}, step = {1/16, 16},
}
local DEFAULT = {gain = 0.5, attack = 0.002, sustain = 0, release = 0.05, cutoff = 20000, delay = 0, step = 1/4}

-- A voice is one or more layers. Layers with a fixed freq (or noise) are hit with x, others play notes.
local VOICES = {
  sine   = {{osc = "sine", decay = 0.4}},
  saw    = {{osc = "saw", decay = 0.4}},
  square = {{osc = "square", decay = 0.4}},
  noise  = {{osc = "noise", decay = 0.1}},
  kick   = {{osc = "sine", freq = 48, sweep = 5, decay = 0.45, level = 2}},
  snare  = {{osc = "sine", freq = 185, sweep = 0.6, decay = 0.14, level = 0.9},
            {osc = "noise", highpass = 1800, decay = 0.22, level = 0.7}},
  hat    = {{osc = "noise", highpass = 7500, decay = 0.07, level = 0.7}},
}
local HIT = {noise = true, kick = true, snare = true, hat = true}
local DRUM_OPTION = {gain = true, decay = true, delay = true, step = true}

local chunk -- source name of the song being loaded, to find its line in errors

local function fail(...)
  local where, level = "", 2
  while chunk do
    local info = debug.getinfo(level, "Sl")
    if not info then break end
    if info.source == chunk then where = info.short_src .. ":" .. info.currentline .. ": " break end
    level = level + 1
  end
  error(where .. string.format(...), 0)
end

local function number(name, v, lo, hi)
  -- "not (v >= lo)" also rejects NaN
  if type(v) ~= "number" or not (v >= lo and v <= hi) then
    fail("%s must be a number from %g to %g, got %s", name, lo, hi, tostring(v))
  end
  return v
end

local SEMITONE = {c = 0, d = 2, e = 4, f = 5, g = 7, a = 9, b = 11}

function M.note_freq(name)
  local letter, accidental, octave = name:lower():match("^([a-g])([#b]?)([0-8])$")
  if not letter then return nil end
  local n = SEMITONE[letter] + (accidental == "#" and 1 or accidental == "b" and -1 or 0) + octave * 12
  return 440 * 2 ^ ((n - 57) / 12) -- a4 is 57
end

-- Returns a list with one entry per step: false for a rest, else {velocity=, freq=, length= in steps}.
function M.parse(pattern, is_hit)
  if type(pattern) ~= "string" then fail("pattern must be a string, got %s", type(pattern)) end
  local steps, last = {}, nil
  for token in pattern:gsub("|", " "):gmatch(is_hit and "%S" or "%S+") do
    local step = false
    if token == "_" and not is_hit then
      if not last then fail("step %d: _ has no note before it to hold", #steps + 1) end
      last.length = last.length + 1
    elseif token == "." then
      last = nil
    else
      if is_hit then
        local velocity = token == "x" and 0.7 or token == "X" and 1
        if not velocity then fail("step %d: expected x, X or . but got '%s'", #steps + 1, token) end
        step = {velocity = velocity, length = 1}
      else
        local freq = M.note_freq(token)
        if not freq then fail("step %d: '%s' is not a note such as c4, eb3 or f#2", #steps + 1, token) end
        step = {velocity = 1, freq = freq, length = 1}
      end
      last = step
    end
    steps[#steps + 1] = step
  end
  if #steps == 0 then fail("pattern is empty") end
  return steps
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

-- Runs the song source and returns {tempo=, tracks=, delay_time=, feedback=}, or nil and a message.
function M.load(source, name)
  local song = {tempo = 120, tracks = {}, delay_beats = 0.75, feedback = 0.4}
  local env = {
    -- copies, so that a song cannot break the player's own libraries
    math = copy(math), string = copy(string), table = copy(table),
    ipairs = ipairs, pairs = pairs, next = next, select = select, type = type, unpack = unpack,
    tonumber = tonumber, tostring = tostring, assert = assert, error = error,
    -- no pcall or coroutine: a song could catch the time limit and loop on
  }
  function env.print(...)
    local out = {}
    for i = 1, select("#", ...) do out[i] = tostring((select(i, ...))) end
    io.stderr:write(table.concat(out, "\t"), "\n")
  end
  function env.tempo(bpm) song.tempo = number("tempo", bpm, 20, 400) end
  function env.delay(beats, feedback)
    song.delay_beats = number("delay time", beats, 1/16, 16)
    song.feedback = number("delay feedback", feedback or 0.4, 0, 0.95)
  end
  function env.play(voice, pattern, options)
    local layers = VOICES[voice]
    if not layers then fail("unknown voice '%s'", tostring(voice)) end
    if #song.tracks == MAX_TRACKS then fail("more than %d play() calls", MAX_TRACKS) end
    if options ~= nil and type(options) ~= "table" then fail("options must be a table") end
    local track = copy(DEFAULT)
    for k, v in pairs(options or {}) do
      local range = RANGE[k]
      if not range or (layers[1].freq or layers[1].highpass) and not DRUM_OPTION[k] then
        fail("%s has no option '%s'", voice, tostring(k))
      end
      track[k] = number(k, v, range[1], range[2])
    end
    track.layers = layers
    track.steps = M.parse(pattern, HIT[voice])
    song.tracks[#song.tracks + 1] = track
  end

  chunk = "@" .. name
  local run, err = load(source, chunk, "t", env)
  if not run then return nil, err end
  math.randomseed(1) -- the same file always gives the same song
  jit.off(run, true) -- hooks do not fire in compiled code
  local deadline = os.clock() + MAX_SECONDS
  debug.sethook(function()
    if os.clock() > deadline then fail("song took too long to load (endless loop?)") end
  end, "", 100)
  local ok
  ok, err = pcall(run)
  debug.sethook()
  if ok and song.delay_beats * 60 / song.tempo > MAX_DELAY then
    ok, err = false, name .. ": delay is longer than " .. MAX_DELAY .. " seconds"
  end
  if not ok then return nil, tostring(err) end
  return song
end

-- Returns a function that gives a song after the file changed, nil and a message if the new
-- version is broken, and nothing at all otherwise.
function M.watch(path)
  local last
  return function()
    -- Comparing content, not mtime, also covers saving by rename and two saves in one second.
    local file = io.open(path, "rb")
    local source = file and file:read(1048576)
    if file then file:close() end
    -- Missing or blank: an editor is between truncating and writing.
    if not source or source == last or not source:find("%S") then return end
    last = source
    return M.load(source, path)
  end
end

return M
