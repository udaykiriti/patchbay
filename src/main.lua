package.path = arg[0]:match("^(.*)/") .. "/?.lua"
local Song = require("song")

local HELP = [[
patchbay: a live-coding synth. Edit the song while it plays; a save is heard from the next bar.

  patchbay SONG.lua                                play until Ctrl+C
  patchbay SONG.lua --render OUT.wav [--seconds N] write a WAV file instead (default 30 seconds)
  patchbay --help

Examples are in examples/, the song functions are described in README.md.
]]

local function die(message, code)
  io.stderr:write("patchbay: ", message, "\n")
  os.exit(code or 1)
end

local path, out, seconds
local i = 1
while arg[i] do
  local a = arg[i]
  if a == "--help" or a == "-h" then
    io.write(HELP)
    os.exit(0)
  elseif a == "--render" then
    i = i + 1
    out = arg[i]
    -- The suffix check stops "--render song.lua" from overwriting the song.
    if not out or not out:lower():find("%.wav$") then die("--render needs a file name ending in .wav", 2) end
  elseif a == "--seconds" then
    i = i + 1
    seconds = tonumber(arg[i])
    if not seconds or not (seconds > 0 and seconds <= 36000) then die("--seconds needs a number up to 36000", 2) end
  elseif a:sub(1, 1) == "-" then
    die("unknown option " .. a .. "; see --help", 2)
  elseif path then
    die("only one song file, please; see --help", 2)
  else
    path = a
  end
  i = i + 1
end
if not path then
  io.stderr:write(HELP)
  os.exit(2)
end
if seconds and not out then die("--seconds only works with --render", 2) end

local changed = Song.watch(path)
local song, err = changed()
if not song then die(err or "cannot read " .. path .. ", or it is empty") end

if out then
  -- LuaJIT's own Ctrl+C handler prints a traceback; just end instead.
  local ffi = require("ffi")
  ffi.cdef "void (*signal(int, void (*)(int)))(int);"
  ffi.C.signal(2, ffi.cast("void (*)(int)", 0))
  local ok, write_err = require("wav")(song, out, seconds or 30)
  if not ok then die(write_err) end
else
  os.exit(require("live")(path, song, changed))
end
