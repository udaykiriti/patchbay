-- House in A minor. Try: comment out a play(), or change the bass cutoff, and save.
tempo(122)
delay(0.75, 0.45) -- dotted eighth echo

play("kick",  "x... x... x... x...", {gain = 0.5})
play("snare", ".... x... .... x..x | .... x... .... x...", {gain = 0.32})
play("hat",   "..x. ..x. ..x. ..xx", {gain = 0.4, decay = 0.12})
play("hat",   "x.x. x.x. x.x. x.x.", {gain = 0.12})

play("saw", [[ a1 .  a1 a2 .  a1 .  c2 | .  a1 .  a2 g1 .  g2 .
               f1 .  f1 f2 .  f1 .  a1 | .  g1 .  g2 g1 .  b1 . ]],
     {gain = 0.34, cutoff = 480, decay = 0.35})

-- Off-beat chords: one play() per chord note. Am7, then Fmaj7 to G.
for _, line in ipairs {
  ". . g3 . . . g3 . | . . g3 . . g3 . . | . . e3 . . . e3 . | . . f3 . . f3 . .",
  ". . c4 . . . c4 . | . . c4 . . c4 . . | . . a3 . . . a3 . | . . b3 . . b3 . .",
  ". . e4 . . . e4 . | . . e4 . . e4 . . | . . c4 . . . c4 . | . . d4 . . d4 . .",
} do
  play("saw", line, {gain = 0.1, cutoff = 1800, decay = 0.3, delay = 0.4})
end

play("square", [[ e5 . . d5 . . c5 . | a4 . . . . . . . | . . . . . . . . | . . . . . . . .
                  c5 . . d5 . . e5 . | g5 . . e5 . . d5 . | . . . . . . . . | . . . . . . . . ]],
     {gain = 0.09, cutoff = 2600, decay = 0.4, delay = 0.6})
