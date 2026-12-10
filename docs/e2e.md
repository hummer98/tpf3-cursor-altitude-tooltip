# e2e notes (Cursor Altitude, Distance & Incline Tooltip)

How to read the mod's state from outside with tf3ctl, and what an e2e run
should look at. The mod is GUI only (cosmetic); nothing here changes the
game.

## Reading the state

Send the test event `hummer_cat.test` (tf3ctl `event`):

| param | effect |
|---|---|
| `{ report = true }` | one `[CAT] test:` line in stdout.txt, nothing changed (read-only, also fine during a test play) |
| `{ hold = true, cursor = {x, y, z} }` | as if the key were down with the cursor on that terrain point (`cursor` left out: the real mouse) |
| `{ hold = false }` or `{}` | back to the real key and mouse |

`report` can be combined with `hold`.

The report line fields:

| field | meaning |
|---|---|
| `mode` | line shape in use: `arrow`, `zone` (Band in the setting) or `off` |
| `source` | `params` (read from the mod setting) or `default` |
| `problem` | why the default was taken (`line_shape=<value>` or the API error); empty when read |
| `held` | the key (or the test hold) is down |
| `origin` | the press point |
| `entity` / `entityPos` | the selected entity window's entity and its position now |
| `start` | the point measured from |
| `screen` | the view that sampled last (`map`, or the window's id) |
| `window` | `true` when that view is an entity window |
| `tooltip` | the window's render swapped a tooltip (`false`: the window has no entity tooltip) |
| `line` | the line key `x1,y1,z1,x2,y2,z2`, in modes `arrow` and `zone`, or `nil` (no line: short distance, key up, or mode `off`) |
| `arrow` | an arrow config for this key was built (own layer or joined) |
| `arrowIn` | where the last render's arrow went: `own` (our own LayerConfig), `window` (joined into the window's LayerConfig flowData), `none` |
| `zone` | the band drawn now: `none`, `unknown` (not touched since the load) or its key |
| `text` | the tooltip text |

The line shape is read when a game is loaded (`map.install`), so changing
the setting needs a reload.

## What to check in e2e

0. **First: `source=params`.** The setting is read with
   `api.engine.config.getModParams` in the react state. A08's e2e read it
   there (build 40456), an older KB note says it was missing. If the report
   says `source=default` with a `problem` naming the API, the setting does
   not work and the read has to move to a GUI script (as A08's
   `htlw_settings.script.lua`).
1. **Each setting value**: launch with the setting at Arrow, Band and Off
   (one load each, `load … --param hummer_cursor_altitude_tooltip:line_shape=<1|2|3>`);
   `mode` and `source=params` in the report match.
2. **Industry window (cargo arrows)**: open an industry window that shows
   its cargo flows, hold with a cursor 200 m away. Expect `window=true`,
   `arrowIn=window`; in a frame the industry's own cargo arrows are still
   there next to ours. If the cargo arrows are gone or ours is missing,
   the join failed (look for `arrow not joined` in stdout.txt).
3. **Station window (catchment circle)**: same with a station window; the
   catchment area stays drawn with the arrow.
4. **A window without a layer config** (vehicle, person): `arrowIn=own`.
5. **Band look**: setting Band, hold on the map view and in a window; the
   band follows the cursor (frame), `zone=<key>`; release: `zone=none` and
   the band is gone. Close the window while held: the band is removed, and
   comes back on the map view at the next step.
6. **Load**: save (own test save) with the band drawn, reload; the first
   step clears it (`zone=none` after a report, no band in the frame).
7. **Off**: no line in either view, `line=nil`, `zone=unknown`, text still
   shown.

Also look at (not covered by the unit tests): the town window draws its
own areas (not a catchment circle) and keeps them with the arrow; with the
map view and a window both open in Band mode, the band does not flicker;
after a load with Band, then a reload with Arrow, no band is left over
(Arrow and Off never touch the zones).

Not measured yet: whether `setZone` / `removeZone` behave as expected in
game, and whether a window that builds its LayerConfig outside its action
(as a ready node) gets the join; such a window would show `arrowIn=own`
next to its own layer.
