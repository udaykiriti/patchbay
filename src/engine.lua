-- Turns a song into mono 16-bit samples. No I/O and no clock, so output is deterministic.
local ffi = require("ffi")
local bit = require("bit")
local floor, min, max, sin, pi = math.floor, math.min, math.max, math.sin, math.pi
local bxor, lshift, rshift = bit.bxor, bit.lshift, bit.rshift

local RATE = 48000
local BLOCK = 512
local MAX_NOTES = 128 -- sounding at once; the oldest is dropped, to keep rendering in real time
local RING = 2 ^ 18 -- delay line, 5.4 s

local Engine = {RATE = RATE, BLOCK = BLOCK}
Engine.__index = Engine

-- Rounds off the jump of a saw or square (polyBLEP), which would otherwise alias harshly.
local function blep(p, dt)
  if p < dt then p = p / dt return p + p - p * p - 1 end
  if p > 1 - dt then p = (p - 1) / dt return p * p + p + p + 1 end
  return 0
end

-- phase 0..1, phase step, noise state -> sample, noise state
local OSC = {}
function OSC.sine(p, dt, s) return sin(2 * pi * p), s end
function OSC.saw(p, dt, s) return 2 * p - 1 - blep(p, dt), s end
function OSC.square(p, dt, s)
  local q = p < 0.5 and p + 0.5 or p - 0.5
  return (p < 0.5 and 1 or -1) + blep(p, dt) - blep(q, dt), s
end
function OSC.noise(p, dt, s) -- xorshift32
  s = bxor(s, lshift(s, 13))
  s = bxor(s, rshift(s, 17))
  s = bxor(s, lshift(s, 5))
  return s / 2147483648, s
end

function Engine.new(song)
  return setmetatable({
    song = song, frame = 0, bar = -1, next_bar = 0, seed = 0,
    queue = {}, queued = 1, notes = {},
    dry = ffi.new("double[?]", BLOCK), wet = ffi.new("double[?]", BLOCK),
    ring = ffi.new("double[?]", RING),
  }, Engine)
end

-- The new song takes over at the next bar; notes already sounding ring out.
function Engine:swap(song) self.pending = song end

local function new_note(track, layer, step, start, beat, seed)
  local decay = (track.decay or layer.decay) * RATE
  local attack = max(1, track.attack * RATE)
  local g = math.tan(pi * (layer.highpass or track.cutoff) / RATE)
  local a1 = 1 / (1 + g * (g + math.sqrt(2)))
  -- Without sustain a note rings for its whole decay, however short the step.
  local fade, stop = 0.005 * RATE, attack + decay
  if track.sustain > 0 then
    fade = max(0.002, track.release) * RATE
    stop = step.length * track.step * beat + fade
  end
  return {
    start = start, n = 0, stop = floor(stop), fade = 1 / fade,
    osc = OSC[layer.osc], phase = 0, inc = (layer.freq or step.freq or 0) / RATE,
    sweep = layer.sweep or 0, noise = bit.tobit(seed * 40503 + 1),
    attack = attack, sustain = track.sustain, fall = 1, fall_by = 0.001 ^ (1 / decay), -- -60 dB
    gain = track.gain * step.velocity * (layer.level or 1), send = track.delay,
    a1 = a1, a2 = g * a1, a3 = g * g * a1, s1 = 0, s2 = 0, high = layer.highpass and 1 or 0,
  }
end

function Engine:start_bar()
  if self.pending then self.song, self.pending = self.pending, nil end
  local song = self.song
  local beat = 60 / song.tempo * RATE
  local first = self.next_bar -- kept fractional so that rounding never adds up
  self.bar = self.bar + 1
  self.next_bar = first + 4 * beat
  self.delay = max(1, floor(song.delay_beats * beat + 0.5))
  local queue = {}
  local from = self.bar * 4
  for _, track in ipairs(song.tracks) do
    -- Steps count from the start of playback: long patterns run across bars and survive a reload.
    local k = math.ceil(from / track.step - 1e-6)
    while k * track.step < from + 4 - 1e-6 do
      local step = track.steps[k % #track.steps + 1]
      if step then
        local start = floor(first + (k * track.step - from) * beat + 0.5)
        start = max(self.frame, min(start, floor(self.next_bar + 0.5) - 1))
        for _, layer in ipairs(track.layers) do
          self.seed = self.seed % 50000 + 1
          local note = new_note(track, layer, step, start, beat, self.seed)
          note.order = #queue -- makes the sort below stable
          queue[#queue + 1] = note
        end
      end
      k = k + 1
    end
  end
  table.sort(queue, function(a, b)
    if a.start ~= b.start then return a.start < b.start end
    return a.order < b.order
  end)
  self.queue, self.queued = queue, 1
end

-- Adds one note to dry/wet for samples from..to-1; returns true once it has ended.
local function render_note(v, dry, wet, from, to)
  local osc, n, phase, inc, sweep, noise = v.osc, v.n, v.phase, v.inc, v.sweep, v.noise
  local rise, attack, sustain, fall, fall_by = 1 / v.attack, v.attack, v.sustain, v.fall, v.fall_by
  local a1, a2, a3, s1, s2, high, low = v.a1, v.a2, v.a3, v.s1, v.s2, v.high, 1 - v.high
  local stop, fade, gain, send = v.stop, v.fade, v.gain, v.send
  to = min(to, from + stop - n)
  for i = from, to - 1 do
    local x
    x, noise = osc(phase, inc, noise)
    phase = phase + inc * (1 + sweep)
    phase = phase - floor(phase)
    sweep = sweep * 0.9985 -- pitch drop of kick and snare, about 15 ms
    -- 12 dB/octave state variable filter, stable at any cutoff
    local d = x - s2
    local band = a1 * s1 + a2 * d
    local lp = s2 + a2 * s1 + a3 * d
    s1 = 2 * band - s1
    s2 = 2 * lp - s2
    x = low * lp + high * (x - 1.4142135623731 * band - lp)
    n = n + 1
    if n > attack then fall = fall * fall_by end
    x = x * gain * min(n * rise, 1) * (sustain + (1 - sustain) * fall) * min((stop - n) * fade, 1)
    dry[i] = dry[i] + x
    wet[i] = wet[i] + x * send
  end
  v.n, v.phase, v.sweep, v.noise, v.fall, v.s1, v.s2 = n, phase, sweep, noise, fall, s1, s2
  return n >= stop
end

-- Soft limiter: cubic up to 1.5, flat above, so the result never passes 1. NaN becomes silence.
function Engine.limit(x)
  if x ~= x then return 0 end
  x = max(-1.5, min(1.5, x))
  return x - x * x * x * (4 / 27)
end
local limit = Engine.limit

local function mix(out, at, count, dry, wet, ring, frame, delay, feedback)
  for i = 0, count - 1 do
    local echo = ring[(frame + i - delay) % RING]
    local back = wet[i] + echo * feedback
    if back < 1e-15 and back > -1e-15 then back = 0 end -- denormal numbers are very slow
    ring[(frame + i) % RING] = back
    out[at + i] = floor(limit(dry[i] + echo) * 32767 + 0.5)
  end
end

-- Writes count samples to out, an int16_t array.
function Engine:render(out, count)
  local done = 0
  while done < count do
    if self.frame >= floor(self.next_bar + 0.5) then self:start_bar() end
    local size = min(BLOCK, count - done, floor(self.next_bar + 0.5) - self.frame)
    ffi.fill(self.dry, BLOCK * 8)
    ffi.fill(self.wet, BLOCK * 8)
    local notes, queue = self.notes, self.queue
    while queue[self.queued] and queue[self.queued].start < self.frame + size do
      notes[#notes + 1] = queue[self.queued]
      self.queued = self.queued + 1
    end
    while #notes > MAX_NOTES do table.remove(notes, 1) end
    local kept = 0
    for i = 1, #notes do
      local v = notes[i]
      notes[i] = nil
      if not render_note(v, self.dry, self.wet, max(0, v.start - self.frame), size) then
        kept = kept + 1
        notes[kept] = v
      end
    end
    mix(out, done, size, self.dry, self.wet, self.ring, self.frame, self.delay, self.song.feedback)
    self.frame = self.frame + size
    done = done + size
  end
end

return Engine
