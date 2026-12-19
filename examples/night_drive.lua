-- Slow synthwave: Am F C G, one chord per bar.
tempo(96)
delay(0.5, 0.5)

play("kick",  "x... .... x.x. ....", {gain = 0.55})
play("snare", ".... X... .... X...", {gain = 0.35, decay = 0.35, delay = 0.15})
play("hat",   "x.x. x.x. x.x. x.xx", {gain = 0.2})

local chords = {
  {"a1", "a3", "c4", "e4"},
  {"f1", "a3", "c4", "f4"},
  {"c2", "g3", "c4", "e4"},
  {"g1", "g3", "b3", "d4"},
}

local bass, arp, pads = {}, {}, {{}, {}, {}}
for _, c in ipairs(chords) do
  bass[#bass + 1] = (c[1] .. " "):rep(8)
  arp[#arp + 1] = (c[2] .. " " .. c[3] .. " " .. c[4] .. " " .. c[3] .. " "):rep(4)
  for i = 1, 3 do table.insert(pads[i], c[i + 1]) end
end

play("saw", table.concat(bass), {step = 1/2, gain = 0.34, cutoff = 420, decay = 0.5})
play("square", table.concat(arp), {gain = 0.07, cutoff = 1500, decay = 0.2, delay = 0.4})
for _, pad in ipairs(pads) do
  play("saw", table.concat(pad, " "),
       {step = 4, gain = 0.06, cutoff = 900, attack = 0.3, decay = 1, sustain = 0.7, release = 0.4})
end

-- _ holds a note for another step (here an eighth)
play("sine", [[ e5 _ _ d5 c5 _ a4 _ | c5 _ _ _ a4 _ c5 d5 | e5 _ _ g5 e5 _ d5 c5 | d5 _ _ _ _ _ . .
                a5 _ _ g5 e5 _ d5 _ | c5 _ _ d5 c5 _ a4 _ | g4 _ c5 _ e5 _ d5 c5 | b4 _ _ _ _ _ . . ]],
     {step = 1/2, gain = 0.26, attack = 0.02, decay = 0.6, sustain = 0.5, release = 0.15, delay = 0.35})
