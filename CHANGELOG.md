# patchbay changelog

Live-coding synth in LuaJIT: edit a Lua song, save, hear it from the next bar.
Run with `./patchbay examples/house.lua`; test with `make test` (makes no sound).

## 1. Player, live reload, WAV render
Song API `tempo`, `delay`, `play` with step patterns; voices sine, saw, square, noise, kick, snare, hat;
ADSR, low-pass, one echo, soft limiter. Saves are swapped in at the bar; broken songs and endless loops
are reported while the last good version plays on. Plays through `pw-cat`, else `aplay`. `--render`
writes a deterministic WAV. Three examples. Test: `tests/run.lua`.
