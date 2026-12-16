# The menu music

Each `.txt` file here is one tune, an original piece composed for this project (nothing from any
existing tune, and nothing from the console). The tunes play on the menu, Saved games, Settings and
the apps list. **Settings → Music** chooses one, or turns the music off. They come in the order of
their file names, and the first is the default.

| File | Name | What it is |
|---|---|---|
| `1-ambient.txt` | Ambient | The default. Slow sine pads and soft glassy bells in F, 60 BPM, about 64 seconds |
| `2-bossa.txt` | Bossa | A quiet bossa nova in C, 100 BPM, about 38 seconds |
| `3-lullaby.txt` | Lullaby | A music-box waltz in G, about 29 seconds |
| `4-arcade.txt` | Arcade | A brisk chiptune in A minor, about 28 seconds |

To add a tune, add a file. Its name sets its place, and the Settings row shows its `name` line. The
saved setting (battery RAM `FFF7`) is `00` for the first tune, `01` for off, and `02` and up for the
rest, so keep the first file first: it is what every console that never chose plays. Up to 32 tunes
fit.

## How to change one

Edit the file and rebuild (`bash tools/test.sh`, or `cargo run --release -p obios -- build`);
`crates/obios/src/music.rs` turns every file here into the note data the BIOS plays
(`bios/music.s`).

    name TEXT       the tune's name on the Settings row, 1 to 7 characters.
    tempo N         system ticks to a sixteenth note. 200 ticks make a second, so 40 gives 75 beats
                    a minute (a quarter note is 4 sixteenths = 0.8 s). 30 = 100 BPM, 50 = 60 BPM.
    master N        overall volume in percent (100 = as the instruments below are set).
    bar N           sixteenths in a bar; every bar line below is checked to add up to it, and the
                    two voices must come to the same length (that is what makes the loop seamless).
    wave NAME h1 h2 h3 ...
                    a waveform of our own: the strength of each harmonic (1.0 = the base tone,
                    0.3 = a third as strong a second harmonic, negative flips its phase). It is
                    scaled to fill the generator's 32 steps of 4 bits. Few harmonics = soft.
    instrument N NAME level L [step S] env e0 e1 ... e23
                    N is 0-3. L is the generator level (volume) of a full-velocity note, 1-31: keep
                    it low (the loudest the BIOS's own sounds go is 31). env is the loudness over
                    time from the note's start, 0 (silent) to 16 (full), one value per step of S
                    ms: 10, 20 (if left out) or 40. The last value is held while the note lasts
                    (24 numbers: 0.24, 0.48 or 0.96 seconds in all).
    voice V wave NAME     V is 0 (generator SG0) or 1 (SG1), with the waveform it plays.
    | tokens...           one bar of the voice above:
         NOTE:DUR         NOTE is a letter A-G, an optional # or b, and an octave (A4 = 440 Hz,
                          C4 = middle C, notes D#1 to C#7); DUR is its length in sixteenths.
         NOTE:DUR:VEL     the same, with a velocity 1-9 (9 if left out) that scales its loudness.
         r:DUR            a rest (the note before it dies away quickly).
         @N               use instrument N for the notes after it.

Each voice plays one note at a time. Lines starting with `#` are comments. A rest cuts the note
before it within about 15 ms, so for a soft ending let the envelope fade before the rest.
