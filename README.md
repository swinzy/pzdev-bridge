# pzdev-bridge

<p align="center">
  <img src="logo.png" alt="The logo of pzdev-bridge: a file crosses a bridge" width="240">
</p>

A Project Zomboid mod (Build 42) that lets [`pz-dev`](https://github.com/swinzy/pzdev-cli) act inside the game: join a server, make a character, run the steps of a test, and report back.

**You don't install it yourself.** `pz-dev` contains it and puts it into the instances that it starts for a test. How to write and run tests is in the README of `pz-dev`.

**Early version**, tested with game version 42.23.0 on Linux, without Steam.

## Safety
The bridge runs any Lua that `pz-dev` gives it. So it does nothing unless all of this is true:
- `pz-dev` has written a session file into the data folder of this instance, for exactly this folder, and it has not expired.
- The server does not have `Public=true`, and the client is on the server that the session names.

It takes commands only from files in its own folder, never from the network. Without a session file it does nothing and writes nothing.

## Example
[`examples/sneaking_behind_fire.lua`](examples/sneaking_behind_fire.lua) shows a bug of the game with two clients: a fire between a player and a sneaking player breaks the drawing of the world.

## For developers
- [PROTOCOL.md](PROTOCOL.md): files, states and commands.
- `mod/pzdev-bridge`: the mod.
- Tests in the game's Lua engine, without starting the game. They need a JDK, version 25 or later, and the files of the game or of its dedicated server:

```bash
tests/run.sh GAME_FOLDER
```

## Licence
MIT, see [LICENSE](LICENSE), except for the logo at the top of this page: see [LICENSE-ARTWORK.md](LICENSE-ARTWORK.md).

Not affiliated with The Indie Stone, the makers of Project Zomboid.
