-- Songs are plain Lua, so patterns can be computed. Here: evenly spread hits and a D minor pentatonic walk.
tempo(108)
delay(0.75, 0.6)

-- n hits spread over steps, e.g. spread("x", 3, 8) is "x . . x . . x ."
local function spread(hit, n, steps)
  local out = {}
  for i = 0, steps - 1 do out[#out + 1] = (i * n) % steps < n and hit or "." end
  return table.concat(out, " ")
end

play("kick",  spread("x", 3, 8), {gain = 0.5})
play("snare", "........x.......", {gain = 0.3, delay = 0.2})
play("hat",   spread("x", 11, 16), {gain = 0.2})
play("noise", spread("x", 5, 16), {gain = 0.08, cutoff = 3000, decay = 0.05, delay = 0.5})

play("saw", spread("d2", 3, 8) .. spread(" d2", 5, 8) .. " " .. spread("bb1", 3, 8) .. spread(" c2", 5, 8),
     {gain = 0.36, cutoff = 500, decay = 0.4})

-- The random walk is the same on every load; change the 5 to hear another one.
math.randomseed(5)
local scale = {"d4", "f4", "g4", "a4", "c5", "d5", "f5", "g5"}
local at, melody = 4, {}
for i = 1, 32 do
  at = math.max(1, math.min(#scale, at + math.random(-2, 2)))
  melody[i] = (i % 2 == 1 or math.random() < 0.3) and scale[at] or "."
end
play("square", table.concat(melody, " "), {gain = 0.12, cutoff = 2200, decay = 0.3, delay = 0.5})
