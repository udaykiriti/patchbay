# patchbay

A live-coding synth for Linux, written in Lua for LuaJIT. Run `./patchbay song.lua`, edit the song
in any editor, and the sound changes at the next bar after you save. The beat does not stop, also
not when you save a mistake: the error is printed and the last good version plays on.

## Quick start

Needs `luajit` 2.1 and one of `pw-cat` (PipeWire) or `aplay` (ALSA). There is nothing to build.

```
./patchbay examples/house.lua        # Ctrl+C stops
./patchbay examples/house.lua --render house.wav --seconds 60
make test                            # makes no sound
```

A whole song:

```lua
tempo(120)
play("kick", "x... x... x... x...")
play("hat",  "..x. ..x. ..x. ..x.", {gain = 0.3})
play("saw",  "a1 . a1 . c2 . g1 . | a1 . a1 . e2 . d2 .", {cutoff = 600, decay = 0.3})
```

`examples/` has `house.lua`, `night_drive.lua` (slow synthwave) and `euclid.lua` (computed patterns).

## Song functions

| Call | Meaning |
|---|---|
| `tempo(bpm)` | 20 to 400, default 120. A bar is always 4 beats. |
| `delay(beats, feedback)` | The one shared echo. Default `0.75, 0.4`; feedback up to 0.95; at most 5 seconds long. |
| `play(voice, pattern, options)` | Adds a track. Up to 64. |
| `print(...)` | Prints to the terminal when the song is loaded. |

A song is run once each time it is loaded. It is ordinary Lua: variables, loops, functions, `math`,
`string` and `table` work. `math.random` gives the same numbers on every load.

### Voices and patterns

| Voices | Pattern | Example |
|---|---|---|
| `kick` `snare` `hat` `noise` | One character per step: `x` hit, `X` louder hit, `.` rest | `"x..x ..X."` |
| `sine` `saw` `square` | Words: a note `c0` to `b8` with `#` or `b`, `.` rest, `_` holds the note one step longer | `"c4 _ eb4 . f#3 ."` |

`|` and extra spaces are ignored. A step is a sixteenth, so 16 steps fill a bar. A pattern of any
other length repeats on its own cycle, and keeps its place across a reload. For a chord, call `play`
once per note.

### Options

| Option | Range | Default | |
|---|---|---|---|
| `gain` | 0 to 2 | 0.5 | |
| `decay` | 0.005 to 10 s | per voice | Time to fall to the sustain level |
| `delay` | 0 to 1 | 0 | Amount sent to the echo |
| `step` | 1/16 to 16 beats | 1/4 | Length of one step |
| `attack` | 0 to 10 s | 0.002 | not for kick, snare, hat |
| `sustain` | 0 to 1 | 0 | not for kick, snare, hat |
| `release` | 0 to 10 s | 0.05 | not for kick, snare, hat |
| `cutoff` | 20 to 20000 Hz | 20000 | Low-pass filter, 12 dB per octave; not for kick, snare, hat |

With `sustain = 0` a note is plucked: it rings for its whole decay, whatever the step length. With
more, it lasts for its steps (see `_`) and then fades over `release`. A misspelled option or a value
out of range is an error with the line number, not a surprise.

## How it behaves

- Reload: the file is compared about every 50 ms, so any editor works, including those that save by
  rename. A missing or blank file is ignored. Notes already sounding ring out over the change.
- Latency: from save to sound is at most one bar, plus 0.34 s of buffer and what the sound server adds.
- Volume: the mix goes through a soft limiter and cannot pass full scale. Full scale can still be
  loud, so start with the system volume low.
- Rendering is deterministic: the same song gives the same file, byte for byte, on the same machine.

## Limits

- **The song environment is a guard against mistakes, not a security sandbox.** Songs get no `os`,
  `io`, `ffi` or `require`, but do not run songs from people you do not trust.
- A song that loads for more than 0.1 s of CPU time is stopped as an endless loop. One single huge
  library call, such as `("x"):rep(1e9)` or a pathological `string.find`, cannot be interrupted.
- Mono, 48 kHz, 16-bit. 4/4 only. 128 notes at once; beyond that the oldest is cut off.
- Changing the tempo or the delay time while echoes ring can make a small click.
- Linux on x86-64 or arm64; only x86-64 has been tried.

## License

MIT, see `LICENSE`.
