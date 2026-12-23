# Contributing to the COMplete open BIOS

Thanks for helping. This BIOS is written **clean-room**: none of its code, art, fonts or sounds
comes from the console's original BIOS. That only holds if nothing from the original gets in,
so please read [What we can't accept](#what-we-cant-accept) before you send anything.

[`docs/guide.md`](docs/guide.md) explains what the BIOS is and how it works.
[`docs/plan.md`](docs/plan.md) sections 2 and 3 explain the law and the clean-room process.

## How the clean room works

There are two rooms:

- The **spec room** studies the original BIOS. It writes down only what the BIOS *does*, never
  how its code does it, in [`docs/bios-spec.md`](docs/bios-spec.md).
- The **build room** writes the open BIOS from that spec, from black-box test results
  (`conformance/`) and from hardware facts. It never sees the original's code.

Contributions to this repo are build-room work. If the spec doesn't answer something you need,
open an issue with the question. Don't look the answer up in the original BIOS: the spec room
answers it as behaviour and adds it to the spec. Open questions are listed in the spec's
"Questions" section.

## What we can't accept

- Any code, data table, text, image, font or sound taken or derived from the original BIOS, its
  disassembly, or a trace or memory dump of it running.
- BIOS dumps, cart images, or hashes of either, in any form, including test fixtures and logs.
  CI fails on files that look like dumps or cart images (`tools/guard.sh`).
- Code from anyone who has read the original BIOS's code or its disassembly. If you have, say so
  in your issue or pull request. Bug reports and testing are still welcome.
- Code from other BIOS replacement projects or emulators whose origin we can't check.
- Art, fonts or sounds you didn't make yourself, unless their licence allows it and the pull
  request names the source. Never trace, sample or convert anything from the original, and don't
  look at its screens while you draw.
- The console maker's names or logos on any screen. The BIOS never shows them. The image may hold
  a byte string a cart checks for only when the spec says a cart needs it (see the README).

## Build and test

You need [Rust](https://rustup.rs/) 1.85 or later and `git`. Cargo fetches the assembler and the
emulator core on the first build.

```sh
cargo run --release -p obios -- build    # the images, in out/bios/
bash tools/test.sh                       # conformance probes, own services, cold starts, link saves
bash tools/guard.sh                      # no dumps or cart images tracked
```

These need no dumps and no carts. CI runs the guard on every push and pull request, and the build
and tests on every one that changes more than docs.

The scenarios and the smoke test (`tools/test.sh --all`) also play commercial carts in the
COMplete emulator. They need the emulator's repo beside this one and your own carts, which never
come into this repo. If you can't run them, say so in your pull request; don't report them as
passed. [`docs/conformance.md`](docs/conformance.md) explains every test.

## Make a change

1. Branch from `main` and keep the change to one thing.
2. Run the tests above. Add or update a probe or a scenario for anything you change in the BIOS.
3. If your change touches `bios/`, `assets/` or the spec, add a line to
   [`docs/provenance.md`](docs/provenance.md): the date, the room (build room), what you read,
   and what you changed. The lines already there show the form.
4. If a player would notice the change, add it to [`docs/release-notes.md`](docs/release-notes.md)
   and to the guide.
5. Open a pull request. Say what you ran and what you couldn't run.

Commit messages are a short plain sentence saying what changed, with detail in the body when the
reason isn't obvious.

## Report a cart that doesn't work

Don't attach a BIOS, a dump, a cart image or a save. Tell us:

- the open BIOS's version (from the release) or commit;
- the emulator and its version;
- the cart, and what happens (hang, black screen, wrong picture or sound) and at what point;
- whether it works under the console's own BIOS, if you can check;
- the BIOS service involved, if you know it.

## Licence

MIT ([`LICENSE`](LICENSE)). By contributing you agree your contribution is under the same
licence, and you confirm you made it yourself without using the original BIOS's code.
