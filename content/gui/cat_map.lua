-- Cursor Altitude, Distance & Incline Tooltip: swaps the plain map view's
-- cursor tooltip.
--
-- Why this way: the plain map view (no tool, layer or entity window) is the
-- action selector_react_util.makeDefaultSelectorCombinedFn builds; on every
-- render it adds its cursor tooltip by calling
-- selector_react_util.makeDefaultSelectorTooltips through the module table.
-- Layers, entity windows (station group, ...) call that same function, so
-- replacing it for good would put the altitude there too. Instead the
-- combined function is wrapped and the tooltip function is swapped only
-- while the plain map view renders (Station Coverage Filter wraps the same
-- combined function; both wraps chain whichever installs first).
--
-- The combined function is also the fallback action of entity windows that
-- bring none of their own (e.g. only pinned windows open), so the altitude
-- shows there too. Windows with their own action (station, vehicle, line,
-- industry, town, ...) are reached through the setter the view manager
-- hands them (see "entity windows" below). Layers and tools, construction
-- mode included (there the key is the base Surface Snapping and other mods
-- show their tooltips), are their own tool stack entries and not affected.
--
-- Everything shows only while the key is down; the release clears it. With
-- an entity window active (industry, town, station, vehicle, ...) the
-- measurement starts at that entity instead of the press point (see "the
-- selected entity" below).
--
-- The replacement tooltip is the base TerrainTooltip "Height" idea (layer
-- terrain prints api.gui.mouse.getTerrainPosition().z), shown only while the
-- modifier is held, and falls back to the base entity tooltip otherwise.
--
-- While the key stays down the tooltip also measures from where it went
-- down (height difference, distance, incline) and a line joins the two
-- points. The line is a base cargo flow arrow: a LayerConfig child of the
-- plain map view's ActionDescriptor, as the industry and town windows add
-- theirs (industry.tl setActionFn, selector_react_util.tl
-- makeDefaultSelectorAction). The plain map view is the entity tool's action
-- on the tool stack (view_manager.tl setDefaultSelectorAction), and the
-- engine takes the layer config of the top entry only (builtin.lua
-- ToolStackEntryWrap), so the arrow goes with the view: a tool or a layer on
-- top hides it, and nothing of it is in the save. With an entity window
-- active its action is the top entry instead, so there the arrow joins the
-- window's own layer config (see "entity windows" below). The ground band
-- (api.gui.mission.setZone) and no line are the other shapes, chosen in the
-- mod's settings (LINE_MODE, read at install).
local core = require "hummer_cursor_altitude_tooltip::/gui/cat_core.lua"

local map = {}

map.TEXT_CLASS = "font-scale-tooltip, default-tooltip-configuration"

-- How the line is drawn: "arrow" (cargo flow arrow, gone with the view),
-- "zone" (a band on the ground; it is drawn into the game's mission zones,
-- so it is removed on release, on unmount and at the first step after a
-- load, or a save made meanwhile would keep it) or "off". Set by install
-- from the mod's setting (readLineShape); "params" or "default" in
-- LINE_SOURCE, and why the default was taken in LINE_PROBLEM.
map.LINE_MODE = core.DEFAULT_LINE_SHAPE
map.LINE_SOURCE = "default"
map.LINE_PROBLEM = "not read yet"
-- end points move in steps of this many metres: each step rebuilds the map
-- view's action, so a finer grid costs more frames for no visible gain
map.LINE_GRID = 1.0
-- arrows at terrain height sink into slopes; the base examples lift theirs
-- to building tops, a few metres is enough for bare ground
map.ARROW_LIFT = 3.0
-- 40 is the base speed of a flow that carries cargo
map.ARROW_SPEED = 40.0
-- no cargo icon on our arrow (no cargo type either; see makeArrowConfig)
map.ARROW_ICON_ALPHA = 0.0
-- No arrow shorter than this (metres, 3D, end to end). The engine samples a
-- flow every 8 m (8 * ceil(sqrt(length / 64)), at most 48 m) and drops the
-- first sample while the arrow animates, so an arrow under 16 m can have a
-- single point; its cargo icon pass (render_util.cpp AddEveryNthPoint)
-- asserts on that and the game exits (1.1.0, the first metres of every
-- measurement). From 24 m there are at least 3 points. (The base draws its
-- flows between industries and towns.)
map.ARROW_MIN_LENGTH = 24.0
-- used only when the base colour table can't be read
map.ARROW_FALLBACK_COLOR = { 0.54, 0.72, 0.95, 1.0 }
map.ZONE_KEY = "hummer_cat_measure_line"
map.ZONE_WIDTH = 4.0
map.ZONE_COLOR = { 0.54, 0.72, 0.95, 0.8 }
-- the test event (tf3ctl event): it can't hold a key or move the mouse
map.TEST_EVENT = "hummer_cat.test"

-- failures only, one line each the first time (a working tooltip logs
-- nothing; a failed install is logged by cat_install.script.lua)
local reported = {}
local function reportOnce(key, msg)
	if reported[key] then return end
	reported[key] = true
	pcall(debugPrint, "[CAT] " .. msg)
end

-- Looked up under pcall: touching api.* in a restricted context may throw,
-- and the tooltip then simply stays the usual one.
-- set by the test event only: { held = bool, pos = {x, y, z} | nil }
map.testInput = nil

local function isHeld()
	if map.testInput then return map.testInput.held == true end
	local ok, v = pcall(function()
		return api.gui.inputAction.modifierOnlyActionIsActive(core.INPUT_ACTION)
	end)
	if not ok then
		reportOnce("heldErr", "modifierOnlyActionIsActive failed: " .. tostring(v))
		return false
	end
	return v == true
end

local function terrainPos()
	local t = map.testInput
	if t and t.pos then return true, t.pos end
	local ok, has, pos = pcall(function()
		local mouse = api.gui.mouse
		if not mouse.hasTerrainPosition() then return false, nil end
		return true, mouse.getTerrainPosition()
	end)
	if not ok then
		reportOnce("posErr", "terrain position failed: " .. tostring(has))
		return false, nil
	end
	return has, pos
end

local function altitudeFormatter()
	local ok, fn = pcall(function() return api.util.formatAltitude end)
	if ok and type(fn) == "function" then return fn end
	return nil
end

-- true when the player chose imperial units (feet), for the fallback text
-- (the same setting the base terrain layer reads, layer_terrain.tl:68)
local function isImperial()
	local ok, v = pcall(function()
		return api.util.getAppConfig().distanceSpeedUnit == api.type["enum"].DistanceSpeedUnit.Imperial
	end)
	return ok and v == true
end

local function utilFn(name)
	local ok, fn = pcall(function() return api.util[name] end)
	if ok and type(fn) == "function" then return fn end
	return nil
end

-- one tracker for the module: the tooltip recipe and the map view's action
-- both sample it each step, and it ignores the second sample (cat_core)
map.tracker = core.newTracker()

-- wall-clock seconds (os.clock is CPU time on Linux), nil when unreadable
local function appTime()
	local ok, v = pcall(function() return api.util.getApplicationTime() end)
	if ok and type(v) == "number" then return v end
	return nil
end

------------------------------------------------------------------------
-- the selected entity
------------------------------------------------------------------------

-- The entity of the active entity window while its action steps, nil while
-- the plain map view steps (set by those views: useWindowSample,
-- stepMapLine). Only the active window's action is on the tool stack
-- (view_manager.tl propagateActionFn hands the view manager the action of
-- openEntityWindows[activeEntityWindow] only, else the plain map view), so
-- with several windows open this is the one last clicked or opened.
map.entity = nil

local function isNum(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- the xy centre and the bottom of an entity's bounding box, or nil (the
-- base takes the box centre as an entity's position: entity_util.tl
-- getPosition; the industry and town windows start their cargo arrows at it)
local function boxPoint(e)
	if not isNum(e) or e < 0 then return nil end
	local bv = api.engine.getComponent(e, api.type.ComponentType.BOUNDING_VOLUME)
	local b = bv and bv.bbox
	if not b then return nil end
	local mn, mx = b.min, b.max
	return core.copyPos({ x = (mn.x + mx.x) * 0.5, y = (mn.y + mx.y) * 0.5, z = mn.z })
end

-- one entity (not a station group): its own box; else a vehicle's first
-- carriage (the base does the same, mission_task_util.tl); else the
-- construction it belongs to (a station, a part of a construction)
local function pointOf(e)
	if not isNum(e) or not api.engine.entityExists(e) then return nil end
	local p = boxPoint(e)
	if p then return p end
	local cl = api.engine.getComponent(e, api.type.ComponentType.CARRIAGE_LIST)
	if cl and cl.carriages then
		p = boxPoint(cl.carriages[1])
		if p then return p end
	end
	local scs = api.engine.system.streetConnectorSystem
	for _, name in ipairs({ "getConstructionEntityForStation", "getConstructionEntityForSubconstruction" }) do
		local okC, c = pcall(scs[name], e)
		if okC then
			p = boxPoint(c)
			if p then return p end
		end
	end
	return nil
end

-- The point an entity stands at, or nil (unknown kind, removed, unreadable:
-- the press point is used then). A station group is the middle of its
-- stations. The height is the terrain's at that point, as the cursor's is,
-- so the height difference compares ground with ground (a box's bottom can
-- sit under the ground, a town's spans the whole town); the box bottom when
-- the terrain can't be read.
function map.entityPosition(e)
	if not isNum(e) then return nil end
	local ok, p = pcall(function()
		if not api.engine.entityExists(e) then return nil end
		local sg = api.engine.getComponent(e, api.type.ComponentType.STATION_GROUP)
		local stations = sg and sg.stations
		local pt
		if stations and #stations > 0 then
			local n, sx, sy, sz = 0, 0, 0, 0
			for i = 1, #stations do
				local q = pointOf(stations[i])
				if q then n, sx, sy, sz = n + 1, sx + q.x, sy + q.y, sz + q.z end
			end
			if n > 0 then pt = { x = sx / n, y = sy / n, z = sz / n } end
		else
			pt = pointOf(e)
		end
		if not pt then return nil end
		local okH, h = pcall(function()
			return api.engine.terrain.getHeightAt(api.type.Vec2f.new(pt.x, pt.y))
		end)
		if okH and isNum(h) then pt.z = h end
		return core.copyPos(pt)
	end)
	if not ok then
		reportOnce("entityPosErr", "entity position failed: " .. tostring(p))
		return nil
	end
	return p
end

-- For this step: whether the key is held, the terrain position, and the
-- point to measure from (the selected entity, else the press point)
function map.sample()
	local held = isHeld()
	local now = appTime()
	if not held then
		map.tracker.update(false, false, nil, now)
		return false, false, nil, nil
	end
	local has, pos = terrainPos()
	return true, has, pos, map.tracker.update(true, has, pos, now, map.entityPosition(map.entity))
end

-- the text for this step, or nil (usual tooltip)
function map.stepText()
	local held, has, pos, origin = map.sample()
	if not held then return nil end
	-- the unit is read every time: the fallback is also taken when the game's
	-- formatter exists but throws or returns junk
	local imperial = isImperial()
	local extra = has and core.measureLines(origin, pos, {
		diff = core.label(_, "cat_height_difference", "Height difference"),
		distance = core.label(_, "cat_distance", "Distance"),
		incline = core.label(_, "cat_incline", "Incline"),
	}, {
		altitude = altitudeFormatter(),
		length = utilFn("formatLength"),
		percent = utilFn("toStringPercentPrecision"),
	}, imperial, core.SHOW_INCLINE) or nil
	return core.tooltipText(held, has, pos,
		core.label(_, "cat_altitude", "Altitude"), altitudeFormatter(), imperial, extra)
end

-- the band for this step's key. Run from the step getters, not only at
-- render: when one view unmounts (and clears the band) and another mounts,
-- the next step draws it again. Outside "zone" the mission zones are not
-- touched at all (removing a key never set is not measured in game).
local function stepZone(key)
	if map.LINE_MODE == "zone" then map.drawZone(key) end
end

-- the line's snapped end points for this step, or nil (no line). Samples
-- also with no line, so a window's action follows the key in every shape
-- (a second sample in the same step changes nothing).
function map.stepLine()
	local held, has, pos, origin = map.sample()
	if map.LINE_MODE ~= "arrow" and map.LINE_MODE ~= "zone" then return nil end
	if not held or not has then return nil end
	return core.lineKey(origin, pos, map.LINE_GRID)
end

------------------------------------------------------------------------
-- the line: arrow
------------------------------------------------------------------------

local function vec4(c)
	return api.type.Vec4f.new(c[1], c[2], c[3], c[4] or 1.0)
end

local function arrowColors()
	local ok, colors = pcall(function()
		local rep = api.gui.genericRep
		local lc = rep.get(rep.find("::/gui/layers/layer_colors.gres")).data
		local out = {}
		for __, c in ipairs(lc.CargoFlow.Consumers3D.Actual) do out[#out + 1] = vec4(c) end
		return out
	end)
	if ok and type(colors) == "table" and #colors > 0 then return colors end
	return { vec4(map.ARROW_FALLBACK_COLOR) }
end

-- The arrow for one line key: its FlowData, and the map view's LayerConfig
-- holding it. Built only when the key changes (the action renders for other
-- reasons too) and kept for the next render.
local lastFlow = { key = nil, flow = nil }
local lastArrow = { key = nil, config = nil }
-- a window's layer config with our flow joined (mergeArrow): the same
-- window config and key give the same result
local lastMerge = { src = nil, key = nil, config = nil }

-- where the arrow of the last render went: "own" (a LayerConfig of ours: the
-- plain map view, or a window that brings none), "window" (joined into the
-- window's LayerConfig), nil (no arrow). For the test report only.
map.arrowWhere = nil

local function sameKey(a, b)
	if a == nil or b == nil then return a == b end
	for i = 1, 6 do if a[i] ~= b[i] then return false end end
	return true
end

-- true when the engine can draw the key as an arrow (ARROW_MIN_LENGTH)
function map.arrowLongEnough(key)
	if type(key) ~= "table" then return false end
	for i = 1, 6 do if type(key[i]) ~= "number" then return false end end
	local dx, dy, dz = key[4] - key[1], key[5] - key[2], key[6] - key[3]
	local len = math.sqrt(dx * dx + dy * dy + dz * dz)
	return len == len and len >= map.ARROW_MIN_LENGTH
end

function map.makeArrowFlow(key)
	if not map.arrowLongEnough(key) then return nil end
	if sameKey(key, lastFlow.key) then return lastFlow.flow end
	local ok, flow = pcall(function()
		local T = api.type
		local f = T.LayerConfig.CargoFlowRenderableConfig.FlowData.new()
		f.from = T.Vec3f.new(key[1], key[2], key[3] + map.ARROW_LIFT)
		f.to = T.Vec3f.new(key[4], key[5], key[6] + map.ARROW_LIFT)
		f.speed = map.ARROW_SPEED
		f.arrowColors = arrowColors()
		f.cargoIconAlpha = map.ARROW_ICON_ALPHA
		-- no cargo type: the engine runs its icon pass (the one that asserts
		-- on a short path) once per cargo type and skips it for none; the
		-- icon was invisible anyway (1.1.0 named the passenger type)
		f.cargoTypes = {}
		return f
	end)
	if not ok then
		reportOnce("arrowErr", "arrow layer config failed: " .. tostring(flow))
		flow = nil
	end
	lastFlow.key, lastFlow.flow = key, flow
	return flow
end

-- the map view's LayerConfig: our arrow alone
function map.makeArrowConfig(key)
	local flow = map.makeArrowFlow(key)
	if not flow then return nil end
	if sameKey(key, lastArrow.key) and lastArrow.config then return lastArrow.config end
	local ok, cfg = pcall(function()
		local T = api.type
		local flows = T.LayerConfig.CargoFlowRenderableConfig.new()
		flows.flowData = { flow }
		local layer = T.LayerConfig.new()
		layer.cargoFlowRenderableConfig = flows
		return layer
	end)
	if not ok then
		reportOnce("arrowErr", "arrow layer config failed: " .. tostring(cfg))
		cfg = nil
	end
	lastArrow.key, lastArrow.config = key, cfg
	return cfg
end

-- the flows already in a layer config, as a Lua list (the engine may hand
-- a list or a userdata vector; nil, unreadable: none)
local function flowsOf(src)
	local list = src.cargoFlowRenderableConfig
	list = list and list.flowData
	local out = {}
	if type(list) == "table" then
		for _, f in ipairs(list) do out[#out + 1] = f end
	elseif type(list) == "userdata" then
		for i = 1, #list do out[#out + 1] = list[i] end
	end
	return out
end

-- A window's LayerConfig with our arrow as one more flow, or nil. The
-- engine takes one layer config per action (the base never gives an action
-- two: construction_react_util.tl mergeLayerConfig picks one), so a second
-- LayerConfig of ours would compete with the window's catchment area and
-- cargo flows; joining keeps them. A copy (the LayerConfig copy
-- constructor, type.d.tl), not the window's own: the window builds its
-- config once and renders its action again many times, and changing it in
-- place would pile our flows up in it.
function map.mergeArrow(src, key)
	local flow = map.makeArrowFlow(key)
	if not flow or src == nil then return nil end
	if lastMerge.src == src and sameKey(key, lastMerge.key) and lastMerge.config then
		return lastMerge.config
	end
	local ok, cfg = pcall(function()
		local T = api.type
		local copy = T.LayerConfig.new(src)
		local list = flowsOf(src)
		list[#list + 1] = flow
		local flows = T.LayerConfig.CargoFlowRenderableConfig.new()
		flows.flowData = list
		copy.cargoFlowRenderableConfig = flows
		return copy
	end)
	if not ok then
		reportOnce("mergeErr", "arrow not joined to the window's layer config: " .. tostring(cfg))
		cfg = nil
	end
	lastMerge.src, lastMerge.key, lastMerge.config = src, key, cfg
	return cfg
end

------------------------------------------------------------------------
-- the line: ground band (LINE_MODE = "zone")
------------------------------------------------------------------------

-- what is drawn under ZONE_KEY: a key, false (nothing) or "unknown" (after a
-- load: a band saved with the game may be there, so the first render clears)
local zoneDrawn = "unknown"

-- the band as a thin rectangle around the segment, on the ground
function map.ribbon(key, width)
	local ax, ay, bx, by = key[1], key[2], key[4], key[5]
	local dx, dy = bx - ax, by - ay
	local len = math.sqrt(dx * dx + dy * dy)
	if len <= 0 then return nil end
	local nx, ny = -dy / len * width / 2, dx / len * width / 2
	return {
		{ ax + nx, ay + ny }, { bx + nx, by + ny },
		{ bx - nx, by - ny }, { ax - nx, ay - ny },
	}
end

-- the band for the test report: "none", "unknown" (not cleared since the
-- load) or its key
function map.zoneState()
	if zoneDrawn == false then return "none" end
	if zoneDrawn == "unknown" then return "unknown" end
	return table.concat(zoneDrawn, ",")
end

function map.drawZone(key)
	if key == nil then
		if zoneDrawn == false then return end
		local ok, err = pcall(function() api.gui.mission.removeZone(map.ZONE_KEY) end)
		if not ok then reportOnce("zoneRmErr", "removeZone failed: " .. tostring(err)) end
		zoneDrawn = false
		return
	end
	if zoneDrawn ~= "unknown" and zoneDrawn ~= false and sameKey(key, zoneDrawn) then return end
	local poly = map.ribbon(key, map.ZONE_WIDTH)
	if not poly then return map.drawZone(nil) end
	local ok, err = pcall(function()
		local pts = {}
		for i, p in ipairs(poly) do pts[i] = api.type.Vec2f.new(p[1], p[2]) end
		-- no building ban, no zone animation (it would replay on each move)
		api.gui.mission.setZone(map.ZONE_KEY, pts, true, vec4(map.ZONE_COLOR), false, false)
	end)
	if not ok then reportOnce("zoneErr", "setZone failed: " .. tostring(err)) end
	zoneDrawn = key
end

------------------------------------------------------------------------
-- test input (tf3ctl event hummer_cat.test --param ...)
------------------------------------------------------------------------

-- which view sampled last: "map" (the plain map view) or the entity
-- window's content recipe (e.g. "IndustryWindowContent"), and whether that
-- window's render swapped a tooltip (false: it has no entity tooltip, so
-- nothing of ours shows there). For the test report only.
map.screen = nil
map.screenTooltip = nil

local function cursorParam(c)
	if type(c) ~= "table" then return nil end
	return core.copyPos({ x = tonumber(c.x or c[1]), y = tonumber(c.y or c[2]), z = tonumber(c.z or c[3]) })
end

local function fmtPos(o)
	return o and string.format("%.1f,%.1f,%.1f", o.x, o.y, o.z) or "nil"
end

-- { hold = true, cursor = {x, y, z} }: as if the key were down and the
-- cursor on that terrain point (cursor left out: the real mouse);
-- { hold = false } or {}: back to the real key and mouse;
-- { report = true } (with or without the above): one log line of the state:
--   mode/source/problem = the line shape, where it came from ("params" or
--   "default") and why the default was taken; origin = the press point,
--   entity = the selected entity and entityPos its position now, start = the
--   point measured from (the entity's last seen position this press, else
--   the press point); screen = the view that sampled last and window =
--   whether that is an entity window; arrowIn = where the last render's
--   arrow went ("own", "window": joined into the window's layer config,
--   "none"); zone = the band drawn now (docs/e2e.md).
function map.onTestEvent(param)
	if type(param) ~= "table" then param = {} end
	if param.hold == true then
		map.testInput = { held = true, pos = cursorParam(param.cursor) }
	elseif param.hold == false or param.report ~= true then
		map.testInput = nil
	end
	if param.report == true then
		local key = map.stepLine()
		local _h, _has, _pos, start = map.sample()
		local arrowBuilt = (lastArrow.config ~= nil and sameKey(key, lastArrow.key))
			or (lastMerge.config ~= nil and sameKey(key, lastMerge.key))
		pcall(debugPrint, string.format("[CAT] test: mode=%s source=%s problem=%q held=%s origin=%s entity=%s entityPos=%s start=%s screen=%s window=%s tooltip=%s line=%s arrow=%s arrowIn=%s zone=%s text=%s",
			tostring(map.LINE_MODE), tostring(map.LINE_SOURCE), tostring(map.LINE_PROBLEM),
			tostring(map.tracker.held), fmtPos(map.tracker.origin),
			tostring(map.entity), fmtPos(map.entityPosition(map.entity)), fmtPos(start),
			tostring(map.screen), tostring(map.screen ~= nil and map.screen ~= "map"),
			tostring(map.screenTooltip),
			key and table.concat(key, ",") or "nil",
			tostring(arrowBuilt), tostring(map.arrowWhere or "none"),
			map.zoneState(),
			string.format("%q", tostring(map.stepText()))))
	end
end

-- Builds the tooltip recipe for one set of GUI modules. A recipe belongs to
-- the react instance it was registered with, so it is made again when the
-- modules are loaded afresh (next game load) and reused otherwise.
local recipeCache = setmetatable({}, { __mode = "k" })

function map.makeRecipe(mods)
	local react, builtin = mods.react, mods.builtin
	local cached = recipeCache[react]
	if cached then return cached end
	local recipe = react.RegisterRecipe("CursorAltitudeTooltip", function(param)
		react.setMouseTransparent(true)
		local state = mods.engine_react_util.useStepState(map.stepText)
		local text = state:old()
		local child
		if text then
			-- the tooltip box (background, padding, text colour) is styled by
			-- selectors naming the base recipes (game.css.lua); under our recipe
			-- only this class brings it, as the LVM selector tooltip does
			child = builtin.TextView{
				meta = { class = map.TEXT_CLASS, mouseTransparent = true },
				text = text,
			}
		else
			child = mods.tooltips.DefaultEntityToolTip(param)
		end
		-- same shape as the base TerrainTooltip in both cases
		return builtin.BoxLayout{ children = { child } }
	end)
	recipeCache[react] = recipe
	return recipe
end

-- Our makeDefaultSelectorTooltips: same parameters as the base one.
function map.makeTooltips(mods)
	local recipe = map.makeRecipe(mods)
	return function(selectedEntityRef)
		return mods.builtin.ActionTooltip{
			recipe = recipe,
			param = { entityRef = selectedEntityRef },
		}
	end
end

-- Wraps the combined function: each render of the plain map view runs with
-- our tooltip function in the module table, and the base one put back after
-- (also when the render throws).
-- The hooks our action adds, the same ones on every render (react keeps
-- hooks by call order). Returns the line key, or nil.
local function stepMapLine()
	-- the plain map view is no entity's (also when it stands in for open
	-- windows that bring no action of their own)
	map.screen, map.screenTooltip, map.entity = "map", true, nil
	local key = map.stepLine()
	stepZone(key)
	-- only the arrow needs the view rendered again when the key moves
	if map.LINE_MODE ~= "arrow" then return nil end
	return key
end

local function useLine(mods)
	local react = mods.react
	local ok, key = pcall(function()
		react.onEvent(map.TEST_EVENT, function(_name, param) map.onTestEvent(param) end)
		-- a tool or window taking over while the key is down (a window that
		-- draws the band draws it again on its next step). LINE_MODE is fixed
		-- for the load, so the hooks keep their order.
		if map.LINE_MODE == "zone" then
			react.onUnmount(function() map.drawZone(nil) end)
		end
		return mods.engine_react_util.useStepState(stepMapLine):old()
	end)
	if not ok then
		reportOnce("lineErr", "line state failed: " .. tostring(key))
		return nil
	end
	return key
end

-- Wraps the combined function: each render of the plain map view runs with
-- our tooltip function in the module table, and the base one put back after
-- (also when the render throws). While a line is shown, the view's
-- ActionDescriptor gets our LayerConfig as one more child the same way:
-- builtin.ActionDescriptor is swapped for the render, as the base builds the
-- descriptor inside the function and hands back only the finished node.
function map.wrapCombinedFn(original, sru, mods)
	local ours = map.makeTooltips(mods)
	local builtin = mods.builtin
	return function(params, ...)
		local inner = original(params, ...)
		return function(...)
			map.installWindows(mods)
			local key = useLine(mods)
			local layer
			if map.LINE_MODE == "arrow" and key then
				layer = map.makeArrowConfig(key)
			end
			map.arrowWhere = layer and "own" or nil
			local baseAD = builtin.ActionDescriptor
			if layer then
				local added = false
				builtin.ActionDescriptor = function(p, ...)
					-- once: only the view's own descriptor, not one a chained
					-- wrap might build; and only when called as (params), the
					-- builtin also takes (ref, params), passed through untouched
					-- (as Station Coverage Filter's same swap does)
					if added or select("#", ...) > 0 or type(p) ~= "table" then
						return baseAD(p, ...)
					end
					do
						added = true
						local okL, node = pcall(builtin.LayerConfig, { config = layer })
						if okL then
							local q = {}
							for k, v in pairs(p) do q[k] = v end
							local children = {}
							for i, c in ipairs(p.children or {}) do children[i] = c end
							children[#children + 1] = node
							q.children = children
							p = q
						else
							reportOnce("layerNodeErr", "LayerConfig node failed: " .. tostring(node))
						end
					end
					return baseAD(p)
				end
			end
			local base = sru.makeDefaultSelectorTooltips
			sru.makeDefaultSelectorTooltips = ours
			-- the action function returns one node; one value keeps this free of
			-- table.pack, which plain LuaJIT lacks
			local ok, node = pcall(inner, ...)
			sru.makeDefaultSelectorTooltips = base
			builtin.ActionDescriptor = baseAD
			if not ok then error(node, 0) end
			return node
		end
	end
end

------------------------------------------------------------------------
-- entity windows
------------------------------------------------------------------------

-- Why here: every entity window (industry, town, station, vehicle, line,
-- ...) hands its map action to the view manager through the setActionFn
-- that view_manager.tl passes to make_entity_window.makeEntityWindowContent
-- (called through the module table; construction windows call it again for
-- their parts, and construction entity window scripts get the same setter).
-- Wrapping that setter reaches each window's action and nothing else:
-- construction tools, layers and the build menu are their own tool stack
-- entries and never render inside it, so their tooltips (where Alt is the
-- base Surface Snapping, and other mods show theirs) stay untouched.
--
-- During a window action's render, builtin.ActionTooltip is swapped: a
-- tooltip of recipe DefaultEntityToolTip (the industry and town windows
-- build it themselves; station, vehicle, line, maintenance, warehouse,
-- person, animal ... get it from selector_react_util.makeDefaultSelector
-- Tooltips) gets our recipe, with the window's param (entity ref and its
-- filter) passed on, so the window's usual tooltip shows when ours has no
-- text. The line shows in windows too: the band from the step (as in the
-- map view), the arrow joined into the window's own LayerConfig (catchment,
-- cargo flows, ...) as one more flow, or as a LayerConfig of ours where the
-- window brings none (swapForArrow). Nothing the window draws is removed.

-- original window action -> our wrap of it (where a window hands the
-- setter the same function again, the same wrap keeps the view manager's
-- "same action" check working; windows that build a new closure on each
-- render get a new wrap, as in vanilla), and the set of our wraps (a setter of
-- ours may hand an action to another setter of ours: the construction
-- window's parts)
local actionWraps = setmetatable({}, { __mode = "k" })
local ourActions = setmetatable({}, { __mode = "k" })
local setterWraps = setmetatable({}, { __mode = "k" })
-- our wrap -> the entity of the window that handed it to the view manager
-- (the start point while that action steps: "the selected entity")
local actionEntity = setmetatable({}, { __mode = "k" })

-- The window's entity from the proxy make_entity_window gets with the
-- setter: the view manager passes its key entity (view_manager.tl
-- setActionFn_compareProxy = params.keyEntity or params.keyNonEntity), and
-- a construction window's parts get {recipe, that proxy}
-- (make_entity_window.tl makeSetActionFnWithCombinedKey). Not a number
-- (a non-entity window's string key, unknown shapes): nil.
function map.proxyEntity(proxy)
	for _ = 1, 8 do
		if type(proxy) == "number" then return proxy end
		if type(proxy) ~= "table" then return nil end
		proxy = proxy[2]
	end
	return nil
end

-- "IndustryWindowContent/<nil>" -> "IndustryWindowContent"
local function screenName(key2)
	if type(key2) ~= "string" then return "window" end
	return key2:match("^([^/]+)") or key2
end

-- one sample per step while the window's action is mounted (follows the
-- selected entity, sees the key go up) and the band drawn from it. Returns
-- the line key for the arrow, nil in the other shapes: the window's action
-- renders again only when the arrow moves.
local function useWindowSample(mods, screen, w)
	local ok, key = pcall(function()
		mods.react.onEvent(map.TEST_EVENT, function(_name, param) map.onTestEvent(param) end)
		-- the window closed (or a tool taking over) while the key is down
		if map.LINE_MODE == "zone" then
			mods.react.onUnmount(function() map.drawZone(nil) end)
		end
		return mods.engine_react_util.useStepState(function()
			map.screen = screen
			map.entity = actionEntity[w]
			local key = map.stepLine()
			stepZone(key)
			-- a changed value re-renders the whole window (and re-joins its
			-- layer config): only keys that draw an arrow change it, so a
			-- short line (under ARROW_MIN_LENGTH) costs no window render
			if map.LINE_MODE ~= "arrow" or not map.arrowLongEnough(key) then return nil end
			return key
		end):old()
	end)
	if not ok then
		reportOnce("winSampleErr", "window sample failed: " .. tostring(key))
		return nil
	end
	return key
end

-- The swaps for one render of a window's action with the arrow shown:
-- builtin.LayerConfig gets our flow joined into the window's config
-- (mergeArrow); builtin.ActionDescriptor gets our own LayerConfig as one
-- more child when the window brought none. The windows call both inside
-- the action function (industry.tl, station_group.tl, selector_react_util
-- .tl ...), the descriptor last, as its children are built first. Only the
-- one-table calls are touched: the builtins also take (ref, params), passed
-- through as they are. Returns a function that puts both back.
local function swapForArrow(builtin, key)
	local baseLC, baseAD = builtin.LayerConfig, builtin.ActionDescriptor
	-- true once the window brought a layer config: then no own one, also when
	-- joining failed (two would compete; the window's is kept)
	local sawLayer, added = false, false
	builtin.LayerConfig = function(p, ...)
		if sawLayer or select("#", ...) > 0 or type(p) ~= "table" then
			return baseLC(p, ...)
		end
		sawLayer = true
		local cfg
		if p.config == nil then
			cfg = map.makeArrowConfig(key)
			map.arrowWhere = cfg and "own" or nil
		else
			cfg = map.mergeArrow(p.config, key)
			map.arrowWhere = cfg and "window" or nil
		end
		if not cfg then return baseLC(p) end
		local q = {}
		for k, v in pairs(p) do q[k] = v end
		q.config = cfg
		return baseLC(q)
	end
	builtin.ActionDescriptor = function(p, ...)
		if added or sawLayer or select("#", ...) > 0 or type(p) ~= "table" then
			return baseAD(p, ...)
		end
		added = true
		local layer = map.makeArrowConfig(key)
		if not layer then return baseAD(p) end
		local okL, node = pcall(baseLC, { config = layer })
		if not okL then
			reportOnce("layerNodeErr", "LayerConfig node failed: " .. tostring(node))
			return baseAD(p)
		end
		local q = {}
		for k, v in pairs(p) do q[k] = v end
		local children = {}
		for i, c in ipairs(p.children or {}) do children[i] = c end
		children[#children + 1] = node
		q.children = children
		map.arrowWhere = "own"
		return baseAD(q)
	end
	return function()
		builtin.LayerConfig, builtin.ActionDescriptor = baseLC, baseAD
	end
end

function map.wrapWindowAction(fn, screen, mods)
	if type(fn) ~= "function" or ourActions[fn] then return fn end
	local cached = actionWraps[fn]
	if cached then return cached end
	local ours = map.makeRecipe(mods)
	local builtin = mods.builtin
	local w
	w = function(...)
		local key = useWindowSample(mods, screen, w)
		local restore
		map.arrowWhere = nil
		if map.LINE_MODE == "arrow" and key then restore = swapForArrow(builtin, key) end
		local baseAT = builtin.ActionTooltip
		local swapped = false
		builtin.ActionTooltip = function(p, ...)
			-- only the one-table call naming the base entity tooltip
			if select("#", ...) == 0 and type(p) == "table" and p.recipe ~= nil
				and p.recipe == mods.tooltips.DefaultEntityToolTip then
				local q = {}
				for k, v in pairs(p) do q[k] = v end
				q.recipe = ours
				swapped = true
				return baseAT(q)
			end
			return baseAT(p, ...)
		end
		local ok, node = pcall(fn, ...)
		builtin.ActionTooltip = baseAT
		if restore then restore() end
		if map.screen == screen then map.screenTooltip = swapped end
		if not ok then error(node, 0) end
		return node
	end
	actionWraps[fn] = w
	ourActions[w] = true
	return w
end

-- our setter in place of the view manager's: the same calls, each action
-- wrapped (nil, "no action", passes as is) and bound to the window's entity
-- (the view manager makes a setter per window, so one setter is one entity;
-- a setter of ours handed in again, a construction window's part, keeps the
-- entity it was made with)
function map.wrapSetter(setter, mods, entity)
	if type(setter) ~= "function" then return setter end
	local cached = setterWraps[setter]
	if cached then return cached end
	local w = function(actionFn, key2, ...)
		local a = map.wrapWindowAction(actionFn, screenName(key2), mods)
		if type(a) == "function" and ourActions[a] then actionEntity[a] = entity end
		return setter(a, key2, ...)
	end
	setterWraps[setter] = w
	setterWraps[w] = w
	return w
end

function map.wrapMakeWindowContent(original, mods)
	return function(entity, gameCtx, isMapEditor, isSandboxMode, skipConstruction, setActionFnAndProxy, ...)
		if type(setActionFnAndProxy) == "table" and type(setActionFnAndProxy[1]) == "function" then
			-- a new table: the caller's is not ours to change; the proxy (what
			-- the windows compare instead of the function) stays the same
			local s = {}
			for k, v in pairs(setActionFnAndProxy) do s[k] = v end
			s[1] = map.wrapSetter(setActionFnAndProxy[1], mods, map.proxyEntity(setActionFnAndProxy[2]))
			setActionFnAndProxy = s
		end
		return original(entity, gameCtx, isMapEditor, isSandboxMode, skipConstruction, setActionFnAndProxy, ...)
	end
end

-- the window wrap in place, per make_entity_window module (a new one each
-- game load)
local windowsWrapped = setmetatable({}, { __mode = "k" })

-- Called from the plain map view's first render, not at bootstrap: by then
-- the view manager has loaded make_entity_window (this only looks it up),
-- and a failure here leaves the map view's tooltip working.
function map.installWindows(mods)
	if mods.windowsTried then return end
	mods.windowsTried = true
	local ok, err = pcall(function()
		local mew = mods.ug "/gui/entity_window/make_entity_window.tl"
		if type(mew) ~= "table" or windowsWrapped[mew] then return end
		local current = mew.makeEntityWindowContent
		if type(current) ~= "function" then error("makeEntityWindowContent not found") end
		mew.makeEntityWindowContent = map.wrapMakeWindowContent(current, mods)
		windowsWrapped[mew] = true
	end)
	if not ok then reportOnce("winInstallErr", "entity windows not wrapped: " .. tostring(err)) end
end

-- The line's shape from the mod settings (mod.json params), read at each
-- load: what the settings screen gave for this game. The mod itself writes
-- nothing into the save, so it stays cosmetic (no save data, no load order
-- trouble): that is why there is no in-game switch. Unreadable: the default
-- (core.DEFAULT_LINE_SHAPE, the band).
-- Read in the react state, where A08's e2e read getModParams (source
-- params, build 40456); an older note says it was not there (KB script.md,
-- 2026-11-18), so the report's source tells which (docs/e2e.md).
function map.readLineShape()
	local ok, mine = pcall(function()
		local all = api.engine.config.getModParams()
		return all and all[core.MOD_ID]
	end)
	if not ok then
		map.LINE_MODE, map.LINE_SOURCE, map.LINE_PROBLEM = core.DEFAULT_LINE_SHAPE, "default", tostring(mine)
		reportOnce("paramsErr", "mod settings not read: " .. tostring(mine))
		return
	end
	local shape, problem = core.lineShapeFrom(mine)
	map.LINE_MODE, map.LINE_PROBLEM = shape, problem
	map.LINE_SOURCE = problem == "" and "params" or "default"
	-- nil: the game gave no settings for this mod (not a fault: the default shape, no log line)
	if problem ~= "" and mine ~= nil then reportOnce("paramsBad", "mod setting not usable, default: " .. problem) end
end

-- the wrap last installed: install runs again on every game load, and this
-- module may outlive a load while selector_react_util is loaded afresh, so
-- "already done" is told by the function in place, not by a flag
local wrapped

--- Wraps the plain map view's action. Called at UI bootstrap.
function map.install(ug)
	-- the same require paths the base files use, so the same module
	-- instances (and their recipes) are shared
	local sru = ug "::/gui/main/selector_react_util.tl"
	local current = sru.makeDefaultSelectorCombinedFn
	if type(current) ~= "function" then error("makeDefaultSelectorCombinedFn not found") end
	if type(sru.makeDefaultSelectorTooltips) ~= "function" then error("makeDefaultSelectorTooltips not found") end
	if current == wrapped then return end
	local mods = {
		ug = ug,
		react = ug "::/gui/main/react.lua",
		builtin = ug "::/gui/main/builtin.lua",
		tooltips = ug "/gui/main/game_tooltips.tl",
		engine_react_util = ug "/gui/main/engine_react_util.tl",
	}
	-- a fresh load: a band may have been saved with the game (LINE_MODE
	-- "zone"); the first render clears it. The arrow's cache holds a userdata
	-- of the old load, so it goes too.
	zoneDrawn = "unknown"
	lastArrow.key, lastArrow.config = nil, nil
	lastFlow.key, lastFlow.flow = nil, nil
	lastMerge.src, lastMerge.key, lastMerge.config = nil, nil, nil
	map.arrowWhere = nil
	map.readLineShape()
	map.testInput = nil
	map.screen, map.screenTooltip, map.entity = nil, nil, nil
	-- no origin carried over from the last game
	map.tracker = core.newTracker()
	wrapped = map.wrapCombinedFn(current, sru, mods)
	sru.makeDefaultSelectorCombinedFn = wrapped
end

return map
