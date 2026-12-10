# Cursor Altitude, Distance & Incline Tooltip (Transport Fever 3)

[日本語は下にあります](#日本語)

![Cover](_metadata/0.png)

Hold the **Surface Snapping** key (Alt by default) on the map view and
the cursor tooltip shows the altitude of the terrain under the mouse, instead
of the usual name tooltip. Keep holding the key and move the mouse: the
tooltip adds the height difference (signed), the horizontal distance and the
incline (%) between the point where you pressed the key and the cursor, and
a line connects the two points. Release the key and everything disappears.

With an industry, town, station or vehicle window open, the measurement
starts at that object instead of where you pressed the key, so you can read
the distance from an industry by holding the key and pointing at the place.

Useful to check whether a road or track will fit between two places before
you build it.

## Features

- Altitude of the terrain under the mouse cursor, one decimal.
- While the key stays down: height difference (signed), horizontal distance
  and incline (whole percent) from where you pressed the key, and a line
  between the two points. Within 1 m of that point only the altitude shows.
  The arrow shape appears from 24 m.
- With an entity window open, the start point is that object: an
  industry, town, building or depot (its centre), a station (the middle of
  its stations), a vehicle (its first car, following it as it moves). With
  several windows open, the active one counts (the one opened or clicked
  last; when no window is active, it measures from where you pressed the
  key). Windows without a
  place on the map (a line, for example) measure from where you pressed
  the key. If the window closes while you hold the key, the measurement
  keeps going from the object on the map view, with the line.
- Also inside entity windows: industry, town, station, vehicle, line,
  maintenance building, warehouse, person, animal, town building and other
  building windows, with the line. The window's own drawing (catchment
  area, cargo flows) stays; the line is drawn together with it.
- Line shape setting (mod settings, "Line shape"): **Band** (default, a
  band on the ground), **Arrow** (an arrow from 24 m) or **Off** (no line,
  the tooltip text only). It is read when a game is loaded.
- Follows the game's unit setting (metres / feet).
- Follows your key binding: whatever key you bind to "Surface Snapping" in
  the game's key bindings is the key that shows the altitude.
- The tooltip labels are translated into all 13 languages of the game, and the mod description has a section for each.

## Where it shows, and where it doesn't

- Shows on the map view, with or without an entity window open (industry,
  town, station, vehicle, line, maintenance building, warehouse, person,
  animal, town building and other building windows), with the line in
  both.
- Not shown while a build tool, the build menu or a layer is open
  (construction mode: there the key is the game's Surface Snapping, and
  other mods show their own tooltips).
- Shows only in windows that use the game's default map tooltip. Windows
  without it show nothing of this mod, for example windows that draw their
  own tool on the map (bridge and tunnel, railroad crossing, double slip
  switch) and windows without a map object (finances, settings).
- Over buildings and water, the ground below is measured, not the roof or
  the water surface.

## Compatibility

- GUI only: nothing is saved in your savegame, so it can be added to or
  removed from a running save at any time.
- Works alongside other mods that wrap the same map-view function (both
  wraps chain).

## Install

- mod.io: <https://mod.io/g/transportfever3/m/cursor-altitude-tooltip> (or subscribe in the game's mod hub).
- Manually: the game loads a local mod only from a folder named exactly
  `hummer_cursor_altitude_tooltip_1` inside
  `<Steam>/userdata/<your id>/3493540/local/mods/`.
  - From the release zip: create that folder and extract the zip **into**
    it (the zip has no top folder of its own).
  - From GitHub: `git clone https://github.com/hummer98/tpf3-cursor-altitude-tooltip.git hummer_cursor_altitude_tooltip_1`
    inside `local/mods/` (a different folder name will not load).
  - Then enable the mod in the game.

## Development

The code is plain Lua (`content/gui/`):

| File | Role |
|---|---|
| `cat_core.lua` | Pure helpers (text, units), no engine access |
| `cat_map.lua` | Wraps the plain map view's action and the entity windows' actions, and swaps their tooltip during their render |
| `cat_install.res.lua` / `.script.lua` | Hook run at UI start-up |
| `_metadata/modinfo.json` | Name, summary and description for the game's mod list and the in-game mod.io upload. The game shows one text for all languages, so the name is English and the description has a section per language |
| `_metadata/0.png` | Cover image (required by the in-game uploader, also shown in the mod list) |

Tests run offline with LuaJIT and stub the game API:

```sh
luajit tests/run.lua
```

`python3 tools/package.py` runs the tests and builds
`dist/hummer_cursor_altitude_tooltip_1.zip` with only the files the game
needs (no `.git`, tests, tools, docs, `VERSION` or `CHANGELOG.md`). LICENSE stays out too: the game's mod
validation rejects files without an allowed extension, so the mod
description states the licence and links here instead.

Versions are `MAJOR.MINOR.PATCH` in `VERSION`; `mod.json`'s `revision` is
MAJOR * 10000 + MINOR * 100 + PATCH, and changes are listed in
[CHANGELOG.md](CHANGELOG.md). `python3 tools/release.py patch` (or `minor`,
`major`, `X.Y.Z`) writes the version, the revision and the changelog
section, commits, tags `vX.Y.Z` and creates the GitHub release with
`dist/hummer_cursor_altitude_tooltip-vX.Y.Z.zip` attached (details in
[docs/release.md](docs/release.md), in Japanese).

To publish an update on mod.io, cut a release, then run
`python3 tools/stage.py` in the copy the game loads from `local/mods/`, with
the game stopped (steps in [docs/release.md](docs/release.md)). It runs the same checks, refuses uncommitted
changes or an unraised revision, and rebuilds the game's staging copy
(`local/staging_area/hummer_cursor_altitude_tooltip_1`) while keeping the
`_metadata/mod.io_fileid.txt` the game wrote at the first upload, which is
what makes the upload update this mod instead of creating a new one. Then in
the game: MOD hub > My mods > Revalidate > Update. `--keep-revision` allows
a metadata-only update. It refuses to stage without the file id, since the
upload would then create a second mod.io page. Tool tests: `python3 -m unittest discover -s tests`.

## License

[MIT](LICENSE) © 2026 hummer

---

## 日本語

# カーソル位置の標高・距離・勾配の表示（Transport Fever 3）

![扉絵](docs/images/cover_ja.png)

地図画面で **「地表スナップ」キー**（初期設定は Alt）を押している間、
マウスのヒントに、通常の名前表示の代わりにカーソル位置の地形の標高を表示します。
キーを押したままマウスを動かすと、押し始めた地点からカーソルまでの高度差（符号つき）・水平の距離・勾配（%）も表示し、2 点の間に線を引きます。
キーを離すと、すべて消えます。

産業・町・駅・車両のウィンドウを開いているときは、キーを押した地点ではなく、その物から計測します。キーを押したまま目的の場所を指すと、産業からの距離が分かります。

道路や線路を引く前に、2 地点の間に収まるかを見るのに使えます。

### 機能

- マウスカーソル下の地形の標高を小数1桁で表示します。
- キーを押している間、押し始めた地点からの高度差（符号つき）・水平の距離・勾配（整数の %）を表示し、2 点の間に線を引きます。押し始めた地点から 1 m 以内では、標高だけを表示します。矢印の形は 24 m から出ます。
- エンティティのウィンドウを開いているときは、その物が始点です。産業・町・建物・車庫はその中心、駅は駅の中ほど、車両は先頭の車両（動けば追います）。複数のウィンドウを開いているときは、アクティブなウィンドウ（最後に開いたかクリックしたもの）の物です。アクティブなウィンドウが無いときは、キーを押した地点から計測します。地図上の場所を持たないウィンドウ（路線など）では、キーを押した地点から計測します。キーを押したままウィンドウを閉じると、地図画面でその物からの計測と線が続きます。
- エンティティのウィンドウを開いている間も、線とともに表示します。産業・町・駅・車両・路線・メンテナンス用建物・貨物倉庫・人・動物・町の建物・その他の建物のウィンドウです。ウィンドウが描く集客範囲や貨物の流れはそのまま残り、線はそれと一緒に描きます。
- 線の形は Mod の設定「線の形」で選べます。**Band**（初期設定。地面の帯）、**Arrow**（24 m から矢印）、**Off**（線を描かず、ヒントの文字だけ）。ゲームを読み込んだときの設定が使われます。
- ゲームの単位設定（メートル／フィート）に従います。
- キー割り当てに従います。ゲームのキー設定で「地表スナップ」に割り当てたキーで表示されます。
- ツールチップのラベルはゲームの全13言語に翻訳済みで、Modの説明文も言語ごとの段落があります。

### 表示される場面・されない場面

- 表示される：地図画面。エンティティのウィンドウ（産業・町・駅・車両・路線・メンテナンス用建物・貨物倉庫・人・動物・町の建物・その他の建物）を開いていても表示します。線はどちらでも描きます。
- 表示されない：建設ツール・建設メニュー・レイヤーの使用中（建設モードでは、キーがゲームの地表スナップで、ほかの Mod が独自のヒントを表示します）。
- ゲームの標準の地図のヒントを使うウィンドウでだけ表示します。使わないウィンドウでは表示しません。たとえば、地図上に独自のツールを描くウィンドウ（橋とトンネル・踏切・ダブルスリップスイッチ）と、地図上の物を持たないウィンドウ（財務・設定など）。
- 建物や水面の上では、屋根や水面ではなく、その下の地面の高さを表示します。

### 互換性

- GUI だけの Mod で、セーブデータには何も残しません。プレイ中のセーブにいつでも追加・削除できます。
- 同じ地図画面の関数を差し替える他の Mod とも併用できます（差し替えが連鎖します）。

### 導入

- mod.io：<https://mod.io/g/transportfever3/m/cursor-altitude-tooltip>（ゲーム内の MODハブからも購読できます）
- 手動：ゲームは `<Steam>/userdata/<ID>/3493540/local/mods/` の中の、
  名前がちょうど `hummer_cursor_altitude_tooltip_1` のフォルダからだけ読み込みます。
  - リリースの zip から：そのフォルダを作り、その**中に** zip を展開します（zip には外側のフォルダがありません）。
  - GitHub から：`local/mods/` の中で `git clone https://github.com/hummer98/tpf3-cursor-altitude-tooltip.git hummer_cursor_altitude_tooltip_1` とします（別のフォルダ名では読み込まれません）。
  - そのあとゲーム内で有効にします。

### ライセンス

[MIT](LICENSE) © 2026 hummer
