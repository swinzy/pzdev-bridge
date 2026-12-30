# Protocol 1

How `pz-dev` and the game mod `pzdev-bridge` talk to each other. Based on game version 42.23.0.

`pz-dev` gives commands, the bridge carries them out. Both only use files in the data folder of one instance. Nothing goes over the network.

## Files
The mod ID is `pzdev-bridge`. The folder of the mod to install is `mod/pzdev-bridge` in this repository. All paths below are relative to `<data>/mod_storage/pzdev-bridge/`, all lower case.

| File | Written by | Deleted by |
|---|---|---|
| `session.lua` | `pz-dev`, before the start | `pz-dev`, on stop and before a start without the bridge |
| `<session>/in/NNNNNN.lua` | `pz-dev` | the bridge, before it runs the command |
| `<session>/out/NNNNNN.json` | the bridge | `pz-dev`, after reading |
| `<session>/state.json` | the bridge | `pz-dev`, with the session folder |
| `<session>/last.txt`, `<session>/failed.txt` | the bridge, for itself | `pz-dev`, with the session folder |

- `<session>` is the session ID: 16 to 64 characters from `0-9a-f`, random, new for every start.
- `NNNNNN` is the command's number with six digits. It starts at `000001` and goes up by one.
- `pz-dev` creates `<session>/in/`, writes a command as `<session>/in/NNNNNN.tmp` and renames it. The bridge only looks for the next number with `.lua`.
- `pz-dev` sends the next command only after it has read the result of the last one.
- `pz-dev` deletes the session folder at the end, unless the instance is kept after a failure.

## Text
- UTF-8, lines end with `\n`.
- **Files for the bridge (`.lua`) are pure ASCII.** The game's Lua damages other characters in a text that it loads.
- **Quoting rule** for a string: take its UTF-8 bytes. Write `0-9 A-Z a-z`, space and `_ . , : ; / - + = ( ) [ ] { } < > ! ? # % & * | ~ ^ @ $ '` as they are, and every other byte as `\DDD`, a backslash and exactly three decimal digits. Put it in double quotes. `"é\n"` becomes `"\195\169\010"`.
- **Source text of a test** gets one step before that: every non-ASCII character in it is replaced by its `\DDD` bytes. That is correct in quoted strings and harmless in comments. In long strings (`[[ ]]`) it is not, so tests cannot have non-ASCII characters there. `pz-dev` does not have to check it.
- Size: strings of 5 million characters and 300,000 constants loaded without trouble. There is no limit that matters here.

**Files from the bridge (`.json`)** have two lines: the JSON, then `end`. If the second line is missing, the file is not finished: read it again.

## Values
What a step may return, and what `results` may hold:

| Lua | JSON |
|---|---|
| nil | `null` |
| boolean, string | the same |
| number | a number, such as `3`, `0.1` or `1.0E15` |
| table with only the keys 1 to n, without gaps | list |
| table with only string keys; the empty table | object |

So an empty list also becomes `{}`, and an entry that is `nil` is missing from its object. This is also true for `plan`: without mods `mods` is `{}`, and a step without a time-out has no `timeout`, and the same goes for `exceptions` and `action`.

Everything else is an error of the step: NaN and infinity, functions, game objects, tables with mixed or other keys, cycles, and more than 20 levels. Lua has one kind of number, so 3 and 3.0 are the same. A table entry that is `nil` does not exist: `pz-dev` leaves out keys whose value is `null`.

## session.lua
```lua
return {
  protocol = 1,
  session = "0123456789abcdef0123456789abcdef",
  role = "client",                  -- or "server"
  instance = "client1",
  folder = "/path/to/data",         -- absolute, as in -cachedir, no slash at the end
  server = "127.0.0.1:16261",       -- client only: exactly the text after +connect
  expires = 1798480000000,          -- milliseconds since 1970
  accept_terms = true,              -- client only, optional
}
```
The bridge reads it when the game loads its Lua, and starts only if all of this is true:
- `protocol` is 1 and every field is there and valid.
- `role` fits: on a dedicated server `server`, otherwise `client`.
- `folder` equals `getMyDocumentFolder()`. `pz-dev` starts the game with the real path, without symbolic links.
- `expires` is in the future. It is checked again before every command.
- Server: the option `Public` is `false`.
- Client: the server's address equals `server`. It is checked before connecting, and again after joining with `getServerIP()` and `getServerPort()`.

**Without `session.lua` the bridge writes nothing at all.** If a check fails, it stays off and writes one line to the game's log:
```
[pzdev-bridge] off: REASON
```
with one of `protocol`, `invalid`, `role`, `folder`, `expired`, `public`, `address`. If it starts, it writes `[pzdev-bridge] on: SESSION`, on a client twice, because joining loads all Lua again.

If the checks fail later, the bridge writes the `off` line, sets the state `off` and runs nothing more.

## state.json
```json
{"session": "0123...", "state": "in_game", "reason": null, "time": 1798478745330}
end
```
Written at every change, and once per second while the game gives the bridge time. `time` is in milliseconds since 1970.

| State | On | Meaning |
|---|---|---|
| `terms` | client | the terms of service are shown and the bridge may not accept them |
| `menu` | client | main menu, **ready for `join`** |
| `connecting` | client | from the start of the connection to the first screen or to loading |
| `creating` | client | spawn place, occupation, character |
| `loading` | client | the last state before the game; includes "Click to Start" |
| `in_game` | client | the player exists, **ready for commands** |
| `ready` | server | **ready for commands**, with or without players |
| `failed` | client | joining failed, see `reason`; no way on but a new start |
| `quitting` | client | `quit` was accepted |
| `off` | both | the checks failed later, see `reason` |

**In `loading`, `time` stands still**, because the game gives mods no time then. `pz-dev` finds "Click to Start" in the log: from the line with `game loading took` on, it calls its click command until the state is `in_game`.

## Commands
A command is `return { kind = "...", ... }`.

Before running it, the bridge writes its number and kind to `last.txt` and deletes the command. After the result it marks it there as done. After a reload of Lua, a command that is not marked as done is not run again: the bridge writes the result `error` with the message `interrupted`. Only `join` goes on, because joining always loads Lua again.

| Kind | Fields | Allowed in |
|---|---|---|
| `join` | `username`, `password`, `server_password` (optional), `timeout` | `menu` |
| `plan` | `file`, `source` | `ready`, `in_game` |
| `step` | `file`, `source`, `step`, `results`, `timeout` | `ready`, `in_game` |
| `run` | `source` | `ready`, `in_game` |
| `screenshot` | `name` | every client state except `loading`, `quitting` and `off` |
| `quit` | none | the same as `screenshot` |

In any other state the result is `error` with the message `not allowed in STATE`.

- **`join`** ends when the state is `in_game` or `failed`. It connects to `server` from `session.lua`. If its time runs out before `loading`, the state is `failed` too, with the reason `timeout`. An existing character skips `creating`. The bridge never writes the names or passwords of this command anywhere.
- **`plan`** loads the test file and returns `{ clients, mods, steps = { { on, name, timeout, exceptions, action } } }`, or an error if the file is not a valid test. See "The test file".
- **`step`**: `source` is the whole test file, `file` its name for error messages, `step` the step's number from 1, `results` a table from step name to value.
- **`run`** returns the first value that the Lua text returns.
- **`screenshot`**: `name` has only `0-9 a-z _ -`. The picture is `<data>/Screenshots/NAME.png`. The game writes it a moment after the result.
- **`quit`** gives its result first, then ends the game in the normal way.

## Results
```json
{"number": 2, "status": "failed", "value": null, "message": "expected 10, got 7", "trace": "at check:12", "ms": 1530}
end
```
| Status | Meaning |
|---|---|
| `passed` | done; `value` is set |
| `failed` | a check with `t` was not met |
| `error` | Lua error, invalid value, syntax error, `interrupted`, `not allowed` |
| `timeout` | `wait` did not become true in time, or `join` took too long before `loading` |

`trace` is the game's Lua stack trace, or `null`. A Java method that throws is not seen by the bridge: it is only in the log. Lua errors and checks that were not met are in the log as well: their first line names `KahluaException`, or the first line of their stack trace is in `se.krka.kahlua.vm.KahluaThread`.

**Time** is real time, not game time. `timeout` is in seconds and always set by `pz-dev`; a test that gives none gets 30. For a step the bridge checks it while waiting. It cannot stop a function that never returns, and it does not run while the client loads. So `pz-dev` waits 30 seconds longer and then calls the game frozen.

**Failed joins** set the state `failed` and give the result `failed`. `reason` and `message` are the game's own text, in the game's language, such as "Wrong server password given" or "Mod "X" is not installed". If the game gives none, it is `connection failed`. A lost connection in the game sets `failed` with `disconnected`.

## The test file
```lua
return {
  clients = 2, mods = { "MyMod" },
  steps = {
    { on = "client1", name = "sees fire", timeout = 20,
      run = function(t) end,
      wait = function(t) return true end,
      check = function(t) t.equal(1, 1) end },
  },
}
```
- The bridge loads the file again for every step, also on the same instance. So local variables at the top of the file are not kept from step to step; `t.results` is.
- `t.data` is an empty table for each step. `t.results` has the values of the earlier steps by name, so names must differ.
- A step has either `action` or at least one of the three functions, and no entries other than those above, `exceptions`, `action` and `keys`. Entries of the outermost table that the bridge does not know are ignored.
- `on` is `server` or `client1` to `clientN`. Without `clients` there is one, without `mods` there are none.
- `exceptions` is `"warn"` or `"fail"`, without it `"warn"`. It says what Java exceptions in the log do to a step that passed: only a warning, or the step fails. `pz-dev` decides that, because the bridge does not see them; the bridge only checks the entry and gives it back in `plan`.
- `action` is `"start"`, `"stop"` or `"keys"`, only for a client: `pz-dev` starts the client and lets it join, ends it in the normal way, or presses keys in its window. The bridge only checks the entry and gives it back in `plan`; the command `step` for such a step is an error. A client whose first step is `action = "start"` is not started with the others. Its Lua state is lost when it stops; `t.results` stays.
- `keys` goes with `action = "keys"` and only with it, such as `"down:Shift wait:0.1 down:e wait:0.15 up:e up:Shift"`. Such a step has no `timeout`. The bridge only checks that the text is not empty; `pz-dev` checks what it says.
- `run` and `check` are called once, `wait` on every tick until it returns something other than `nil` and `false`. An error in any of them ends the step with `error`, a check that is not met with `failed`.
- The game loses the message of an error that passes a function written as `{ name = function() end }` or `return function() end`. For `run`, `wait` and `check` the bridge avoids that. In a test's own helper functions, `local function name()` or `["name"] = function()` keep the message. Checks with `t` always keep theirs.
- `t.equal(actual, expected, text)`, `t.near(actual, expected, distance, text)`, `t.ok(value, text)` and `t.fail(text)`; `text` is optional. `t.equal` also compares the contents of tables.

The strings in `mods` are paths, not mod IDs. `./x` and `../x` start at the folder of the test file; anything else is resolved as in `pz-dev mods install`. For the bridge they are plain strings.

**`clients` and `mods` are needed before a game runs**, and `pz-dev` has no Lua. So both must be plain values in the outermost table, `clients = 2` and `mods = { "A", "B" }`, which `pz-dev` reads as text. Once the server runs, `plan` gives the real values, and `pz-dev` stops with an error if they differ.
