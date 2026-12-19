-- Run with `make test`. Makes no sound: the live tests put fake players first in PATH.
local root = (arg[0]:match("^(.*)/") or ".") .. "/.."
package.path = root .. "/src/?.lua"
local ffi = require("ffi")
local Song, Engine = require("song"), require("engine")
require("live") -- declares the C functions used below
local C = ffi.C
local RATE = Engine.RATE

local tmp = os.tmpname()
os.remove(tmp)
assert(os.execute("mkdir '" .. tmp .. "'") == 0)

local function read(path)
  local f = io.open(path, "rb")
  if not f then return "" end
  local s = f:read("*a")
  f:close()
  return s
end
local function write(path, s)
  local f = assert(io.open(path, "wb"))
  f:write(s)
  f:close()
end
local function sleep(seconds) C.poll(nil, 0, seconds * 1000) end
local function load(source) return assert(Song.load(source, "test.lua")) end
local function render(engine, count, chunk)
  local out, at = ffi.new("int16_t[?]", count), 0
  while at < count do
    local n = math.min(chunk or count, count - at)
    engine:render(out + at, n)
    at = at + n
  end
  return out
end
local function same(a, b, from, to)
  for i = from, to - 1 do if a[i] ~= b[i] then return false, i end end
  return true
end
local function broken(source, message)
  local song, err = Song.load(source, "test.lua")
  assert(not song, "loaded: " .. source)
  assert(err:find(message, 1, true), "got: " .. err)
end

local passed, failed = 0, 0
local function test(name, f)
  local ok, err = xpcall(f, debug.traceback)
  if ok then passed = passed + 1 else failed = failed + 1 end
  print((ok and "ok    " or "FAIL  ") .. name .. (ok and err and ": " .. err or ""))
  if not ok then print(err) end
end

test("pattern parsing", function()
  local s = Song.parse("x..X | .x", true)
  assert(#s == 6 and s[1].velocity == 0.7 and s[4].velocity == 1 and s[2] == false and s[6])
  s = Song.parse("a4 _ _ | . C4", false)
  assert(#s == 5 and s[1].length == 3 and s[1].freq == 440 and s[2] == false and s[4] == false)
  assert(math.abs(s[5].freq - 261.6256) < 1e-3)
  assert(Song.note_freq("eb3") == Song.note_freq("d#3"))
  broken('\nplay("sine", "c4 h4")', "test.lua:2: step 2: 'h4' is not a note")
  broken('play("sine", ". _")', "no note before it")
  broken('play("kick", "x.o")', "got 'o'")
  broken('play("kick", "  ")', "empty")
end)

test("bad values are refused", function()
  broken('play("kik", "x")', "unknown voice")
  broken('play("sine", "c4", {gian = 1})', "no option 'gian'")
  broken('play("kick", "x", {cutoff = 100})', "no option 'cutoff'")
  broken('play("sine", "c4", {gain = 90})', "gain must be a number from 0 to 2")
  broken('play("sine", "c4", {cutoff = 0/0})', "cutoff must be")
  broken('tempo(0)', "tempo must be")
  broken('tempo(20) delay(8)', "delay is longer")
  broken('for i = 1, 65 do play("kick", "x") end', "more than 64")
end)

test("events start on the exact sample", function()
  -- Noise with no attack is heard from its first sample. 130 bpm: steps are not whole samples.
  local out = render(Engine.new(load('tempo(130) play("noise", "x...x.x.", {attack = 0, decay = 0.02})')), RATE * 20)
  local step, i, checked = RATE * 60 / 130 / 4, 0, 0
  for k = 0, math.floor(RATE * 19 / step) do
    if k % 8 == 0 or k % 8 == 4 or k % 8 == 6 then
      while out[i] == 0 do i = i + 1 end
      assert(i == math.floor(k * step + 0.5), "step " .. k .. " at sample " .. i)
      i = i + math.floor(step * 0.9)
      checked = checked + 1
    end
  end
  return checked .. " events"
end)

test("pitch", function()
  for _, voice in ipairs {"sine", "saw", "square"} do
    for note, freq in pairs {a4 = 440, e2 = 82.407, c6 = 1046.502} do
      local out = render(Engine.new(load(('play("%s", "%s", {step = 16, sustain = 1})'):format(voice, note))), RATE * 4)
      local crossings = 0
      for i = 1, RATE * 4 - 1 do if out[i - 1] < 0 and out[i] >= 0 then crossings = crossings + 1 end end
      assert(math.abs(crossings / 4 - freq) <= 0.5, voice .. " " .. note .. ": " .. crossings / 4 .. " Hz")
    end
  end
end)

test("low-pass and delay", function()
  local function rms(source)
    local out, sum = render(Engine.new(load(source)), RATE), 0
    for i = 0, RATE - 1 do sum = sum + out[i] ^ 2 end
    return math.sqrt(sum / RATE)
  end
  local ratio = rms('play("sine", "c7", {step=16, sustain=1, cutoff=209.3})') / rms('play("sine", "c7", {step=16, sustain=1})')
  assert(ratio < 0.02, "a decade above the cutoff: " .. ratio) -- 12 dB/octave gives 0.01
  local out = render(Engine.new(load('delay(1, 0.5) play("noise", "x...............", {attack=0, decay=0.02, delay=1})')), RATE * 2)
  for i = 1, 3 do assert(out[i * 24000] ~= 0 and out[i * 24000 - 1] == 0, "echo " .. i) end
end)

test("output stays finite and at most 1.0", function()
  for _, x in ipairs {0.5, 1.4999, 1.5, 1.6, 3, 1e9, math.huge} do
    assert(Engine.limit(x) > 0 and Engine.limit(x) <= 1 and Engine.limit(-x) == -Engine.limit(x))
  end
  assert(Engine.limit(0/0) == 0)
  local loud = {"tempo(400) delay(1/16, 0.95)"}
  for _, voice in ipairs {"saw", "square", "sine"} do
    for i = 1, 20 do
      loud[#loud + 1] = ('play("%s", "c%d", {gain=2, step=1/16, attack=0, sustain=1, release=10, cutoff=%d, delay=1})')
        :format(voice, i % 9, i % 2 == 0 and 20 or 20000)
    end
  end
  loud[#loud + 1] = 'play("kick", "X", {gain=2, delay=1}) play("snare", "X", {gain=2, decay=10, delay=1})'
  local engine = Engine.new(load(table.concat(loud, "\n")))
  local start = os.clock()
  local out, peak, sum = render(engine, RATE * 5), 0, 0
  local speed = 5 / (os.clock() - start)
  for i = 0, RATE * 5 - 1 do peak = math.max(peak, math.abs(out[i])) sum = sum + math.abs(out[i]) end
  -- Integer samples cannot show a NaN or an overflow before the limiter, so look at the floating-point state as well.
  for i = 0, 2 ^ 18 - 1 do assert(math.abs(engine.ring[i]) < 1e6) end
  assert(peak <= 32767 and sum > 0)
  return ("peak %.4f; worst case of 128 notes at once renders at %.1fx real time"):format(peak / 32767, speed)
end)

local A = 'tempo(240) play("sine", "a3 c4 e4 a4") play("hat", "x.x.", {gain=0.2})'
local B = 'tempo(200) play("saw", "c3 . g3 .", {cutoff=900}) play("kick", "x...")'

-- What must be heard when B replaces A at the start of bar number `bar`, counted from 0.
local function switched(bar, count)
  local engine = Engine.new(load(A))
  local out = ffi.new("int16_t[?]", count)
  engine:render(out, bar * RATE - 1)
  engine:swap(load(B))
  engine:render(out + bar * RATE - 1, count - bar * RATE + 1)
  return out
end

test("output does not depend on the run or the block size", function()
  local count = RATE * 3
  local whole = render(Engine.new(load(A)), count)
  assert(same(whole, render(Engine.new(load(A)), count), 0, count))
  assert(same(whole, render(Engine.new(load(A)), count, 333), 0, count))
end)

test("reload starts at the bar", function()
  local old, count = render(Engine.new(load(A)), RATE * 4), RATE * 4
  local engine = Engine.new(load(A))
  local out = ffi.new("int16_t[?]", count)
  engine:render(out, 60000) -- inside bar 1, which ends at 96000
  engine:swap(load(B))
  engine:render(out + 60000, count - 60000)
  assert(same(old, out, 0, 96000))
  local ok, at = same(old, out, 96000, count)
  assert(not ok and at < 96000 + 100, "first difference at " .. tostring(at))
  assert(same(switched(2, count), out, 0, count))
end)

test("watching the file", function()
  local path = tmp .. "/watch.lua"
  write(path, A)
  local changed = Song.watch(path)
  assert(changed().tempo == 240 and changed() == nil)
  write(path, B:sub(1, 30)) -- half-written
  local song, err = changed()
  assert(song == nil and err:find("watch.lua:1:", 1, true), err)
  write(path, "")
  assert(select("#", changed()) == 0)
  os.remove(path)
  assert(select("#", changed()) == 0)
  write(path .. "~", B)
  os.rename(path .. "~", path)
  assert(changed().tempo == 200)
end)

test("endless loops are stopped", function()
  for _, source in ipairs {
    "while true do end", "repeat until false", "local i = 0 ::top:: i = i + 1 goto top",
    "local function f() return f() end f()", "for i = 1, math.huge do local x = math.sin(i) end",
    "local t = {} while true do t[#t + 1] = ('x'):rep(1000) end",
    "local s = ('x'):rep(1e4) s:gsub('x', function() while true do end end)",
    "while true do tempo(100) end",
  } do
    local start = os.clock()
    broken(source, "took too long")
    assert(os.clock() - start < 0.2, source)
  end
end)

test("songs cannot reach or damage the player", function()
  for _, name in ipairs {"os", "io", "ffi", "require", "debug", "jit", "package", "pcall", "load",
      "loadstring", "dofile", "setfenv", "getfenv", "getmetatable", "coroutine", "_G"} do
    load("assert(" .. name .. " == nil)")
  end
  load("math.floor = nil string.format = nil table.concat = nil")
  assert(math.floor and string.format and table.concat)
  broken("\27LJ\2", "")
end)

local function run(args) return os.execute(("'%s/patchbay' %s >'%s/out' 2>&1"):format(root, args, tmp)) / 256 end

test("command line and WAV file", function()
  local function u32(s, at) local a, b, c, d = s:byte(at, at + 3) return a + b * 256 + c * 65536 + d * 16777216 end
  for _, name in ipairs {"house", "night_drive", "euclid"} do
    local args = ("'%s/examples/%s.lua' --seconds 2.5 --render '%s/%s"):format(root, name, tmp, name)
    assert(run(args .. "1.wav'") == 0, read(tmp .. "/out"))
    assert(run(args .. "2.wav'") == 0)
    local wav = read(tmp .. "/" .. name .. "1.wav")
    assert(#wav == 44 + 2.5 * RATE * 2)
    assert(wav:sub(1, 4) == "RIFF" and u32(wav, 5) == #wav - 8 and wav:sub(9, 16) == "WAVEfmt ")
    assert(wav:sub(17, 36) == "\16\0\0\0\1\0\1\0\128\187\0\0\0\119\1\0\2\0\16\0")
    assert(wav:sub(37, 40) == "data" and u32(wav, 41) == #wav - 44)
    assert(wav == read(tmp .. "/" .. name .. "2.wav"), "two renders differ")
  end
  assert(run("--help") == 0 and read(tmp .. "/out"):find("--render", 1, true))
  write(tmp .. "/bad.lua", "play(")
  assert(run("'" .. tmp .. "/bad.lua'") == 1 and run("/nonexistent.lua") == 1 and run("") == 2)
  assert(run(("'%s/bad.lua' --render '%s/bad.lua'"):format(tmp, tmp)) == 2)
  assert(read(tmp .. "/bad.lua") == "play(")
end)

local function start(fakes)
  write(tmp .. "/live.lua", A)
  os.remove(tmp .. "/fake.raw")
  os.remove(tmp .. "/fake.log")
  local p = io.popen(("PATH='%s/tests/%s':\"$PATH\" FAKE_OUT='%s/fake' '%s/patchbay' '%s/live.lua' >/dev/null 2>'%s/err' & echo $!")
    :format(root, fakes, tmp, root, tmp, tmp))
  local pid = p:read("*n")
  p:close()
  for _ = 1, 100 do
    if #read(tmp .. "/fake.raw") > 0 then break end
    sleep(0.02)
  end
  local player = tonumber(read(tmp .. "/fake.log"):match("pid (%d+)"))
  assert(player, "the fake player did not start: " .. read(tmp .. "/err"))
  return pid, player
end
local function alive(pid) return C.kill(pid, 0) == 0 end
local function gone(pid)
  for _ = 1, 100 do
    if not alive(pid) then return true end
    sleep(0.02)
  end
  return false
end

test("live: broken saves, reload by rename, Ctrl+C", function()
  local pid, player = start("fake")
  sleep(0.5)
  write(tmp .. "/live.lua", "play(")
  sleep(0.3)
  write(tmp .. "/live.lua", "while true do end")
  sleep(0.5)
  write(tmp .. "/live.lua~", B)
  local heard = #read(tmp .. "/fake.raw") / 2
  os.rename(tmp .. "/live.lua~", tmp .. "/live.lua")
  sleep(2.5)
  C.kill(pid, 2)
  assert(gone(pid), "patchbay is still running")
  assert(gone(player), "the player is still running")

  local messages, log, raw = read(tmp .. "/err"), read(tmp .. "/fake.log"), read(tmp .. "/fake.raw")
  assert(messages:find("live.lua:1:", 1, true) and messages:find("took too long", 1, true), messages)
  assert(messages:find("stopped", 1, true), messages)
  assert(not log:find("underrun"), log)
  local count = math.floor(#raw / 2)
  local out = ffi.cast("const int16_t *", raw)
  local _, at = same(out, render(Engine.new(load(A)), count), 0, count)
  assert(at, "the new song was never heard")
  local bar = math.floor(at / RATE)
  assert(at - bar * RATE < 100, "switched at sample " .. at)
  assert(same(out, switched(bar, count), 0, count))
  local delay = bar - heard / RATE
  assert(delay < 1 + 0.5, "heard after " .. delay .. " s")
  return ("%.1f s captured, no underrun, save to sound %.2f s (a bar is 1 s)"):format(count / RATE, delay)
end)

test("live: falls back to aplay; kill -9 leaves no player", function()
  local pid, player = start("fake_broken")
  assert(read(tmp .. "/fake.log"):find("S16_LE", 1, true))
  C.kill(pid, 9)
  assert(gone(player))
end)

test("live: ends with an error when the player dies and no other works", function()
  local pid, player = start("fake_broken")
  C.kill(player, 9)
  assert(gone(pid))
  assert(read(tmp .. "/err"):find("no working player", 1, true))
end)

os.execute("rm -r '" .. tmp .. "'")
print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
