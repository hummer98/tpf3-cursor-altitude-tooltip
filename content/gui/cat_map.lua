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
-- A short press (TAP_SECONDS) pins the start point: the tooltip and the
-- line stay after the release until the next short press, or until a tool
-- or layer on top stops the view's steps (PIN_GAP_SECONDS).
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
-- top hides it, and nothing of it is in the save. The ground band
-- (api.gui.mission.setZone) is the fallback, one line away (LINE_MODE).
local core = require "hummer_cursor_altitude_tooltip::/gui/cat_core.lua"

local map = {}

map.TEXT_CLASS = "font-scale-tooltip, default-tooltip-configuration"

-- How the line is drawn: "arrow" (cargo flow arrow, gone with the view),
-- "zone" (a band on the ground; it is drawn into the game's mission zones,
-- so it is removed on release, on unmount and at the first render after a
-- load, or a save made meanwhile would keep it) or "off".
map.LINE_MODE = "arrow"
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

-- For this step: whether we measure (key held, or a point pinned), the
-- terrain position, and the point to measure from (the press point while
-- held, else the pin)
function map.sample()
	local held = isHeld()
	local now = appTime()
	if not held then
		local pin = map.tracker.update(false, false, nil, now)
		if not pin then return false, false, nil, nil end
		local has, pos = terrainPos()
		return true, has, pos, pin
	end
	local has, pos = terrainPos()
	return true, has, pos, map.tracker.update(true, has, pos, now)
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

-- the line's snapped end points for this step, or nil (no line)
function map.stepLine()
	-- sampled in every mode: the samples also tell the tracker that the
	-- view still steps (PIN_GAP_SECONDS)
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

-- The LayerConfig for one line key. Built only when the key changes (the
-- action renders for other reasons too) and kept for the next render.
local lastArrow = { key = nil, config = nil }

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

function map.makeArrowConfig(key)
	if not map.arrowLongEnough(key) then return nil end
	if sameKey(key, lastArrow.key) then return lastArrow.config end
	local ok, cfg = pcall(function()
		local T = api.type
		local flow = T.LayerConfig.CargoFlowRenderableConfig.FlowData.new()
		flow.from = T.Vec3f.new(key[1], key[2], key[3] + map.ARROW_LIFT)
		flow.to = T.Vec3f.new(key[4], key[5], key[6] + map.ARROW_LIFT)
		flow.speed = map.ARROW_SPEED
		flow.arrowColors = arrowColors()
		flow.cargoIconAlpha = map.ARROW_ICON_ALPHA
		-- no cargo type: the engine runs its icon pass (the one that asserts
		-- on a short path) once per cargo type and skips it for none; the
		-- icon was invisible anyway (1.1.0 named the passenger type)
		flow.cargoTypes = {}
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

-- the last tap event handled: every mounted view registers the event, and
-- one tap must toggle once (the same param table, or within TEST_TAP_GAP)
local lastTestTap = { param = nil, at = nil }
map.TEST_TAP_GAP = 0.5

-- { hold = true, cursor = {x, y, z} }: as if the key were down and the
-- cursor on that terrain point (cursor left out: the real mouse);
-- { hold = false } or {}: back to the real key and mouse;
-- { tap = true, cursor = ... }: a short press there (cursor left out: the
--   real mouse), through the same toggle as the key: pins, or drops the pin;
-- { pin = true, cursor = ... } / { pin = false }: pins there / drops the pin
--   (the same however often it arrives);
-- { report = true } (with or without the above): one log line of the state.
function map.onTestEvent(param)
	if type(param) ~= "table" then param = {} end
	local keep = param.report == true or param.tap ~= nil or param.pin ~= nil
	if param.hold == true then
		map.testInput = { held = true, pos = cursorParam(param.cursor) }
	elseif param.hold == false or not keep then
		map.testInput = nil
	end
	if param.tap == true or param.pin ~= nil then
		local pos = cursorParam(param.cursor)
		if not pos and param.pin ~= false then
			local has, p = terrainPos()
			pos = has and core.copyPos(p) or nil
		end
		if param.pin == true then
			map.tracker.pin = pos
		elseif param.pin == false then
			map.tracker.pin = nil
		else
			local now = appTime()
			local dup = lastTestTap.param == param
				or (now and lastTestTap.at and math.abs(now - lastTestTap.at) < map.TEST_TAP_GAP)
			if not dup and (pos or map.tracker.pin) then map.tracker.tap(pos) end
			lastTestTap.param, lastTestTap.at = param, now
		end
	end
	if param.report == true then
		local o = map.tracker.origin
		local key = map.stepLine()
		pcall(debugPrint, string.format("[CAT] test: mode=%s held=%s origin=%s pinned=%s pin=%s screen=%s tooltip=%s line=%s arrow=%s text=%s",
			tostring(map.LINE_MODE), tostring(map.tracker.held), fmtPos(o),
			tostring(map.tracker.pin ~= nil), fmtPos(map.tracker.pin),
			tostring(map.screen), tostring(map.screenTooltip),
			key and table.concat(key, ",") or "nil",
			tostring(lastArrow.config ~= nil and sameKey(key, lastArrow.key)),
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
	map.screen, map.screenTooltip = "map", true
	return map.stepLine()
end

local function useLine(mods)
	local react = mods.react
	local ok, key = pcall(function()
		react.onEvent(map.TEST_EVENT, function(_name, param) map.onTestEvent(param) end)
		if map.LINE_MODE == "zone" then
			-- a tool or window taking over while the key is down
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
			elseif map.LINE_MODE == "zone" then
				map.drawZone(key)
			end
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
-- text. Windows draw no line of ours: most bring their own LayerConfig
-- (catchment, cargo flows, ...) and the engine uses one, so the arrow would
-- replace what the window draws.

-- original window action -> our wrap of it (where a window hands the
-- setter the same function again, the same wrap keeps the view manager's
-- "same action" check working; windows that build a new closure on each
-- render get a new wrap, as in vanilla), and the set of our wraps (a setter of
-- ours may hand an action to another setter of ours: the construction
-- window's parts)
local actionWraps = setmetatable({}, { __mode = "k" })
local ourActions = setmetatable({}, { __mode = "k" })
local setterWraps = setmetatable({}, { __mode = "k" })

-- "IndustryWindowContent/<nil>" -> "IndustryWindowContent"
local function screenName(key2)
	if type(key2) ~= "string" then return "window" end
	return key2:match("^([^/]+)") or key2
end

-- one sample per step while the window's action is mounted (keeps the
-- pin alive across map view <-> window, sees the key go up), never a
-- re-render of the window's action: the value is always nil
local function useWindowSample(mods, screen)
	local ok, err = pcall(function()
		mods.react.onEvent(map.TEST_EVENT, function(_name, param) map.onTestEvent(param) end)
		mods.engine_react_util.useStepState(function()
			map.screen = screen
			map.sample()
			return nil
		end)
	end)
	if not ok then reportOnce("winSampleErr", "window sample failed: " .. tostring(err)) end
end

function map.wrapWindowAction(fn, screen, mods)
	if type(fn) ~= "function" or ourActions[fn] then return fn end
	local cached = actionWraps[fn]
	if cached then return cached end
	local ours = map.makeRecipe(mods)
	local builtin = mods.builtin
	local w = function(...)
		useWindowSample(mods, screen)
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
		if map.screen == screen then map.screenTooltip = swapped end
		if not ok then error(node, 0) end
		return node
	end
	actionWraps[fn] = w
	ourActions[w] = true
	return w
end

-- our setter in place of the view manager's: the same calls, each action
-- wrapped (nil, "no action", passes as is)
function map.wrapSetter(setter, mods)
	if type(setter) ~= "function" then return setter end
	local cached = setterWraps[setter]
	if cached then return cached end
	local w = function(actionFn, key2, ...)
		return setter(map.wrapWindowAction(actionFn, screenName(key2), mods), key2, ...)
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
			s[1] = map.wrapSetter(setActionFnAndProxy[1], mods)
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
	map.testInput = nil
	map.screen, map.screenTooltip = nil, nil
	lastTestTap.param, lastTestTap.at = nil, nil
	-- no origin or pin carried over from the last game
	map.tracker = core.newTracker()
	wrapped = map.wrapCombinedFn(current, sru, mods)
	sru.makeDefaultSelectorCombinedFn = wrapped
end

return map
