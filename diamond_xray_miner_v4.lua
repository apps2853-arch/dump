--!nocheck
--[[
	diamond_xray_miner.lua  v6  -  X-ray алмазов + авто-майн с поиском пути + безопасность + авто-крафт кирки +
	                               авто-хорус в Энде + авто-продажа (Delta, Luau)

	Что делает:
	  X-ray       Подсвечивает синей заливкой и обводкой алмазную руду в радиусе CONFIG.Radius блоков сквозь стены.
	  Авто-майн   Ищет ближайшую руду, строит маршрут (A*, как Baritone: ходьба, подъём, спуск, копка стен, копка вниз),
	              идёт по нему, ломает всё что мешает. Руды нет в радиусе: копает полосами на CONFIG.MineY.
	  Безопасность Не заходит в лаву/воду и клетки рядом с ними, обходит огонь, магму, кактусы и т.п., не прыгает с высоты
	              больше CONFIG.MaxFall, при опасных мобах убегает по безопасному маршруту.
	  Застревание Если копает, а блок не ломается (игра не считает его целью, защита спавна, не та рука), бот
	              переключает точку прицела, ломает мешающий блок, потом помечает клетку непроходимой и строит другой путь.
	              30 с без движения и без прогресса копки: другой маршрут (CONFIG.IdleReroute).
	  Путь        Проецирует на экран линию маршрута и клетки, которые будут сломаны (CONFIG.ShowPath).
	  Авто-крафт  Нет подходящей кирки: из железа, палок и досок крафтит железную кирку, при необходимости ставит верстак,
	              крафтит, ломает верстак.
	  Полёт       В Creative штатный, в Survival движение по камере. Сервер может откатывать перемещение.
	  Авто-незерит Ищет ancient_debris в Незере, требуется алмазная/незеритовая кирка, /sell от 4.
	  Эндермен    Не вызывает бегство. При активном майне, хорусе, крафте или полёте камера отводится от глаз.
	  Хорус       В Энде берёт топор, ломает основания растений хоруса, собирает дроп и при пустых сканах запрашивает /rtp.
	  Авто-продажа Каждый предмет из CONFIG.SellRules продаётся через /sell, когда набралось нужное число
	              (алмаз 16, хорус-фрукт 96).

	Что проверено по дампу Dump_121052588875852 (источник рядом с кодом) и что нет:
	  Проверено чтением кода игры: поля Controller, раскладка InputBus, WorldView.getBlock/isLoaded, Interaction.target и
	  survival.isDestroying, Entities.all(), протокол меню продажи (слот 53, слоты >= 54, drop), Recipes.listAll/resultOf,
	  формат click(slot, button, type) (type 1 = shift-клик), RecipePlace(containerId, rid, flag), InventoryClient:selectSlot.
	  НЕ проверено в игре: всё. Рецепты проверены по RecipeData и SurvivalItems. Ответы сервера неизвестны.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

---------------------------------------------------------------------------
-- Конфиг
---------------------------------------------------------------------------
local CONFIG = {
	Radius = 24, -- блоков, радиус подсветки и поиска руды
	MaxMarkers = 200,
	ScanInterval = 1.0,
	ScanBudgetMs = 3,

	OreNames = { "diamond_ore", "deepslate_diamond_ore" }, -- TextureIds.lua
	-- Dump_121052588875852: BlockRegistry.txt, SurvivalItems.txt (incorrect_for_iron_tool).
	Netherite = {names={"ancient_debris"}, item="ancient_debris", tier=4, mineY=15}, -- Y=15: выбранная высота поиска, не измерена
	NetheriteColor = Color3.fromRGB(255, 140, 50),
	ChorusNames = { "chorus_plant", "chorus_flower" }, -- chorus_plant есть в TextureIds.lua, chorus_flower резолвится в рантайме

	-- Продажа: предмет и сколько штук набрать перед /sell
	SellRules = { { item = "diamond", at = 16 }, { item = "chorus_fruit", at = 96 }, { item = "ancient_debris", at = 4 } },
	SellCommand = "/sell", -- SmpClient.lua: слэш-команды уходят в SmpRemotes.Chat
	SellMenuTimeout = 8,
	SellStepTimeout = 3,
	SellFailCooldown = 60,
	LootRadius = 24, LootStep = 18, -- блоки от растения и секунды на один предмет
	RtpCommand = "/rtp", RtpCooldown = 35, -- локальная пауза, не измерение сервера
	FlyBlocksPerSecond = 5, -- базовая скорость локального полёта
	UseElytra = false, -- обычный полёт по камере по умолчанию

	-- Прицел и копка
	TurnRate = 540, -- градусов в секунду
	AimToleranceDeg = 4,
	DigStallSec = 4, -- сек без прогресса копки одной клетки до смены точки прицела / пометки клетки
	StepTimeout = 14, -- сек на один шаг маршрута
	IdleReroute = 30, -- сек без движения и без прогресса копки: искать другой маршрут
	BlockedTtl = 90, -- сек, сколько клетка с проблемой считается непроходимой

	-- Безопасность
	MaxFall = 2, -- максимальная безопасная высота падения в клетках
	StopAtHealth = 6, -- остановить всё при MC_Health <= этого (nil = не проверять). Шкала 20 предполагается, не проверена
	-- EntityTypes.txt: minecraft:enderman. Высота глаз 2.55, ширина 0.6, дальность отслеживания 128.
	Enderman = {eyeHeight=2.55, radius=0.3, range=128, marginDeg=9},
	ThreatScale = 1.0, -- множитель радиусов опасности из таблицы HOSTILE
	FleeSafeDist = 20, -- до какого расстояния от мобов убегать
	FleeResumeSec = 3, -- сек без угроз до возврата к работе

	-- Поиск пути
	PathMaxNodes = 7000,
	PathRange = 48, -- максимальное удаление от старта планирования по X/Z
	DigCost = 6, -- стоимость слома одного блока в A*
	ShowPath = true,

	-- Авто-майн без видимой руды
	MineY = -58, -- уровень полос (в ванили лучшая высота алмазов). Не проверено для этой игры
	StripLength = 24,
	StripSpacing = 3,
	NeedPickTier = 3, -- 3 = железная кирка минимум для алмазной руды

	FillColor = Color3.fromRGB(0, 110, 255),
	LineColor = Color3.fromRGB(40, 150, 255),
	ChorusColor = Color3.fromRGB(190, 90, 255),
	PathColor = Color3.fromRGB(60, 255, 120),
	BreakColor = Color3.fromRGB(255, 170, 40),
	FillTransparency = 0.55,

	Hotkeys = {
		Xray = Enum.KeyCode.F6,
		Mine = Enum.KeyCode.F7,
		Sell = Enum.KeyCode.F8,
		StopAll = Enum.KeyCode.F9,
		Craft = Enum.KeyCode.Home,
		Chorus = Enum.KeyCode.End,
		Fly = Enum.KeyCode.F10, FlySpeed = Enum.KeyCode.F11, Netherite = Enum.KeyCode.F12,
	},
	Gui = { Enabled = true, Position = UDim2.new(0, 12, 0.2, 0) },
	Debug = false,
}

-- Опасные мобы: radius = на каком расстоянии убегать. Имена в формате minecraft:<имя> (Entities.lua сравнивает type с
-- "minecraft:creeper" и т.п.). В клиентском дампе определены только zombie, skeleton, spider, creeper, ender_dragon,
-- end_crystal: остальные имена взяты из ванили и не подтверждены дампом.
local HOSTILE = {
	zombie = 14, zombie_villager = 14, husk = 14, drowned = 14, skeleton = 18, stray = 18, bogged = 18,
	wither_skeleton = 14, creeper = 12, spider = 10, cave_spider = 10, witch = 14, pillager = 18, vindicator = 14,
	evoker = 16, ravager = 14, phantom = 16, slime = 8, magma_cube = 8, blaze = 16, ghast = 30, piglin_brute = 14,
	zoglin = 14, hoglin = 12, silverfish = 6, endermite = 8, shulker = 16, guardian = 14, elder_guardian = 16,
	warden = 30, vex = 14, breeze = 14, creaking = 14, ender_dragon = 40,
}

---------------------------------------------------------------------------
-- Повторный запуск
---------------------------------------------------------------------------
local genv = (type(getgenv) == "function" and getgenv()) or _G
if genv.__MC_DiamondXray then
	pcall(genv.__MC_DiamondXray.destroy)
	genv.__MC_DiamondXray = nil
end

local LP = Players.LocalPlayer
local function say(...)
	print("[DiamondXray]", ...)
end

---------------------------------------------------------------------------
-- Зависимости и проверки
---------------------------------------------------------------------------
local MC = ReplicatedStorage:WaitForChild("MC", 15)
local Client = MC and MC:WaitForChild("Client", 15)
local Shared = MC and MC:WaitForChild("Shared", 15)
if not (Client and Shared) then
	warn("[DiamondXray] ReplicatedStorage.MC.Client/Shared не найдены: другая игра или ещё не загрузилась")
	return
end

local function req(parent, ...)
	local node = parent
	for _, name in { ... } do
		node = node and node:WaitForChild(name, 10)
	end
	if not node then
		return nil, "нет модуля " .. table.concat({ ... }, ".")
	end
	local ok, res = pcall(require, node)
	if not ok then
		return nil, tostring(res)
	end
	return res
end

local InputBus, e1 = req(Client, "InputBus")
local ControllerClass, e2 = req(Client, "Controller")
local InventoryClient, e3 = req(Client, "InventoryClient")
local BlockRegistry, e4 = req(Shared, "World", "BlockRegistry")
local Config, e5 = req(Shared, "Runtime", "Config")
-- необязательные модули: без них отключаются только связанные функции
local Entities = req(Client, "Entities")
local Dims = req(Shared, "Runtime", "Dims")
local Recipes = req(Shared, "Crafting", "Recipes")
local BlockRaycast = req(Shared, "Runtime", "BlockRaycast")
local BlockRules = req(Shared, "Runtime", "BlockRules")

for _, pair in { { InputBus, e1 }, { ControllerClass, e2 }, { InventoryClient, e3 }, { BlockRegistry, e4 } } do
	if type(pair[1]) ~= "table" then
		warn("[DiamondXray] не удалось подключить модуль игры:", tostring(pair[2]))
		return
	end
end
if type(InputBus.action) ~= "function" or type(BlockRegistry.tryId) ~= "function" or type(BlockRegistry.name) ~= "function" then
	warn("[DiamondXray] в этой сборке нет InputBus.action или BlockRegistry.tryId/name")
	return
end

local STUDS = (type(Config) == "table" and type(Config.STUDS) == "number" and Config.STUDS) or 3
local band = bit32.band
local floor = math.floor

---------------------------------------------------------------------------
-- Классификация блоков по имени (BlockRegistry.name(id) -> "diamond_ore")
---------------------------------------------------------------------------
local F_AIR, F_PASS, F_LIQ, F_LAVA, F_HAZ, F_UNB, F_FALL, F_AVOID, F_UNK = 1, 2, 4, 8, 16, 32, 64, 128, 256

local NAME_FLAGS = {
	air = F_AIR, cave_air = F_AIR, void_air = F_AIR,
	water = F_LIQ, lava = F_LIQ + F_LAVA, bubble_column = F_LIQ,
	fire = F_HAZ, soul_fire = F_HAZ, magma_block = F_HAZ, cactus = F_HAZ, sweet_berry_bush = F_HAZ, wither_rose = F_HAZ,
	campfire = F_HAZ, soul_campfire = F_HAZ, powder_snow = F_HAZ, cobweb = F_HAZ, tnt = F_HAZ, nether_portal = F_HAZ,
	end_portal = F_HAZ, end_gateway = F_HAZ, pointed_dripstone = F_HAZ, lava_cauldron = F_HAZ,
	bedrock = F_UNB, barrier = F_UNB, end_portal_frame = F_UNB, command_block = F_UNB, chain_command_block = F_UNB,
	repeating_command_block = F_UNB, structure_block = F_UNB, jigsaw = F_UNB, light = F_UNB, reinforced_deepslate = F_UNB,
	obsidian = F_AVOID, crying_obsidian = F_AVOID, spawner = F_AVOID, trial_spawner = F_AVOID, chest = F_AVOID,
	trapped_chest = F_AVOID, barrel = F_AVOID, ender_chest = F_AVOID, furnace = F_AVOID, blast_furnace = F_AVOID,
	smoker = F_AVOID, hopper = F_AVOID, dispenser = F_AVOID, dropper = F_AVOID, beacon = F_AVOID,
	sand = F_FALL, red_sand = F_FALL, gravel = F_FALL, suspicious_sand = F_FALL, suspicious_gravel = F_FALL, anvil = F_FALL,
	torch = F_PASS, wall_torch = F_PASS, soul_torch = F_PASS, soul_wall_torch = F_PASS, short_grass = F_PASS, grass = F_PASS,
	tall_grass = F_PASS, fern = F_PASS, large_fern = F_PASS, dead_bush = F_PASS, vine = F_PASS, glow_lichen = F_PASS,
	rail = F_PASS, powered_rail = F_PASS, detector_rail = F_PASS, activator_rail = F_PASS, snow = F_PASS,
}
local NAME_PATTERNS = {
	{ "_concrete_powder$", F_FALL }, { "shulker_box$", F_AVOID }, { "_bed$", F_AVOID }, { "_sapling$", F_PASS },
	{ "^potted_", F_AVOID },
}

local classCache = {}
local function classify(id)
	local c = classCache[id]
	if c then
		return c
	end
	if id == 0 then
		c = F_AIR
	else
		c = 0
		local ok, name = pcall(BlockRegistry.name, id)
		if ok and type(name) == "string" then
			name = (name:gsub("^minecraft:", ""))
			c = NAME_FLAGS[name] or 0
			if c == 0 then
				for _, p in NAME_PATTERNS do
					if name:find(p[1]) then
						c = p[2]
						break
					end
				end
			end
		end
	end
	classCache[id] = c
	return c
end

local function idsOf(names)
	local set, n, missing = {}, 0, {}
	for _, name in names do
		local id = BlockRegistry.tryId(name)
		if id then
			set[id] = name
			n += 1
		else
			table.insert(missing, name)
		end
	end
	return set, n, missing
end

local OreSet, oreCount, oreMissing = idsOf(CONFIG.OreNames)
if oreCount == 0 then
	warn("[DiamondXray] ни одно имя из CONFIG.OreNames не найдено в BlockRegistry этой сборки")
	return
end
local ChorusSet, chorusCount, chorusMissing = idsOf(CONFIG.ChorusNames)
local DebrisSet, debrisCount = idsOf(CONFIG.Netherite.names)
local function inNether()
	return LP:GetAttribute("MC_Dimension") == (Dims and Dims.NETHER or "minecraft:the_nether")
end
local ChorusPlantId = BlockRegistry.tryId("chorus_plant")
local EndStoneId = BlockRegistry.tryId("end_stone")
local TableId = BlockRegistry.tryId("crafting_table")
if #oreMissing > 0 or #chorusMissing > 0 or not TableId then
	say("не найдены в BlockRegistry:", table.concat(oreMissing, ","), table.concat(chorusMissing, ","), TableId and "" or "crafting_table")
end

---------------------------------------------------------------------------
-- Поиск живых Controller, Interaction и UIRoot (один проход getgc)
---------------------------------------------------------------------------
local ctl, inter, ui = nil, nil, nil

local function ctlValid(c)
	return type(c) == "table"
		and type(c.sim) == "table"
		and type(c.sim.x) == "number"
		and type(c.world) == "table"
		and type(c.world.getBlock) == "function"
end

-- Interaction.lua: экземпляр хранит controller, survival, target, leftHeld
local function interValid(i)
	return type(i) == "table" and ctl ~= nil and rawget(i, "controller") == ctl and type(rawget(i, "survival")) == "table"
end

-- UIRoot.lua: bindContainers ставит containersBound, экземпляр хранит inv, container, screen
local function uiValid(u)
	return type(u) == "table" and rawget(u, "containersBound") == true and rawget(u,"inv") == InventoryClient and type(u.closeScreen) == "function"
end

-- Main.lua передаёт в UIRoot.opts функции, возвращающие текущие объекты мира.
local function syncWorld()
	if uiValid(ui) and type(ui.opts) == "table" and type(ui.opts.controller)=="function" and type(ui.opts.interaction)=="function" then
		local c, actor = ui.opts.controller(), ui.opts.interaction()
		ctl = ctlValid(c) and c or nil
		inter = interValid(actor) and actor or nil
	end
end
local lastGcSearch = -1e9
local function ensureController()
	syncWorld()
	if ctlValid(ctl) and interValid(inter) and uiValid(ui) then
		return ctl
	end
	if not ctlValid(ctl) then
		ctl = nil
		inter = nil
	end
	local now = os.clock()
	local interval = ctlValid(ctl) and 10 or 2 -- Controller есть, ищем только недостающее Interaction/UIRoot
	if now - lastGcSearch < interval then
		return ctl
	end
	lastGcSearch = now
	if type(getgc) ~= "function" then
		return ctl, "в Delta нет getgc"
	end
	local ok, list = pcall(getgc, true)
	if not ok or type(list) ~= "table" then
		return ctl, "getgc не отработал"
	end
	local foundCtl, foundInter, foundUi = nil, nil, nil
	for _, t in list do
		if type(t) == "table" then
			if getmetatable(t) == ControllerClass and ctlValid(t) then
				foundCtl = t -- берём последний найденный
			elseif rawget(t, "survival") ~= nil and rawget(t, "controller") ~= nil and rawget(t, "leftHeld") ~= nil then
				foundInter = t
			elseif uiValid(t) then
				foundUi = t
			end
		end
	end
	if foundCtl then
		ctl = foundCtl
	end
	if foundInter and rawget(foundInter, "controller") == ctl then
		inter = foundInter
	end
	if foundUi then
		ui = foundUi
		syncWorld()
	end
	return ctl
end

---------------------------------------------------------------------------
-- Состояние, ввод, интерфейс
---------------------------------------------------------------------------
local State = { Xray = false, Mine = false, Sell = false, Craft = false, Chorus = false, Netherite = false, Fly = false, Path = CONFIG.ShowPath }
local connections = {}
local destroyed = false
local gui, statusLabel, buttons = nil, nil, {}

local function track(c)
	table.insert(connections, c)
	return c
end

local function setStatus(text)
	say(text)
	if statusLabel then
		statusLabel.Text = text
	end
end

-- InputBus.key/mouse идемпотентны (повтор того же состояния ничего не делает), поэтому кэш нажатий не нужен:
-- именно он раньше терял повторное нажатие, когда игра сама сбрасывала leftHeld.
local function key(name, down)
	local ok, err = pcall(InputBus.action, name, down)
	if not ok then
		say("ошибка action", name, tostring(err))
	end
end

-- Держим атаку по фактическому состоянию игры (Interaction.leftHeld), а не по своей памяти.
local function setAttack(want)
	if want then
		if inter and rawget(inter, "leftHeld") == true then
			return
		end
		key("key.attack", false)
		key("key.attack", true)
	else
		if inter and rawget(inter, "leftHeld") == false then
			key("key.attack", false)
			return
		end
		key("key.attack", false)
	end
end

local function releaseKeys()
	setAttack(false)
	key("key.forward", false)
	key("key.jump", false)
	key("key.sprint", false)
end

local function refreshUi()
	local labels = {
		Xray = "X-ray", Mine = "Авто-майн", Sell = "Авто-продажа", Craft = "Авто-крафт", Chorus = "Хорус (Энд)", Netherite = "Авто-незерит", Path = "Путь", Fly = "Полёт",
	}
	for k, b in buttons do
		local on = State[k] == true
		b.Text = labels[k] .. ": " .. (on and "ВКЛ" or "ВЫКЛ")
		b.BackgroundColor3 = on and Color3.fromRGB(46, 160, 67) or Color3.fromRGB(60, 60, 66)
	end
end

---------------------------------------------------------------------------
-- Мир
---------------------------------------------------------------------------
local function world_isLoaded(world, x, z)
	local f = world.isLoaded
	if type(f) ~= "function" then
		return true
	end
	return f(world, x, z)
end

local NEIGH = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }

-- WorldView.getBlock: Y вне -64..319 и незагруженный чанк возвращают 0 (воздух). Поэтому всегда проверяем isLoaded.
local MIN_Y, MAX_Y = -63, 318
local function updateHeightBounds()
	-- Dims.lua: Nether minY=0, height=256. Exclude boundary layers as in prior planner.
	if inNether() then MIN_Y,MAX_Y=1,254 else MIN_Y,MAX_Y=-63,318 end
end
local function clsLive(world, x, y, z)
	if y < MIN_Y or y > MAX_Y or not world_isLoaded(world, x, z) then
		return F_UNK
	end
	return classify(world:getBlock(x, y, z))
end

local function isPassable(c)
	return band(c, F_AIR + F_PASS) ~= 0
end

local function dangerNearLive(world, x, y, z)
	if band(clsLive(world, x, y, z), F_LIQ + F_HAZ) ~= 0 then
		return true
	end
	for _, d in NEIGH do
		if band(clsLive(world, x + d[1], y + d[2], z + d[3]), F_LIQ + F_HAZ) ~= 0 then
			return true
		end
	end
	return false
end

local function key3(x, y, z)
	return x .. "," .. y .. "," .. z
end

---------------------------------------------------------------------------
-- Инвентарь (InventoryClient.slots[0..45], хотбар = 36..44, выбранный = slots[36 + selected])
---------------------------------------------------------------------------
local function normId(id)
	if type(id) ~= "string" then
		return nil
	end
	return (id:gsub("^minecraft:", ""))
end

local function forEachStack(fn, lo, hi)
	local slots = type(InventoryClient) == "table" and InventoryClient.slots
	if type(slots) ~= "table" then
		return
	end
	for i = lo or 0, hi or 45 do
		local stack = slots[i]
		if type(stack) == "table" and type(stack.count) == "number" and stack.count > 0 then
			if fn(i, normId(stack.id), stack) then
				return
			end
		end
	end
end

local function countItem(name)
	local total = 0
	forEachStack(function(_, id, stack)
		if id == name then
			total += stack.count
		end
	end, 9, 45)
	return total
end

local TOOL_TIER = { wooden = 1, golden = 1, stone = 2, copper = 2, iron = 3, diamond = 4, netherite = 5 }
local function toolTier(id, kind)
	local mat = id and id:match("^(%a+)_" .. kind .. "$")
	return mat and TOOL_TIER[mat] or 0
end

-- лучший инструмент указанного вида: слот, тир. Ищем только в хотбаре (36..44), туда игра кладёт shift-кликом
local function bestTool(kind, lo, hi)
	local bestSlot, bestTier = nil, 0
	forEachStack(function(i, id)
		local t = toolTier(id, kind)
		if t > bestTier then
			bestSlot, bestTier = i, t
		end
	end, lo or 36, hi or 44)
	return bestSlot, bestTier
end

local function selectedHotbarSlot()
	local sel = type(InventoryClient) == "table" and InventoryClient.selected
	if type(sel) == "number" then
		return 36 + sel
	end
	return nil
end

local function selectSlotIndex(slot)
	if slot and slot >= 36 and slot <= 44 and selectedHotbarSlot() ~= slot then
		pcall(InventoryClient.selectSlot, InventoryClient, slot - 36)
	end
end

local function equipTool(kind)
	local slot, tier = bestTool(kind)
	if slot then
		selectSlotIndex(slot)
	end
	return slot, tier
end

local function equipItem(pattern)
	local found
	forEachStack(function(i, id)
		if id and id:find(pattern) then
			found = i
			return true
		end
	end, 36, 44)
	if found then
		selectSlotIndex(found)
	end
	return found
end

local function menuIsOpen()
	return type(InventoryClient) == "table" and InventoryClient.menuOpen == true
end

---------------------------------------------------------------------------
-- Сканирование мира (по кусочкам, чтобы не было просадок кадра)
---------------------------------------------------------------------------
local Scanner = { serial = 0, found = {}, running = nil, lastStart = -1e9, ready = false }

local function newScan(world, ex, ey, ez, wantOre, wantChorus, wantDebris)
	local r = CONFIG.Radius
	local r2 = r * r
	return coroutine.wrap(function()
		local found = {}
		local n = 0
		local x0, x1 = floor(ex - r), floor(ex + r)
		local y0, y1 = floor(ey - r), floor(ey + r)
		local z0, z1 = floor(ez - r), floor(ez + r)
		for x = x0, x1 do
			local dx = x + 0.5 - ex
			for z = z0, z1 do
				local dz = z + 0.5 - ez
				if dx * dx + dz * dz <= r2 and world_isLoaded(world, x, z) then
					for y = math.max(y0, MIN_Y), math.min(y1, MAX_Y) do
						local dy = y + 0.5 - ey
						if dx * dx + dy * dy + dz * dz <= r2 then
							local id = world:getBlock(x, y, z)
							if wantOre and OreSet[id] then
								found[#found + 1] = { x = x, y = y, z = z, d = dx * dx + dy * dy + dz * dz, k = "ore", id = id }
							elseif wantDebris and DebrisSet[id] then
								found[#found + 1] = { x = x, y = y, z = z, d = dx * dx + dy * dy + dz * dz, k = "debris", id = id }
							elseif wantChorus and ChorusSet[id] then
								found[#found + 1] = { x = x, y = y, z = z, d = dx * dx + dy * dy + dz * dz, k = "chorus", id = id }
							end
						end
					end
				end
				n += 1
				if n % 64 == 0 then
					coroutine.yield(false)
				end
			end
		end
		table.sort(found, function(a, b)
			return a.d < b.d
		end)
		coroutine.yield(true, found)
	end)
end

---------------------------------------------------------------------------
-- Подсветка и путь (BoxHandleAdornment для заливки, WireframeHandleAdornment для обводки)
---------------------------------------------------------------------------
local Render = { folder = nil, markers = {}, lines = {}, segments = {}, used = 0 }

local function ensureFolder()
	if Render.folder and Render.folder.Parent then
		return Render.folder
	end
	local f = Instance.new("Folder")
	f.Name = "DiamondXray"
	local cam = workspace.CurrentCamera
	local ok = cam and pcall(function()
		f.Parent = cam
	end)
	if not (ok and f.Parent) then
		f.Parent = workspace
	end
	Render.folder = f
	return f
end

local function makeMarker(x, y, z, fillColor, lineColor)
	local part = Instance.new("Part")
	part.Name = "XrayAnchor"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.new(STUDS, STUDS, STUDS)
	part.CFrame = CFrame.new((x + 0.5) * STUDS, (y + 0.5) * STUDS, (z + 0.5) * STUDS)

	local fill = Instance.new("BoxHandleAdornment")
	fill.Adornee = part
	fill.AlwaysOnTop = true
	fill.ZIndex = 1
	fill.Size = part.Size * 1.02
	fill.Color3 = fillColor
	fill.Transparency = CONFIG.FillTransparency
	fill.Parent = part

	local wire = Instance.new("WireframeHandleAdornment")
	wire.Adornee = part
	wire.AlwaysOnTop = true
	wire.ZIndex = 2
	wire.Color3 = lineColor
	wire.Thickness = 2
	local h = STUDS * 0.51
	local c = {
		Vector3.new(-h, -h, -h), Vector3.new(h, -h, -h), Vector3.new(h, -h, h), Vector3.new(-h, -h, h),
		Vector3.new(-h, h, -h), Vector3.new(h, h, -h), Vector3.new(h, h, h), Vector3.new(-h, h, h),
	}
	local edges = { 1, 2, 2, 3, 3, 4, 4, 1, 5, 6, 6, 7, 7, 8, 8, 5, 1, 5, 2, 6, 3, 7, 4, 8 }
	local pts = {}
	for i, idx in edges do
		pts[i] = c[idx]
	end
	wire:AddLines(pts)
	wire.Parent = part

	part.Parent = ensureFolder()
	return part
end

local function clearMarkers()
	for k, part in Render.markers do
		pcall(function()
			part:Destroy()
		end)
		Render.markers[k] = nil
	end
end

local function applyMarkers(found)
	if not State.Xray then
		return
	end
	local want = {}
	local n = 0
	for _, o in found do
		if o.k == "ore" or (o.k=="chorus" and State.Chorus) or (o.k=="debris" and State.Netherite and inNether()) then
			n += 1
			if n > CONFIG.MaxMarkers then
				break
			end
			want[key3(o.x, o.y, o.z)] = o
		end
	end
	for k, part in Render.markers do
		if not want[k] then
			pcall(function()
				part:Destroy()
			end)
			Render.markers[k] = nil
		end
	end
	for k, o in want do
		if not Render.markers[k] then
			local fillC = o.k == "ore" and CONFIG.FillColor or (o.k=="debris" and CONFIG.NetheriteColor or CONFIG.ChorusColor)
			local lineC = o.k == "ore" and CONFIG.LineColor or (o.k=="debris" and CONFIG.NetheriteColor or CONFIG.ChorusColor)
			local ok, part = pcall(makeMarker, o.x, o.y, o.z, fillC, lineC)
			if ok then
				Render.markers[k] = part
			else
				say("ошибка подсветки:", tostring(part))
			end
		end
	end
end

-- линия маршрута: один якорь в нулевой точке, точки линии заданы в мировых координатах (CFrame якоря = единичный)
-- ScreenGui с полным viewport. Координаты камеры Roblox: +Y вверх, вперёд -Z.
-- Ограничиваем отрезок до проекции, затем обрезаем по границам экрана.
local function clipAxis(a, d, limit, lo, hi)
	if math.abs(d) < 1e-6 then
		if a < 0 or a > limit then return 1, 0 end
		return lo, hi
	end
	local u, v = -a / d, (limit - a) / d
	return math.max(lo, math.min(u, v)), math.min(hi, math.max(u, v))
end

local function clipLine(a, b, w, h)
	local dx, dy = b.X - a.X, b.Y - a.Y
	local lo, hi = clipAxis(a.X, dx, w, 0, 1)
	lo, hi = clipAxis(a.Y, dy, h, lo, hi)
	if lo >= hi then return end
	return a.X + dx * lo, a.Y + dy * lo, dx * (hi - lo), dy * (hi - lo)
end

local function hideLines(used)
	for i = used + 1, Render.used do Render.lines[i].Visible = false end
	Render.used = used
end

local function clearPath()
	Render.route, Render.from, Render.first = nil, nil, nil
	table.clear(Render.segments)
	hideLines(0)
end

local function drawPath(path, from, sx, sy, sz)
	if not State.Path or not path then return clearPath() end
	local start = key3(sx, sy, sz)
	if Render.route == path and Render.from == from and Render.first == start then return end
	Render.route, Render.from, Render.first = path, from, start
	Render.lastCamera = nil
	local segments = Render.segments
	table.clear(segments)
	local function center(x,y,z)
		return Vector3.new(x + 0.5, y + 0.18, z + 0.5) * STUDS
	end
	local prev = center(sx,sy,sz)
	local boxes = 0
	for i = from, math.min(#path, from + 120) do
		local n = path[i]
		local nextPoint = center(n.x, n.y, n.z)
		table.insert(segments, {prev, nextPoint, CONFIG.PathColor, 4})
		prev = nextPoint
		for _, b in n.breaks or {} do
			local p = Vector3.new(b[1], b[2], b[3]) * STUDS
			-- Ближние блоки рисуем рёбрами, дальние отмечаем короткой чертой.
			if boxes < 12 then
				local corners = {}
				for j = 0, 7 do
					corners[j] = p + Vector3.new(j%2, floor(j/2)%2, floor(j/4)) * STUDS
					for _, bit in {1,2,4} do
						if band(j, bit) ~= 0 then
							table.insert(segments, {corners[j-bit], corners[j], CONFIG.BreakColor, 2})
						end
					end
				end
				boxes += 1
			else
				local q = p + Vector3.new(0.5,0.5,0.5) * STUDS
				table.insert(segments, {q, q + Vector3.new(0,0.3,0)*STUDS, CONFIG.BreakColor, 3})
			end
		end
	end
end

local function paintPath()
	if destroyed or not Render.overlay or #Render.segments == 0 then return end
	local cam = workspace.CurrentCamera
	if not cam or not State.Path then Render.lastCamera = nil return hideLines(0) end
	local size, cf = cam.ViewportSize, cam.CFrame
	if size.X < 2 or size.Y < 2 then Render.lastCamera = nil return hideLines(0) end
	if Render.lastCamera == cam and Render.lastCf == cf and Render.lastSize == size and Render.lastFov == cam.FieldOfView then
		return
	end
	Render.lastCamera, Render.lastCf, Render.lastSize, Render.lastFov = cam, cf, size, cam.FieldOfView
	local used, near = 0, 0.08
	for _, seg in Render.segments do
		local a,b = seg[1],seg[2]
		local za,zb = -cf:PointToObjectSpace(a).Z, -cf:PointToObjectSpace(b).Z
		if za < near and zb < near then continue end
		if za < near then a = a:Lerp(b, (near-za)/(zb-za))
		elseif zb < near then b = b:Lerp(a, (near-zb)/(za-zb)) end
		local pa,pb = cam:WorldToViewportPoint(a),cam:WorldToViewportPoint(b)
		local x,y,dx,dy = clipLine(pa,pb,size.X,size.Y)
		if not x then continue end
		local length = math.sqrt(dx*dx+dy*dy)
		if not (length >= 0.5 and length < math.huge) then continue end
		used += 1
		local line = Render.lines[used]
		if not line then
			line = Instance.new("Frame")
			line.AnchorPoint = Vector2.new(0.5,0.5)
			line.BorderSizePixel = 0
			line.Active = false
			line.Parent = Render.overlay
			Render.lines[used] = line
		end
		line.BackgroundColor3 = seg[3]
		line.Position = UDim2.fromOffset(x+dx/2,y+dy/2)
		line.Size = UDim2.fromOffset(length+1,seg[4])
		line.Rotation = math.deg(math.atan2(dy,dx))
		line.Visible = true
	end
	hideLines(used)
end

---------------------------------------------------------------------------
-- Угрозы (мобы): Entities.all() -> { id = { type = "minecraft:zombie", x, y, z, removed, dead } }
---------------------------------------------------------------------------
local Threats = { list = {}, updatedAt = -1e9, lastSeen = -1e9 }

local function toLocalX(x)
	-- Dims.lua: координаты сервера содержат смещение измерения, клиент работает в локальных
	if Dims and type(Dims.toLocalX) == "function" then
		local ok, lx = pcall(Dims.toLocalX, x)
		if ok and type(lx) == "number" then
			return lx
		end
	end
	return x
end

-- Dump_121052588875852: EntityTypes.txt и Entity.Defs.Mobs2, Entities.onMove.
-- Векторы в блоках от глаз игрока. +Y вверх, pitch положителен вниз.
-- Угловой запас на движение моба выбран локально. Порог агрессии сервера неизвестен.
local Gaze = {eyes={}, world=nil}
function Gaze.sample(c)
	local eyes=Gaze.eyes
	table.clear(eyes)
	Gaze.world=c.world
	if not (Entities and type(Entities.all)=="function") then return end
	local ok,all=pcall(Entities.all)
	if not ok or type(all)~="table" then return end
	local ex,ey,ez=c:eyePos()
	local function add(x,y,z,height)
		if type(x)~="number" or type(y)~="number" or type(z)~="number" then return end
		local dx,dy,dz=toLocalX(x)-ex,y+height-ey,z-ez
		local d2=dx*dx+dy*dy+dz*dz
		if not (d2>1e-8 and d2<=CONFIG.Enderman.range^2) then return end
		local d=math.sqrt(d2)
		local margin=math.rad(CONFIG.Enderman.marginDeg)+math.atan2(CONFIG.Enderman.radius,d)
		eyes[#eyes+1]={dx/d,dy/d,dz/d,math.cos(math.min(margin,math.rad(75)))}
	end
	for _,e in all do
		if type(e)~="table" or e.removed or e.dead or (e.type~="minecraft:enderman" and e.type~="enderman") then continue end
		local height=type(e.def)=="table" and e.def.eyeHeight
		if type(height)~="number" or not (height>0 and height<5) then height=CONFIG.Enderman.eyeHeight end
		add(e.x,e.y,e.z,height)
		if e.tx~=e.x or e.ty~=e.y or e.tz~=e.z then add(e.tx,e.ty,e.tz,height) end
	end
end

function Gaze.risky(dx,dy,dz)
	for _,e in Gaze.eyes do
		if dx*e[1]+dy*e[2]+dz*e[3]>=e[4] then return true end
	end
	return false
end

function Gaze.blocked(yaw,pitch)
	if #Gaze.eyes==0 then return false end
	local y,p=math.rad(yaw),math.rad(pitch)
	return Gaze.risky(-math.sin(y)*math.cos(p),-math.sin(p),math.cos(y)*math.cos(p))
end

function Gaze.safePitch(yaw)
	-- Сначала опустить взгляд, сохраняя курс. У края острова глаза могут быть ниже нас.
	for _,pitch in {38,58,78,89,18,0,-25,-55,-85} do
		if not Gaze.blocked(yaw,pitch) then
			return pitch
		end
	end
	return nil
end

function Gaze.avoid(c)
	if c.world~=Gaze.world or #Gaze.eyes==0 then return false end
	local changed=false
	local a=c.aim
	if a and Gaze.risky(a.X,a.Y,a.Z) then c.aim=nil changed=true end
	if not Gaze.blocked(c.yaw,c.pitch) then return changed end
	local safe=Gaze.safePitch(c.yaw)
	if safe then c.pitch=safe return true end
	for _,offset in {90,-90,180} do
		if not Gaze.blocked(c.yaw+offset,55) then c.yaw+=offset c.pitch=55 return true end
	end
	return true
end

function Gaze.guard(c,input)
	if destroyed or c~=ctl or c.frozen or c.uiBlocked or c.sleepYaw or c.vehicle then return end
	if not (State.Chorus or State.Mine or State.Netherite or State.Fly or State.Craft) then
		if #Gaze.eyes>0 then table.clear(Gaze.eyes) end
		return
	end
	Gaze.sample(c)
	if Gaze.avoid(c) then
		if input then input.pitch,input.yaw=c.pitch,c.yaw end
		if inter and inter.leftHeld and (State.Chorus or State.Mine or State.Netherite) then setAttack(false) end
	end
end

local function updateThreats(c, now)
	if now - Threats.updatedAt < 0.2 then
		return
	end
	Threats.updatedAt = now
	local list = {}
	if Entities and type(Entities.all) == "function" then
		local ok, all = pcall(Entities.all)
		if ok and type(all) == "table" then
			local px, py, pz = c.sim.x, c.sim.y, c.sim.z
			for _, e in all do
				if type(e) == "table" and not e.removed and not e.dead and type(e.type) == "string" then
					local radius = HOSTILE[normId(e.type)]
					if radius and type(e.x) == "number" and type(e.y) == "number" and type(e.z) == "number" then
						radius *= (CONFIG.ThreatScale or 1)
						local ex = toLocalX(e.x)
						local dx, dy, dz = ex - px, e.y - py, e.z - pz
						local d = math.sqrt(dx * dx + dy * dy + dz * dz)
						if d <= radius then
							list[#list + 1] = { x = ex, y = e.y, z = e.z, r = radius, d = d, name = normId(e.type) }
						end
					end
				end
			end
		end
	end
	table.sort(list, function(a, b)
		return a.d < b.d
	end)
	Threats.list = list
	if #list > 0 then
		Threats.lastSeen = now
	end
end

---------------------------------------------------------------------------
-- Поиск пути (A*): ходьба, подъём на 1, спуск до MaxFall, копка стены, копка вниз
---------------------------------------------------------------------------
local Heap = {}
Heap.__index = Heap
function Heap.new()
	return setmetatable({ n = 0, f = {}, v = {} }, Heap)
end
function Heap:push(f, v)
	local n = self.n + 1
	self.n = n
	local F, V = self.f, self.v
	local i = n
	while i > 1 do
		local p = i // 2
		if F[p] <= f then
			break
		end
		F[i], V[i] = F[p], V[p]
		i = p
	end
	F[i], V[i] = f, v
end
function Heap:pop()
	local n = self.n
	local F, V = self.f, self.v
	local topV = V[1]
	local lf, lv = F[n], V[n]
	F[n], V[n] = nil, nil
	n -= 1
	self.n = n
	if n > 0 then
		local i = 1
		while true do
			local l = i * 2
			if l > n then
				break
			end
			local r = l + 1
			local m = l
			if r <= n and F[r] < F[l] then
				m = r
			end
			if F[m] >= lf then
				break
			end
			F[i], V[i] = F[m], V[m]
			i = m
		end
		F[i], V[i] = lf, lv
	end
	return topV
end

local DIRS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

local function solidFloor(c)
	return band(c, F_AIR + F_PASS + F_LIQ + F_HAZ + F_UNK) == 0
end

-- spec: sx,sy,sz (клетка ног), test(x,y,z)->bool, hx,hy,hz (точка для эвристики, nil = Дейкстра), score(node)->число
-- для выбора лучшего неполного пути, blocked{key3->время}, threats{{x,y,z,r}}, range, maxNodes.
-- Корутина: yield(false) пока считает; финал yield(true, путь|nil, неполный).
local function makePlanner(world, spec)
	return coroutine.wrap(function()
		local sx, sy, sz = spec.sx, spec.sy, spec.sz
		local range = spec.range or CONFIG.PathRange
		local now = os.clock()
		local memo = {}
		local blocked = spec.blocked or {}
		local threats = spec.threats or {}
		local test = spec.test
		local hx, hy, hz = spec.hx, spec.hy, spec.hz

		local function cls(x, y, z)
			if y < MIN_Y or y > MAX_Y or x - sx > range or sx - x > range or z - sz > range or sz - z > range then
				return F_UNK
			end
			local k = ((x - sx + 1024) * 2048 + (z - sz + 1024)) * 512 + (y + 64)
			local v = memo[k]
			if v == nil then
				v = clsLive(world, x, y, z)
				memo[k] = v
			end
			return v
		end
		local function isBlocked(x, y, z)
			local b = blocked[key3(x, y, z)]
			return b ~= nil and b > now
		end
		local function dangerNear(x, y, z)
			if band(cls(x, y, z), F_LIQ + F_HAZ) ~= 0 then
				return true
			end
			for _, d in NEIGH do
				if band(cls(x + d[1], y + d[2], z + d[3]), F_LIQ + F_HAZ) ~= 0 then
					return true
				end
			end
			return false
		end
		-- стоимость нахождения/прохода через клетку: 0 свободно, >0 копать, nil нельзя
		local function occupy(x, y, z)
			local c = cls(x, y, z)
			if band(c, F_UNK + F_LIQ + F_HAZ + F_UNB) ~= 0 then
				return nil
			end
			if dangerNear(x, y, z) then
				return nil
			end
			if band(c, F_AIR + F_PASS) ~= 0 then
				return 0
			end
			if spec.walkOnly or isBlocked(x, y, z) then
				return nil
			end
			local cost = CONFIG.DigCost
			if band(c, F_AVOID) ~= 0 then
				cost += 60
			end
			if band(c, F_FALL) ~= 0 then
				cost += 8
			end
			return cost
		end
		local function canStand(x, y, z)
			local c1 = occupy(x, y, z)
			if not c1 then
				return nil
			end
			local c2 = occupy(x, y + 1, z)
			if not c2 then
				return nil
			end
			if not solidFloor(cls(x, y - 1, z)) then
				return nil
			end
			return c1 + c2
		end
		local function tpen(x, y, z)
			local p = 0
			for _, t in threats do
				local dx, dy, dz = x + 0.5 - t.x, (y - t.y) * 0.5, z + 0.5 - t.z
				local d = math.sqrt(dx * dx + dy * dy + dz * dz)
				if d < 2 then
					return nil
				end
				if d < t.r then
					p += (t.r - d) * 3
				end
			end
			return p
		end
		local function heur(x, y, z)
			if not hx then
				return 0
			end
			return math.abs(x - hx) + math.abs(z - hz) + math.abs(y - hy) * 1.5
		end
		local function nkey(x, y, z)
			return ((x - sx + 1024) * 2048 + (z - sz + 1024)) * 512 + (y + 64)
		end

		local open = Heap.new()
		local nodes = {}
		local start = { x = sx, y = sy, z = sz, g = 0, kind = "start", closed = false }
		nodes[nkey(sx, sy, sz)] = start
		open:push(heur(sx, sy, sz), start)

		local function relax(par, x, y, z, cost, kind)
			if isBlocked(x, y, z) then
				return
			end
			local tp = tpen(x, y, z)
			if not tp then
				return
			end
			local k = nkey(x, y, z)
			local g = par.g + cost + tp
			local n = nodes[k]
			if n then
				if n.closed or n.g <= g then
					return
				end
			else
				n = { x = x, y = y, z = z, closed = false }
				nodes[k] = n
			end
			n.g, n.parent, n.kind = g, par, kind
			open:push(g + heur(x, y, z), n)
		end

		local best, bestScore = start, -1e18
		local goalNode = nil
		local expansions = 0
		local maxNodes = spec.maxNodes or CONFIG.PathMaxNodes
		while open.n > 0 do
			local n = open:pop()
			if not n.closed then
				n.closed = true
				expansions += 1
				if test(n.x, n.y, n.z) then
					goalNode = n
					break
				end
				local sc
				if spec.score then
					sc = spec.score(n.x, n.y, n.z) - n.g * 0.05
				else
					sc = -heur(n.x, n.y, n.z) - n.g * 0.001
				end
				if sc > bestScore then
					best, bestScore = n, sc
				end
				if expansions >= maxNodes then
					break
				end
				if expansions % 200 == 0 then
					coroutine.yield(false)
				end
				local x, y, z = n.x, n.y, n.z
				for _, d in DIRS do
					local nx, nz = x + d[1], z + d[2]
					local cw = canStand(nx, y, nz)
					if cw then
						relax(n, nx, y, nz, 1 + cw, "walk")
					else
						-- спуск: свободно на уровне ног и головы, под ногами пустота
						local f1 = occupy(nx, y, nz)
						local f2 = f1 and occupy(nx, y + 1, nz)
						if f1 and f2 and band(cls(nx, y - 1, nz), F_AIR + F_PASS) ~= 0 then
							for k = 1, CONFIG.MaxFall do
								local ly = y - k
								if not isPassable(cls(nx, ly, nz)) then
									break
								end
								local below = cls(nx, ly - 1, nz)
								if solidFloor(below) then
									if not dangerNear(nx, ly, nz) then
										relax(n, nx, ly, nz, 1 + f1 + f2 + 2 * k, "descend")
									end
									break
								elseif band(below, F_LIQ + F_HAZ + F_UNK) ~= 0 then
									break
								end
							end
						end
					end
					-- подъём на 1 блок
					local hroom = occupy(x, y + 2, z)
					if hroom then
						local ca = canStand(nx, y + 1, nz)
						if ca then
							relax(n, nx, y + 1, nz, 2 + hroom + ca, "ascend")
						end
					end
				end
				-- копка вниз: ломаем пол и падаем на 1
				local g1 = cls(x, y - 1, z)
				if
					not spec.walkOnly and band(g1, F_AIR + F_PASS + F_LIQ + F_HAZ + F_UNB + F_UNK) == 0
					and not isBlocked(x, y - 1, z)
					and not dangerNear(x, y - 1, z)
					and solidFloor(cls(x, y - 2, z))
				then
					local cost = CONFIG.DigCost + 1
					if band(g1, F_AVOID) ~= 0 then
						cost += 60
					end
					relax(n, x, y - 1, z, cost, "down")
				end
			end
		end

		if spec.walkOnly and not goalNode then
			coroutine.yield(true,nil,false)
			return
		end
		local endNode = goalNode or best
		if endNode == start then
			if goalNode then
				coroutine.yield(true, {}, false)
			else
				coroutine.yield(true, nil, false)
			end
			return
		end
		local rev = {}
		local n = endNode
		while n and n ~= start do
			table.insert(rev, n)
			n = n.parent
		end
		local path = {}
		for i = #rev, 1, -1 do
			local node = rev[i]
			local p = node.parent
			local br = {}
			local function add(x, y, z)
				if not isPassable(cls(x, y, z)) then
					br[#br + 1] = { x, y, z }
				end
			end
			if node.kind == "walk" or node.kind == "descend" then
				add(node.x, p.y + 1, node.z)
				add(node.x, p.y, node.z)
			elseif node.kind == "ascend" then
				add(p.x, p.y + 2, p.z)
				add(node.x, node.y + 1, node.z)
				add(node.x, node.y, node.z)
			elseif node.kind == "down" then
				add(p.x, p.y - 1, p.z)
			end
			path[#path + 1] = { x = node.x, y = node.y, z = node.z, kind = node.kind, breaks = br, sx = p.x, sy = p.y, sz = p.z }
		end
		coroutine.yield(true, path, goalNode == nil)
	end)
end

---------------------------------------------------------------------------
-- Прицел, ходьба, копка
---------------------------------------------------------------------------
local function aimAt(c, tx, ty, tz, dt)
	local ex, ey, ez = c:eyePos()
	local dx, dy, dz = tx - ex, ty - ey, tz - ez
	local h = math.sqrt(dx * dx + dz * dz)
	-- Controller.lookVec: dir = (-sin(yaw)cos(p), -sin(p), cos(yaw)cos(p))
	local yawT = h > 0.05 and math.deg(math.atan2(-dx, dz)) or c.yaw
	local pitchT = math.deg(-math.atan2(dy, math.max(h, 1e-4)))
	local blocked=Gaze.blocked(yawT,pitchT)
	if blocked then pitchT=Gaze.safePitch(yawT) or c.pitch end
	local dyaw = ((yawT - c.yaw + 180) % 360) - 180
	local dpitch = pitchT - c.pitch
	local maxStep = CONFIG.TurnRate * math.max(dt, 1 / 120)
	c.yaw = c.yaw + math.clamp(dyaw, -maxStep, maxStep)
	c.pitch = math.clamp(c.pitch + math.clamp(dpitch, -maxStep, maxStep), -90, 90)
	local diverted=Gaze.avoid(c)
	local tol = CONFIG.AimToleranceDeg
	local yawOk = h < 0.3 or math.abs(dyaw) <= tol
	return not blocked and not diverted and yawOk and math.abs(dpitch) <= tol, dyaw, dpitch, blocked or diverted
end

local function releaseMove()
	key("key.forward", false)
	key("key.jump", false)
	key("key.sprint", false)
end

local function walkToward(c, dt, tx, tz, jump, sprint)
	local _, ey = c:eyePos()
	local _,dyaw,_,diverted=aimAt(c,tx,ey,tz,dt)
	if diverted then
		local yaw=math.deg(math.atan2(c.sim.x-tx,tz-c.sim.z))
		dyaw=((yaw-c.yaw+180)%360)-180
	end
	key("key.forward", math.abs(dyaw) < 35)
	key("key.jump", jump == true)
	key("key.sprint", sprint == true)
end

local Nav = {
	goal = nil, path = nil, i = 1, partial = false, plan = nil, start = nil, blocked = {},
	moveAt = os.clock(), markX = 0, markY = 0, markZ = 0, stepAt = 0, nextPlanAt = 0,
	reroutes = {}, giveUp = false, lastReason = "",
}

function Nav.blockCell(x, y, z)
	Nav.blocked[key3(x, y, z)] = os.clock() + CONFIG.BlockedTtl
end

function Nav.setGoal(goal)
	clearPath()
	Nav.goal = goal
	Nav.path, Nav.plan, Nav.partial, Nav.giveUp = nil, nil, false, false
	Nav.moveAt = os.clock()
	Nav.nextPlanAt = 0
	Nav.reroutes = {}
end

function Nav.clear()
	Nav.goal, Nav.path, Nav.plan, Nav.giveUp = nil, nil, nil, false
	clearPath()
end

function Nav.reroute(reason)
	clearPath()
	local now = os.clock()
	local step = Nav.path and Nav.path[Nav.i]
	if step then
		Nav.blockCell(step.x, step.y, step.z)
		for _, b in step.breaks do
			Nav.blockCell(b[1], b[2], b[3])
		end
	end
	Nav.path, Nav.plan = nil, nil
	table.insert(Nav.reroutes, now)
	while #Nav.reroutes > 0 and now - Nav.reroutes[1] > 180 do
		table.remove(Nav.reroutes, 1)
	end
	Nav.lastReason = reason
	say("другой маршрут:", reason)
	if #Nav.reroutes >= 3 then
		Nav.giveUp = true
	end
end

local ALT = { { 0, 0, 0 }, { 0.28, 0, 0 }, { -0.28, 0, 0 }, { 0, 0, 0.28 }, { 0, 0, -0.28 }, { 0, 0.3, 0 }, { 0, -0.3, 0 } }
local Dig = { key = nil, since = 0, lastActive = 0, alt = 1, mismatchSince = nil, altRot = 0, stalls = 0, override = nil, tool = "pickaxe" }

local function digReset()
	Dig.key, Dig.override, Dig.mismatchSince, Dig.altRot, Dig.stalls = nil, nil, nil, 0, 0
end

-- Ломает клетку (bx,by,bz). Возвращает "digging" | "done" | "unsafe" | "stalled".
-- Прицел сверяется с реальной целью игры (Interaction.target), а не с собственным расчётом:
-- игра ломает блок, который попал под луч, поэтому мешающий блок между глазами и целью надо ломать первым.
local function digCell(c, dt, bx, by, bz)
	local world = c.world
	local now = os.clock()
	local baseCl = clsLive(world, bx, by, bz)
	if isPassable(baseCl) then
		setAttack(false)
		digReset()
		return "done"
	end
	if band(baseCl, F_UNK + F_LIQ + F_HAZ + F_UNB) ~= 0 or dangerNearLive(world, bx, by, bz) then
		setAttack(false)
		return "unsafe"
	end
	local tx, ty, tz = bx, by, bz
	local ov = Dig.override
	if ov then
		if isPassable(clsLive(world, ov[1], ov[2], ov[3])) then
			Dig.override = nil
		else
			tx, ty, tz = ov[1], ov[2], ov[3]
		end
	end
	local k = key3(tx, ty, tz)
	if Dig.key ~= k then
		Dig.key, Dig.since, Dig.lastActive, Dig.alt = k, now, now, 1
		Dig.mismatchSince, Dig.altRot, Dig.stalls = nil, 0, 0
	end

	local kind = Dig.tool
	if band(clsLive(world, tx, ty, tz), F_FALL) ~= 0 and bestTool("shovel") then
		kind = "shovel"
	end
	equipTool(kind)

	local off = ALT[Dig.alt]
	local aimed,_,_,diverted = aimAt(c, tx + 0.5 + off[1], ty + 0.5 + off[2], tz + 0.5 + off[3], dt)
	if diverted then
		setAttack(false)
		if os.clock()-Dig.since>CONFIG.DigStallSec then return "stalled" end
		return "digging"
	end
	local t = inter and rawget(inter, "target")
	local match
	if inter then
		match = type(t) == "table" and t.x == tx and t.y == ty and t.z == tz
	else
		match = aimed
	end
	-- Interaction.tick: если в прицеле ближе блока стоит сущность (моб, предмет), блок не ломается совсем
	local entityBlocks = false
	if match and Entities and type(Entities.targeted) == "function" then
		local okE, ent = pcall(Entities.targeted)
		if okE and ent ~= nil then
			entityBlocks = true
			match = false
		end
	end

	if aimed and not match then
		if not Dig.mismatchSince then
			Dig.mismatchSince = now
		end
		if now - Dig.mismatchSince > 0.5 then
			Dig.alt = Dig.alt % #ALT + 1
			Dig.mismatchSince = now
			Dig.altRot += 1
		end
		if Dig.altRot >= #ALT and type(t) == "table" and not Dig.override then
			-- ни одна точка не даёт попасть: мешает другой блок, ломаем его, если безопасно
			local tc = clsLive(world, t.x, t.y, t.z)
			if entityBlocks or (t.x == tx and t.y == ty and t.z == tz) then
				Nav.blockCell(bx, by, bz)
				setAttack(false)
				return "stalled"
			elseif not isPassable(tc) and band(tc, F_UNK + F_LIQ + F_HAZ + F_UNB) == 0 and not dangerNearLive(world, t.x, t.y, t.z) then
				Dig.override = { t.x, t.y, t.z }
				Dig.key = nil
			else
				Nav.blockCell(bx, by, bz)
				setAttack(false)
				return "stalled"
			end
		end
	elseif match then
		Dig.mismatchSince = nil
		Dig.altRot = 0
	end
	setAttack(match == true)

	local sv = inter and rawget(inter, "survival")
	local dp = sv and rawget(sv, "destroyPos")
	local active = sv ~= nil and rawget(sv, "isDestroying") == true and type(dp) == "table" and dp[1] == tx and dp[2] == ty and dp[3] == tz
	if active then
		Dig.lastActive = now
		Nav.moveAt = now
	end
	if now - Dig.lastActive > CONFIG.DigStallSec then
		Dig.stalls += 1
		Dig.lastActive = now
		if Dig.stalls == 1 then
			key("key.attack", false) -- свежее нажатие со следующего кадра
		elseif Dig.stalls == 2 then
			Dig.alt = Dig.alt % #ALT + 1
		else
			Nav.blockCell(tx, ty, tz)
			Nav.blockCell(bx, by, bz)
			setAttack(false)
			return "stalled"
		end
	end
	return "digging"
end

local function curCell(c)
	return floor(c.sim.x), floor(c.sim.y + 1e-4), floor(c.sim.z)
end

local function inBox(cx, cy, cz, a, b)
	return cx >= math.min(a.x, b.x) and cx <= math.max(a.x, b.x)
		and cy >= math.min(a.y, b.y) - 1 and cy <= math.max(a.y, b.y) + 1
		and cz >= math.min(a.z, b.z) and cz <= math.max(a.z, b.z)
end

-- Один тик навигации. goal = { test(x,y,z), hx,hy,hz, score, sprint, maxNodes, label }.
-- Возвращает "idle" | "planning" | "moving" | "digging" | "arrived" | "failed".
local function navTick(c, dt, now)
	local goal = Nav.goal
	if not goal then
		return "idle"
	end
	local world = c.world
	local cx, cy, cz = curCell(c)

	local ddx, ddy, ddz = c.sim.x - Nav.markX, c.sim.y - Nav.markY, c.sim.z - Nav.markZ
	if ddx * ddx + ddy * ddy + ddz * ddz > 0.0625 then
		Nav.markX, Nav.markY, Nav.markZ = c.sim.x, c.sim.y, c.sim.z
		Nav.moveAt = now
	end
	if now - Nav.moveAt > CONFIG.IdleReroute then
		Nav.reroute(("нет движения и прогресса %d с"):format(CONFIG.IdleReroute))
		Nav.moveAt = now
	end
	if Nav.giveUp then
		Nav.giveUp = false
		releaseMove()
		setAttack(false)
		return "failed"
	end

	if goal.test(cx, cy, cz) then
		clearPath()
		releaseMove()
		return "arrived"
	end

	if Nav.plan then
		local t0 = os.clock()
		repeat
			local ok, done, path, partial = pcall(Nav.plan)
			if not ok then
				say("ошибка планировщика:", tostring(done))
				Nav.plan = nil
				return "failed"
			end
			if done then
				Nav.plan = nil
				if path and #path > 0 then
					Nav.path, Nav.i, Nav.partial, Nav.stepAt = path, 1, partial == true, now
				else
					return "failed"
				end
				break
			end
		until (os.clock() - t0) * 1000 >= 4
		if Nav.plan then
			releaseMove()
			return "planning"
		end
	end

	if not Nav.path then
		if now < Nav.nextPlanAt then
			releaseMove() -- пока нет маршрута, не бежим вслепую
			return "planning"
		end
		releaseMove()
		setAttack(false)
		local threats = {}
		for _, t in Threats.list do
			threats[#threats + 1] = t
		end
		Nav.start = { x = cx, y = cy, z = cz }
		Nav.plan = makePlanner(world, {
			sx = cx, sy = cy, sz = cz, test = goal.test, hx = goal.hx, hy = goal.hy, hz = goal.hz, score = goal.score,
			blocked = Nav.blocked, threats = threats, maxNodes = goal.maxNodes, walkOnly=goal.walkOnly,
		})
		Nav.nextPlanAt = now + 0.4
		return "planning"
	end

	local path = Nav.path
	if Nav.i > #path then
		Nav.path = nil
		clearPath()
		return "planning"
	end
	local step = path[Nav.i]
	local src = { x = step.sx, y = step.sy, z = step.sz }
	if cx == step.x and cy == step.y and cz == step.z then
		Nav.i += 1
		Nav.stepAt = now
		digReset()
		return "moving"
	end
	if not inBox(cx, cy, cz, src, step) then
		-- ушли с маршрута: либо опережаем шаги, либо перестраиваем
		local advanced = false
		for j = Nav.i + 1, math.min(#path, Nav.i + 3) do
			local s = path[j]
			if s.x == cx and s.y == cy and s.z == cz then
				Nav.i = j + 1
				Nav.stepAt = now
				advanced = true
				break
			end
		end
		if not advanced then
			if now - Nav.stepAt > 1.5 then
				Nav.path = nil
				clearPath()
				return "planning"
			end
		else
			return "moving"
		end
	end
	if Nav.i > 0 then
		drawPath(path, Nav.i, cx, cy, cz)
	end
	if now - Nav.stepAt > CONFIG.StepTimeout then
		Nav.reroute("шаг маршрута не выполняется " .. CONFIG.StepTimeout .. " с")
		Nav.stepAt = now
		return "planning"
	end

	if goal.walkOnly and (not solidFloor(clsLive(world,step.x,step.y-1,step.z)) or step.kind=="down") then
		releaseMove()
		setAttack(false)
		Nav.clear()
		return "failed"
	end
	-- мир мог измениться: цель шага должна оставаться безопасной
	if dangerNearLive(world, step.x, step.y, step.z) or dangerNearLive(world, step.x, step.y + 1, step.z) then
		Nav.blockCell(step.x, step.y, step.z)
		Nav.path = nil
		clearPath()
		releaseMove()
		return "planning"
	end

	-- клетки, которые надо расчистить, сверху вниз как их видит луч из глаз
	local cells
	if step.kind == "walk" or step.kind == "descend" then
		cells = { { step.x, src.y + 1, step.z }, { step.x, src.y, step.z } }
	elseif step.kind == "ascend" then
		cells = { { src.x, src.y + 2, src.z }, { step.x, step.y + 1, step.z }, { step.x, step.y, step.z } }
	else
		cells = { { src.x, src.y - 1, src.z } }
	end
	for _, cell in cells do
		local cl = clsLive(world, cell[1], cell[2], cell[3])
		if not isPassable(cl) then
			if goal.walkOnly or band(cl, F_UNK + F_LIQ + F_HAZ + F_UNB) ~= 0 or dangerNearLive(world, cell[1], cell[2], cell[3]) then
				Nav.blockCell(cell[1], cell[2], cell[3])
				Nav.path = nil
				clearPath()
				releaseMove()
				return "planning"
			end
			releaseMove()
			Dig.tool = goal.tool or "pickaxe"
			local r = digCell(c, dt, cell[1], cell[2], cell[3])
			if r == "stalled" or r == "unsafe" then
				Nav.path = nil
				clearPath()
				Nav.reroutes[#Nav.reroutes + 1] = now
				return "planning"
			end
			Nav.stepAt = now
			return "digging"
		end
	end
	setAttack(false)
	digReset()

	if step.kind == "down" then
		-- пол сломан: встаём по центру клетки, чтобы провалиться, дальше падаем сами
		local offx, offz = c.sim.x - (src.x + 0.5), c.sim.z - (src.z + 0.5)
		if offx * offx + offz * offz > 0.04 then
			walkToward(c, dt, src.x + 0.5, src.z + 0.5, false, false)
		else
			releaseMove()
		end
	else
		local jump = step.kind == "ascend" and c.sim.y < step.y + 0.01
		walkToward(c, dt, step.x + 0.5, step.z + 0.5, jump, goal.sprint)
	end
	return "moving"
end

---------------------------------------------------------------------------
-- Продажа (меню /sell: DonutMenu.lua). Предмет задаётся правилом CONFIG.SellRules
---------------------------------------------------------------------------
local Remotes = MC:FindFirstChild("SmpRemotes")
local ChatRemote = Remotes and Remotes:FindFirstChild("Chat")
local EventRemote = Remotes and Remotes:FindFirstChild("Event")

local Seller = { phase = "idle", item = "diamond", startedAt = 0, sentAt = 0, before = 0, cooldownUntil = {}, dumped = false }

local function rowIsItem(row)
	local s = type(row) == "table" and row[2]
	if type(s) == "table" then
		return normId(s.id or s[1]) == Seller.item
	end
	return false
end

local function sellFinish(msg, failed)
	Seller.phase = "idle"
	if failed then
		Seller.cooldownUntil[Seller.item] = os.clock() + CONFIG.SellFailCooldown
	end
	setStatus(msg)
end

local function dumpPacket(packet)
	if not CONFIG.Debug or Seller.dumped then
		return
	end
	Seller.dumped = true
	say("пакет меню: selling =", tostring(packet.selling), "token =", typeof(packet.token))
	for i, row in packet.rows or {} do
		local s = type(row) == "table" and row[2]
		say("row", i, "slot", tostring(row[1]), "stack:", type(s), type(s) == "table" and tostring(s.id) or "", "label:", type(row[3]))
		if i >= 12 then
			break
		end
	end
end

local function handleMenu(packet)
	if packet.token==nil then return end
	dumpPacket(packet)
	local token = packet.token
	local items = {}
	local invSlot, boxCount = nil, 0
	for _, row in packet.rows or {} do
		local slot = type(row)=="table" and row[1]
		if type(slot)~="number" or slot%1~=0 or slot<0 or slot>=90 or items[slot] then
			sellFinish("Неизвестная раскладка /sell",true)
			return
		else
			if slot>=0 and slot<53 and not rowIsItem(row) then
				sellFinish("В продаже есть другой предмет, проверь меню", true)
				return
			end
			items[slot] = row
			if rowIsItem(row) then
				if slot >= 54 and slot < 90 then
					invSlot = invSlot or slot
				elseif slot >= 0 and slot < 53 then
					boxCount += 1
				end
			end
		end
	end

	if Seller.token==token and Seller.invSlot==invSlot and Seller.boxCount==boxCount then return end
	Seller.token,Seller.invSlot,Seller.boxCount=token,invSlot,boxCount
	if invSlot then
		local free = nil
		for s = 0, 52 do
			if not items[s] then
				free = s
				break
			end
		end
		if not free then
			EventRemote:FireServer("donutExit", token)
			sellFinish("ящик продажи заполнен, продажа прервана", true)
			return
		end
		Seller.phase = "moving"
		Seller.sentAt = os.clock()
		EventRemote:FireServer("donutClick", token, invSlot, { drop = free }) -- DonutMenu.lua:977 dropSell
		return
	end

	if boxCount > 0 then
		if not items[53] then
			sellFinish("Нет кнопки подтверждения /sell",true)
			return
		end
		Seller.phase = "confirming"
		Seller.sentAt = os.clock()
		EventRemote:FireServer("donutClick", token, 53, {}) -- слот 53 = кнопка продажи (DonutMenu.lua:900, 1109)
		return
	end

	EventRemote:FireServer("donutExit", token)
	sellFinish("в меню продажи нет предмета " .. Seller.item, true)
end

local function startSell(item)
	if not (ChatRemote and EventRemote) then
		setStatus("нет SmpRemotes.Chat или SmpRemotes.Event: продажа недоступна")
		Seller.cooldownUntil[item] = os.clock() + CONFIG.SellFailCooldown
		return
	end
	Seller.item = item
	Seller.token = nil
	Seller.phase = "opening"
	Seller.startedAt = os.clock()
	Seller.before = countItem(item)
	releaseKeys()
	Nav.clear()
	setStatus(("продажа: отправляю %s (%s: %d)"):format(CONFIG.SellCommand, item, Seller.before))
	ChatRemote:FireServer(CONFIG.SellCommand)
end

if EventRemote and EventRemote:IsA("RemoteEvent") then
	track(EventRemote.OnClientEvent:Connect(function(kind, packet)
		if Seller.phase == "idle" then
			return
		end
		if kind == "donutMenu" and type(packet) == "table" and packet.selling == true and type(packet.rows) == "table" then
			if Seller.phase == "confirming" or Seller.phase=="sync" then
				return
			end
			handleMenu(packet)
		elseif kind == "donutClose" and Seller.phase ~= "opening" then
			if Seller.phase=="confirming" then
				Seller.phase,Seller.sentAt="sync",os.clock()
			elseif Seller.phase~="sync" then
				sellFinish("Меню закрыто до подтверждения продажи",true)
			end
		end
	end))
end

local function sellTick()
	local now = os.clock()
	if Seller.phase == "idle" then
		return
	end
	if Seller.phase=="sync" then
		local left=countItem(Seller.item)
		if left<Seller.before then
			sellFinish(("После /sell: %s, было %d, осталось %d"):format(Seller.item,Seller.before,left),false)
		elseif now-Seller.sentAt>CONFIG.SellStepTimeout then
			sellFinish("Продажа не подтверждена инвентарём",true)
		end
		return
	end
	if Seller.phase == "opening" and now - Seller.startedAt > CONFIG.SellMenuTimeout then
		sellFinish("меню продажи не открылось, пауза " .. CONFIG.SellFailCooldown .. " с", true)
	elseif (Seller.phase == "moving" or Seller.phase == "confirming") and now - Seller.sentAt > CONFIG.SellStepTimeout then
		if Seller.phase == "confirming" then
			sellFinish("Нет подтверждения закрытия /sell, проверь меню",true)
		else
			sellFinish("сервер не ответил на перенос предмета", true)
		end
	end
end

local function inEnd()
	return LP:GetAttribute("MC_Dimension") == (Dims and Dims.END or "minecraft:the_end")
end

local function sellCheck(now)
	for _, rule in CONFIG.SellRules do
		local enabled = State.Sell or (State.Chorus and inEnd() and rule.item=="chorus_fruit")
			or (State.Netherite and inNether() and rule.item==CONFIG.Netherite.item)
		if enabled and (rule.item~=CONFIG.Netherite.item or inNether()) and now >= (Seller.cooldownUntil[rule.item] or 0) and countItem(rule.item) >= rule.at then
			startSell(rule.item)
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Авто-крафт железной кирки (3 железа + 2 палки; палки из досок; верстак ставим сами и ломаем)
---------------------------------------------------------------------------
-- Dump_121052588875852: UI.Screens, MenuScreens, Survival.Inventory,
-- UI.RecipeBook, Crafting.Recipes, InventoryClient и UI.UIRoot.bindContainers.
local Craft = {
	running = false, abort = false, cooldownUntil = 0, lastCheck = -math.huge,
	first = 9, last = 44, bar = 36, tableFirst = 10, tableLast = 45,
	result = 0, inventoryId = 0, owned = nil, note = "", label = nil,
}

function Craft.status(msg)
	if Craft.note == msg then return end
	Craft.note = msg
	if Craft.label then Craft.label.Text = msg end
	if msg ~= "" then say("крафт:", msg) end
end

local function pickTierOwned()
	local _, tier = bestTool("pickaxe", 9, 45)
	return tier
end

function Craft.count(name, cont)
	local total = 0
	local lo, hi = Craft.first, Craft.last
	if cont then lo, hi = Craft.tableFirst, Craft.tableLast end
	for i = lo, hi do
		local s
		if cont then s = cont.model.get(i) else s = InventoryClient.slots[i] end
		if type(s) == "table" and normId(s.id) == name and type(s.count) == "number" and s.count > 0 then
			total += s.count
		end
	end
	return total
end

local function craftDecision()
	if not InventoryClient.ready then return nil, "Жду инвентарь" end
	if InventoryClient.mode == "spectator" then return nil, "В режиме наблюдателя крафт недоступен" end
	if InventoryClient.carried then return nil, "Положи предмет с курсора в инвентарь" end
	local _, barTier = bestTool("pickaxe")
	if barTier >= CONFIG.NeedPickTier then return nil, "Кирка уже в хотбаре" end
	local slot, tier = bestTool("pickaxe", Craft.first, Craft.last)
	if tier >= CONFIG.NeedPickTier then return {movePick = slot} end
	if toolTier(normId((InventoryClient.slots[45] or {}).id), "pickaxe") >= CONFIG.NeedPickTier then
		return nil, "Переложи кирку из второй руки в хотбар"
	end
	if not TableId or not Recipes then return nil, "Не найдены Recipes или crafting_table" end
	if not interValid(inter) or not uiValid(ui) then return nil, "Жду Interaction и UIRoot" end
	if ctl.sim.crouching then return nil,"Отпусти приседание для работы с верстаком" end
	local folder = MC:FindFirstChild("Remotes")
	local remote = folder and folder:FindFirstChild("RecipePlace")
	if not remote or not remote:IsA("RemoteEvent") then return nil, "Жду RecipePlace" end
	local iron = Craft.count("iron_ingot")
	if iron < 3 then return nil, ("Слитки железа %d/3"):format(iron) end
	local needSticks = Craft.count("stick") < 2
	-- Повтор после прерванного крафта не должен тратить доски на второй верстак.
	local nearby
	local cx, cy, cz = curCell(ctl)
	if BlockRaycast and inter.reach then
		local ex,ey,ez = ctl:eyePos()
		for dx=-2,2 do
			for dz=-2,2 do
				for dy=-1,1 do
					local x,y,z=cx+dx,cy+dy,cz+dz
					if not world_isLoaded(ctl.world,x,z) or ctl.world:getBlock(x,y,z)~=TableId or dangerNearLive(ctl.world,x,y,z) then continue end
					local v=Vector3.new(x+.5-ex,y+.5-ey,z+.5-ez)
					if v.Magnitude<.01 then continue end
					local u=v.Unit
					local hit=BlockRaycast.cast(ctl.world,ex,ey,ez,u.X,u.Y,u.Z,inter:reach(),nil,false)
					if hit and hit.x==x and hit.y==y and hit.z==z then nearby={x,y,z} break end
				end
				if nearby then break end
			end
			if nearby then break end
		end
	end
	local needTable = not nearby and Craft.count("crafting_table") == 0
	local need = (needSticks and 2 or 0) + (needTable and 4 or 0)
	local planks = 0
	forEachStack(function(_, id, s)
		if id and id:find("_planks$") then planks += s.count end
	end, Craft.first, Craft.last)
	if planks < need then return nil, ("Доски %d/%d для палок и верстака"):format(planks, need) end
	for i = 0, 4 do
		if InventoryClient.slots[i] then return nil, "Освободи сетку крафта 2×2" end
	end
	return {needSticks = needSticks, needTable = needTable, remote = remote, nearby = nearby}
end

-- RecipeData содержит также stick_from_bamboo_item. План расходует только доски.
function Craft.recipe(result, cont)
	local side = cont and 3 or 2
	for _, r in Recipes.listAll() do
		if r[1] == result and r[2] == "s" and normId(Recipes.resultOf(r)) == result then
			local layout = Recipes.layout(r, side, side)
			if not layout then break end
			local stacks = {}
			local lo,hi = Craft.first,Craft.last
			if cont then lo,hi = Craft.tableFirst,Craft.tableLast end
			for i = lo,hi do
				local s
				if cont then s = cont.model.get(i) else s = InventoryClient.slots[i] end
				if s then table.insert(stacks, s) end
			end
			if Recipes.assign(layout, Recipes.have(stacks), 1) then return r[1] end
			error("Нет подходящих ингредиентов для " .. result, 0)
		end
	end
	error("Не найден рецепт " .. result, 0)
end

function Craft.closeOwn()
	local cont = Craft.owned
	Craft.owned = nil
	if cont and ui and ui.container == cont and ui.screen and ui.screen.model == cont.model then
		ui:closeScreen()
	end
end

local function craftThread(plan)
	local c, world, actor, root, sim = ctl, ctl.world, inter, ui, ctl.sim
	local function check()
		if destroyed or Craft.abort or not State.Craft then error("Отменено", 0) end
		if #Threats.list > 0 then error("Рядом моб", 0) end
		syncWorld()
		if c ~= ctl or c.sim ~= sim or c.world ~= world or actor ~= inter or root ~= ui or c.frozen or InventoryClient.mode == "spectator" then
			error("Состояние игрока изменилось", 0)
		end
	end
	local function step()
		local dt = RunService.Heartbeat:Wait()
		check()
		return dt
	end
	local function waitFor(test, timeout, message)
		local deadline = os.clock() + timeout
		repeat
			check()
			if test() then return end
			step()
		until os.clock() >= deadline
		if not test() then error(message, 0) end
	end
	local function free()
		check()
		if c.uiBlocked or menuIsOpen() or (root and (root.screen or root.container)) or InventoryClient.carried then
			error("Закрой меню и освободи курсор", 0)
		end
	end
	local function equip(name)
		free()
		local slot = equipItem("^" .. name .. "$")
		if not slot then
			local src, dst
			forEachStack(function(i,id)
				if id == name then src = i return true end
			end, Craft.first, Craft.bar-1)
			if not src then error("Нет в инвентаре: " .. name, 0) end
			for i = Craft.bar, Craft.last do
				if not InventoryClient.slots[i] then dst = i break end
			end
			dst = dst or selectedHotbarSlot()
			if not dst or dst < Craft.bar or dst > Craft.last then error("Нет слота хотбара",0) end
			-- SWAP меняет предметы местами и не выбрасывает содержимое занятого слота.
			InventoryClient:click(src, dst-Craft.bar, InventoryClient.ClickType.SWAP)
			step()
			waitFor(function() return normId((InventoryClient.slots[dst] or {}).id) == name end,
				3, "Не удалось перенести в хотбар: " .. name)
			free()
			selectSlotIndex(dst)
			slot = dst
		end
		step()
		free()
		if selectedHotbarSlot() ~= slot or normId((InventoryClient.slots[slot] or {}).id) ~= name then
			error("Не выбран предмет " .. name,0)
		end
	end
	local function doCraft(result, cont)
		local function valid()
			check()
			if not cont then return free() end
			if root.container ~= cont or not root.screen or root.screen.model ~= cont.model or cont.carried or cont.model.carried() then
				error("Верстак закрыт или курсор занят", 0)
			end
		end
		valid()
		local rid = Craft.recipe(result, cont)
		local before = Craft.count(result, cont)
		valid()
		plan.remote:FireServer(cont and cont.id or Craft.inventoryId, rid, false)
		waitFor(function()
			valid()
			local s
			if cont then s = cont.model.get(Craft.result) else s = InventoryClient.slots[Craft.result] end
			return s and normId(s.id) == result and s.count > 0
		end, 4, "Нет результата в слоте 0: " .. result)
		valid()
		local quick = InventoryClient.ClickType.QUICK_MOVE
		if cont then cont.model.click(Craft.result, 0, quick)
		else InventoryClient:click(Craft.result, 0, quick) end
		step()
		waitFor(function()
			valid()
			return Craft.count(result, cont) > before or Craft.count(result) > before
		end, 4, "Предмет не получен: " .. result .. ". Проверь место")
	end
	-- Interaction.pick использует Controller.look, где TouchHud.aim имеет приоритет
	-- над углами камеры. Проверяем реальный луч перед единственным нажатием.
	local function useAt(px,py,pz, accept)
		local deadline = os.clock()+1.2
		repeat
			local dt = step()
			free()
			if actor.enabled == false then return false,"ввод заблокирован" end
			if aimAt(c,px,py,pz,dt) then
				local ex,ey,ez = c:eyePos()
				local v = Vector3.new(px-ex,py-ey,pz-ez)
				if v.Magnitude < 0.001 then return false,"цель слишком близко" end
				local old = c.aim
				local function click()
					local u=v.Unit
					if Gaze.risky(u.X,u.Y,u.Z) then return false,"в направлении взгляда эндермен" end
					c.aim = u
					local hit = actor:pick()
					if not hit or not accept(hit) then return false,"цель перекрыта" end
					if Entities and Entities.targeted and Entities.targeted() then return false,"мешает сущность" end
					free()
					actor:placeTarget()
					return true
				end
				local ok, used, reason = pcall(click)
				c.aim = old
				Gaze.avoid(c)
				if not ok then error(used,0) end
				return used,reason
			end
		until os.clock() >= deadline
		return false,"не удалось навестись"
	end

	releaseKeys()
	Nav.clear()
	digReset()
	free()
	if plan.movePick then
		local id = normId((InventoryClient.slots[plan.movePick] or {}).id)
		if toolTier(id,"pickaxe") < CONFIG.NeedPickTier then error("Кирка перемещена",0) end
		equip(id)
		return "Кирка перенесена в хотбар"
	end
	if plan.needSticks then
		Craft.status("Делаю палки")
		doCraft("stick")
	end
	if plan.needTable then
		Craft.status("Делаю верстак")
		doCraft("crafting_table")
	end
	local x,y,z
	local function tableHere()
		return world_isLoaded(world,x,z) and world:getBlock(x,y,z) == TableId
	end
	if plan.nearby then
		x,y,z = table.unpack(plan.nearby)
	else
		Craft.status("Ищу место для верстака")
		equip("crafting_table")
		if not BlockRaycast or not BlockRules then error("Нужны BlockRaycast и BlockRules",0) end
		local cx,cy,cz = curCell(c)
		local function suitable(tx,ty,tz)
			-- Границы игрока из Interaction.predictPlace. Верстаку достаточно одной клетки.
			return clsLive(world,tx,ty,tz)==F_AIR and solidFloor(clsLive(world,tx,ty-1,tz))
				and not dangerNearLive(world,tx,ty,tz)
				and (tx>=sim.x+0.3 or tx+1<=sim.x-0.3 or tz>=sim.z+0.3 or tz+1<=sim.z-0.3)
		end
		local function placesAt(t,tx,ty,tz)
			if not t or not suitable(tx,ty,tz) then return false end
			local hit = table.clone(t)
			hit.ex,hit.ey,hit.ez = c:eyePos()
			hit.yaw,hit.pitch,hit.sneaking = c.yaw,c.pitch,sim.crouching==true
			local a,b,d,id = BlockRules.placement(world,"crafting_table",hit)
			return a==tx and b==ty and d==tz and id==TableId
		end
		local candidates, checked = {},0
		local ex,ey,ez = c:eyePos()
		local reach = actor:reach()
		for dx=-2,2 do
			for dz=-2,2 do
				for _,dy in {0,-1,1} do
					local tx,ty,tz = cx+dx,cy+dy,cz+dz
					if suitable(tx,ty,tz) then
						table.insert(candidates,{tx,ty,tz,(tx+.5-ex)^2+(tz+.5-ez)^2+3*math.abs(dy)})
					end
				end
			end
		end
		table.sort(candidates,function(a,b) return a[4]<b[4] end)
		local why = "нет видимой опоры"
		for _,pos in candidates do
			local tx,ty,tz = pos[1],pos[2],pos[3]
			-- Верх пола, затем обращённые к клетке грани стен и потолка.
			for _,d in {{0,-1,0},{1,0,0},{-1,0,0},{0,0,1},{0,0,-1},{0,1,0}} do
				local ax,ay,az = tx+d[1],ty+d[2],tz+d[3]
				local cl = clsLive(world,ax,ay,az)
				if not solidFloor(cl) or band(cl,F_AVOID)~=0 or world:getBlock(ax,ay,az)==TableId then continue end
				local px,py,pz = tx+.5+d[1]*.51,ty+.5+d[2]*.51,tz+.5+d[3]*.51
				ex,ey,ez = c:eyePos()
				local v = Vector3.new(px-ex,py-ey,pz-ez)
				if v.Magnitude < .01 or v.Magnitude > reach+.02 then continue end
				local u = v.Unit
				local t = BlockRaycast.cast(world,ex,ey,ez,u.X,u.Y,u.Z,reach,nil,false)
				checked += 1
				if not t or t.x~=ax or t.y~=ay or t.z~=az or not placesAt(t,tx,ty,tz) then continue end
				local ok, reason = useAt(px,py,pz,function(hit)
					return normId((InventoryClient:getSelectedStack() or {}).id)=="crafting_table"
						and hit.x==ax and hit.y==ay and hit.z==az and placesAt(hit,tx,ty,tz)
				end)
				if ok then x,y,z=tx,ty,tz break end
				why = reason
			end
			if x then break end
			if checked>0 then step() end
		end
		if not x then
			if #candidates==0 then error("Нет свободной клетки с полом в радиусе 2 блоков",0) end
			error(("Верстак: %s (%d мест, %d лучей)"):format(why,#candidates,checked),0)
		end
		waitFor(tableHere,4,"Не появилась модель верстака")
		step()
	end
	Craft.status("Открываю верстак")
	if not tableHere() then error("Верстак исчез после установки",0) end
	if sim.crouching then error("Отпусти приседание для открытия верстака",0) end
	local opened, reason
	local aimX,aimY,aimZ
	local ox,_,oz=c:eyePos()
	local fx,fz=math.clamp(ox-x,.025,.975),math.clamp(oz-z,.025,.975)
	for _,p in {{.5,.5,.5},{fx,.5,fz},{fx,.15,fz},{fx,.85,fz},{.5,.98,.5}} do
		aimX,aimY,aimZ=x+p[1],y+p[2],z+p[3]
		opened,reason = useAt(aimX,aimY,aimZ,function(t)
			return tableHere() and t.x==x and t.y==y and t.z==z and not sim.crouching
		end)
		if opened then break end
	end
	if not opened then error("Верстак: "..reason,0) end
	waitFor(function()
		local cont = root.container
		if not cont or not root.screen then return false end
		if not cont.model or not cont.model.info or cont.model.info.type ~= "crafting"
			or type(cont.id) ~= "number" or cont.model.info.id ~= cont.id or root.screen.model ~= cont.model then
			error("Открыто другое меню",0)
		end
		Craft.owned = cont
		return true
	end, 4, "Нет окна верстака")
	Craft.status("Делаю железную кирку")
	doCraft("iron_pickaxe", Craft.owned)
	Craft.closeOwn()
	waitFor(function() return not root.screen and not root.container and not menuIsOpen() end, 3, "Закрой верстак")
	waitFor(function() return Craft.count("iron_pickaxe") > 0 end, 4, "Жду синхронизацию кирки")
	equip("iron_pickaxe")
	if plan.nearby then return "Кирка готова, соседний верстак оставлен" end
	Craft.status("Убираю поставленный верстак")
	local deadline = os.clock()+15
	equipTool("axe")
	while tableHere() and os.clock() < deadline do
		local dt = step()
		free()
		if not tableHere() or dangerNearLive(world,x,y,z) then break end
		local aimed=aimAt(c,aimX,aimY,aimZ,dt)
		local t = aimed and actor:pick()
		local match = t and t.x==x and t.y==y and t.z==z
		setAttack(match and not (Entities and Entities.targeted and Entities.targeted()) or false)
	end
	setAttack(false)
	equipTool("pickaxe")
	if tableHere() then return "Кирка готова, верстак остался рядом" end
	-- Не идти сквозь бывшую клетку верстака или за край пола.
	local limit = os.clock()+1.2
	while os.clock()<limit and Craft.count("crafting_table")==0 do
		local dt = step()
		free()
		local dx,dz = c.sim.x-x-0.5,c.sim.z-z-0.5
		local cx,cy,cz=curCell(c)
		if math.abs(cx-x)+math.abs(cz-z)>1 or cy~=y then break end
		if dx*dx+dz*dz < 0.16 or not isPassable(clsLive(world,x,y,z))
			or not isPassable(clsLive(world,x,y+1,z)) or not solidFloor(clsLive(world,x,y-1,z))
			or dangerNearLive(world,x,y,z) then break end
		walkToward(c,dt,x+0.5,z+0.5,false,false)
	end
	releaseMove()
	return Craft.count("crafting_table") > 0 and "Кирка готова, верстак подобран" or "Кирка готова, проверь подбор верстака"
end

local function craftCheck(now)
	if Craft.running or not State.Craft or now < Craft.cooldownUntil or now-Craft.lastCheck < 1 then return end
	Craft.lastCheck = now
	if Seller.phase ~= "idle" or menuIsOpen() or (ui and (ui.screen or ui.container)) or ctl.frozen or ctl.uiBlocked then
		return Craft.status("Жду закрытия меню или окончания паузы")
	end
	if #Threats.list > 0 or now-Threats.lastSeen < CONFIG.FleeResumeSec then return Craft.status("Жду, пока уйдут мобы") end
	local plan, reason = craftDecision()
	if not plan then
		if reason ~= "Кирка уже в хотбаре" or not Craft.success or Craft.note ~= Craft.doneMessage then
			Craft.status(reason)
		end
		return
	end
	Craft.running, Craft.abort, Craft.success = true, false, false
	task.spawn(function()
		local ok, msg = pcall(craftThread,plan)
		pcall(Craft.closeOwn)
		if destroyed then return end
		releaseKeys()
		Craft.running = false
		if not State.Craft or Craft.abort then return end
		Craft.success = ok
		Craft.doneMessage = ok and tostring(msg) or nil
		Craft.status(tostring(msg))
		if not ok then Craft.cooldownUntil = os.clock()+8 end
	end)
end

---------------------------------------------------------------------------
-- Задачи: майн, хорус, бегство
---------------------------------------------------------------------------
local lastStatusText = ""
local function statusOnce(text)
	if text ~= lastStatusText then
		lastStatusText = text
		setStatus(text)
	end
end

local Miner = { target = nil, phase = "go", blacklist = {}, goal = nil, got = 0 }
local Explore = { stage = 0, heading = 1, side = 1, goal = nil, until_ = 0 }
local HEADINGS = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }

local function listed(map, o, now)
	local b = map[key3(o.x, o.y, o.z)]
	return b ~= nil and b > now
end

-- цель считается достигнутой, когда мы стоим рядом с блоком так, что он на уровне ног, головы или под нами
local function adjacentGoalTest(ox, oy, oz)
	return function(x, y, z)
		local dx, dz = math.abs(x - ox), math.abs(z - oz)
		if dx + dz == 1 and (oy == y or oy == y + 1) then
			return true
		end
		return dx == 0 and dz == 0 and oy == y - 1
	end
end

local function reachGoal(gx, gy, gz, dist, label)
	return {
		test = function(x, y, z)
			return math.abs(x - gx) <= dist and math.abs(z - gz) <= dist and math.abs(y - gy) <= 1
		end,
		hx = gx, hy = gy, hz = gz, maxNodes = 2500, tool = "pickaxe", label = label,
	}
end

local function nextExploreGoal(c, level)
	local px, py, pz = curCell(c)
	level=level or CONFIG.MineY
	if py > level + 3 or (inNether() and py < level-3) then
		return reachGoal(px, level, pz, 1, "уровень " .. level)
	end
	Explore.stage += 1
	local h = HEADINGS[Explore.heading]
	local gx, gz
	if Explore.stage % 2 == 1 then
		gx, gz = px + h[1] * CONFIG.StripLength, pz + h[2] * CONFIG.StripLength
	else
		-- шаг в сторону на StripSpacing и разворот
		local side = HEADINGS[(Explore.heading % 4) + 1]
		gx, gz = px + side[1] * CONFIG.StripSpacing * Explore.side, pz + side[2] * CONFIG.StripSpacing * Explore.side
		Explore.heading = ((Explore.heading + 1) % 4) + 1
	end
	return reachGoal(gx, py, gz, 1, "полоса")
end

local function dropTarget(blacklistSecs)
	if Miner.target and blacklistSecs then
		Miner.blacklist[key3(Miner.target.x, Miner.target.y, Miner.target.z)] = os.clock() + blacklistSecs
	end
	Miner.target, Miner.goal, Miner.phase, Miner.pickupAt = nil, nil, "go", nil
	digReset()
	setAttack(false)
	Nav.clear()
end

local function stillBlock(c, o, set)
	return world_isLoaded(c.world, o.x, o.z) and set[c.world:getBlock(o.x, o.y, o.z)] ~= nil
end

-- SurvivalClient._onItems уже переводит серверный X через Dims.toLocalX.
-- Фрукты и прочий лут лежат в Interaction.survival.items, отдельно от мобов.
local Chorus = {phase="idle",nextRtp=0,empty=0}
function Chorus.reset()
	Chorus.loot,Chorus.empty,Chorus.phase,Chorus.lastScan = nil,0,"idle",nil
end

function Chorus.begin(o,now)
	dropTarget(nil)
	releaseKeys()
	Chorus.empty = 0
	Chorus.loot = {x=o.x+.5,z=o.z+.5,started=now,last=now,skip={},nextCheck=now}
	Scanner.lastStart = -math.huge
	statusOnce("Хорус сломан, жду выпадения предметов")
end

function Chorus.item(c,l,e,netId)
	if type(e)~="table" or e.removed or e.netId~=netId or type(e.stack)~="table"
		or type(e.stack.id)~="string" or type(e.stack.count)~="number" or not (e.stack.count>0)
		or e.pickupDelay==32767 or l.skip[e] then return end
	local x,y,z=e.x,e.y,e.z
	if type(x)~="number" or type(y)~="number" or type(z)~="number"
		or not (y>=0 and y<256 and (x-l.x)^2+(z-l.z)^2<=CONFIG.LootRadius^2) then return end
	local bx,by,bz=floor(x),floor(y+.001),floor(z)
	if not world_isLoaded(c.world,bx,bz) then return end
	if not solidFloor(clsLive(c.world,bx,by-1,bz)) or (e.pickupDelay or 0)>0 then
		-- Предмет ещё падает либо задержан. Маршрут над бездной не строим.
		return nil,true
	end
	if dangerNearLive(c.world,bx,by,bz) or not isPassable(clsLive(c.world,bx,by,bz))
		or not isPassable(clsLive(c.world,bx,by+1,bz)) then return end
	return {id=netId,entity=e,x=bx,y=by,z=bz,d=(x-c.sim.x)^2+(y-c.sim.y)^2+(z-c.sim.z)^2}
end

function Chorus.collect(c,dt,now)
	local l=Chorus.loot
	local items=inter and inter.survival and inter.survival.items
	if type(items)~="table" then
		releaseKeys()
		if now-l.started>8 then
			Chorus.reset()
			State.Chorus=false
			refreshUi()
			setStatus("Хорус остановлен: нет survival.items")
			return
		end
		statusOnce("Хорус: жду список выпавших предметов")
		return
	end
	local function resetGoal()
		l.goal,l.target,l.arrived=nil,nil,nil
		Nav.clear()
		releaseMove()
	end
	local t=l.target
	if t and Nav.goal~=l.goal then l.since,l.arrived=now,nil end
	if t then
		local item=items[t.id]
		local fresh=Chorus.item(c,l,item,t.id)
		if not fresh or item~=t.entity or fresh.x~=t.x or fresh.z~=t.z or fresh.y~=t.y then
			resetGoal()
			l.last=now
		elseif now-l.since>CONFIG.LootStep or (l.arrived and now-l.arrived>1.5) then
			l.skip[item]=true
			resetGoal()
		end
	end
	if not l.target then
		if now<l.nextCheck then return end
		l.nextCheck=now+.12
		local best,pending
		for id,e in items do
			local p,wait=Chorus.item(c,l,e,id)
			if p and (not best or p.d<best.d) then best=p end
			if wait then pending=true end
		end
		if not best then
			if now-l.started<2 or now-l.last<1.1 or (pending and now-l.started<5) then return end
			Chorus.loot=nil
			Chorus.lastScan=Scanner.serial
			Scanner.lastStart=-math.huge
			statusOnce("Подбор завершён, проверяю хорус")
			return
		end
		l.target,l.since,l.last=best,now,now
		l.goal={hx=best.x,hy=best.y,hz=best.z,walkOnly=true,maxNodes=1800,label="подбор",
			test=function(x,y,z) return x==best.x and y==best.y and z==best.z end}
		statusOnce(("Подбор: %s (%d, %d, %d)"):format(best.entity.stack.id,best.x,best.y,best.z))
	end
	if Nav.goal~=l.goal then
		l.since,l.arrived=now,nil
		Nav.setGoal(l.goal)
	end
	local r=navTick(c,dt,now)
	if r=="failed" then
		l.skip[l.target.entity]=true
		resetGoal()
	elseif r=="arrived" then
		l.arrived=l.arrived or now
		releaseMove()
	end
end

-- Сервер заполняет rows динамически. DonutMenu.update и .click используют
-- row[1] как слот, row[2] как стек, row[3] как подпись. Позиция End неизвестна.
function Chorus.endSlot(p)
	if type(p)~="table" or p.selling or p.dialog or p.token==nil or type(p.rows)~="table" then return end
	local title=(tostring(p.menu or "").." "..tostring(p.title or "")):lower()
	local rtp=title:find("rtp",1,true) or title:find("random teleport",1,true)
	local choice
	for _,row in p.rows do
		if type(row)~="table" then continue end
		local slot,s=row[1],row[2]
		if type(slot)~="number" or slot%1~=0 or slot<0 or slot>=(p.size==27 and 27 or 54) then continue end
		local id=type(s)=="table" and normId(s.id or s[1])
		local label=type(row[3])=="string" and row[3]:gsub("§.",""):lower():match("^[^\n]*") or ""
		local named=label:find("%f[%a]end%f[%A]") or label:find("Энд",1,true) or label:find("энд",1,true)
		if (rtp and (id=="end_stone" or named)) or (named and id=="end_stone") then
			if choice~=nil then return nil end
			choice=slot
		end
	end
	return choice
end

function Chorus.rtp(c,now)
	if not State.Chorus or not inEnd() then Chorus.reset() return end
	if Chorus.phase=="idle" then
		if now<Chorus.nextRtp then
			statusOnce(("Жду /rtp ещё %d с"):format(math.ceil(Chorus.nextRtp-now)))
			return
		end
		if not uiValid(ui) or not ChatRemote or not EventRemote then
			statusOnce("Для /rtp нужны UIRoot и SmpRemotes")
			return
		end
		if c.frozen or c.uiBlocked or ui.screen or menuIsOpen() or Seller.phase~="idle" or Craft.running then return end
		if sellCheck(now) then return end
		releaseKeys()
		Nav.clear()
		Chorus.phase,Chorus.deadline,Chorus.nextRtp="menu",now+8,now+CONFIG.RtpCooldown
		Chorus.ox,Chorus.oz=c.sim.x,c.sim.z
		statusOnce("Хоруса нет, открываю /rtp")
		ChatRemote:FireServer(CONFIG.RtpCommand)
	elseif Chorus.phase=="menu" then
		local screen=ui and ui.screen
		if screen and screen.donut and screen.packet then
			local p=screen.packet
			local slot=Chorus.endSlot(p)
			if slot~=nil and now<Chorus.deadline and ui.screen==screen then
				Chorus.phase,Chorus.deadline="moving",now+18
				EventRemote:FireServer("donutClick",p.token,slot,{})
				statusOnce("Выбран Энд, жду перемещения")
				return
			end
			Chorus.phase="idle"
			Chorus.empty=0
			setStatus("Не распознал Энд в меню. Выбери его вручную")
			return
		end
		if now>=Chorus.deadline then
			Chorus.phase="idle"
			Chorus.empty=0
			setStatus("Меню /rtp не появилось")
		end
	elseif Chorus.phase=="moving" then
		local moved=(c.sim.x-Chorus.ox)^2+(c.sim.z-Chorus.oz)^2>4
		if moved or now>=Chorus.deadline then
			Chorus.reset()
			Scanner.running,Scanner.ready,Scanner.found,Scanner.lastStart=nil,false,{},-math.huge
			Miner.blacklist={}
			dropTarget(nil)
			setStatus(moved and "Перемещение обнаружено, сканирую" or "Перемещение не подтверждено")
		end
	end
end


local function targetSet(kind)
	return kind=="chorus" and ChorusSet or (kind=="debris" and DebrisSet or OreSet)
end
local function pickTarget(c, now, kind)
	for _, o in Scanner.found do
		if o.k == kind and not listed(Miner.blacklist, o, now) and stillBlock(c,o,targetSet(kind)) then
			if kind == "chorus" and EndStoneId and c.world:getBlock(o.x, o.y - 1, o.z) ~= EndStoneId and ChorusPlantId then
				-- предпочитаем основание растения: оно стоит на эндстоуне; остальные берём, если оснований нет
				continue
			end
			return o
		end
	end
	if kind == "chorus" then
		for _, o in Scanner.found do
			if o.k == "chorus" and not listed(Miner.blacklist, o, now) and stillBlock(c,o,targetSet(kind)) then
				return o
			end
		end
	end
	return nil
end

-- общая логика "дойти до блока, сломать, подобрать": kind = "ore" | "chorus"
local function harvestTick(c, dt, now, kind, tool)
	local set = targetSet(kind)
	if Miner.target and Miner.target.k~=kind then dropTarget(nil) end
	local function beginPickup(t)
		Miner.phase, Miner.pickupAt = "pickup", nil
		digReset()
		setAttack(false)
		Nav.setGoal({
			test=function(x,y,z) return x==t.x and y==t.y and z==t.z end,
			hx=t.x,hy=t.y,hz=t.z,maxNodes=800,tool=tool,label="подбор",
		})
	end
	if Miner.target and not stillBlock(c, Miner.target, set) and Miner.phase ~= "pickup" then
		if kind=="chorus" and Miner.phase=="break" and world_isLoaded(c.world,Miner.target.x,Miner.target.z) then
			Chorus.begin(Miner.target,now)
			return true
		end
		if kind=="debris" and Miner.phase=="break" and world_isLoaded(c.world,Miner.target.x,Miner.target.z) then
			beginPickup(Miner.target)
			return true
		end
		dropTarget(nil) -- блок уже сломан или исчез
	end
	if not Miner.target then
		local o = pickTarget(c, now, kind)
		if not o then
			return false
		end
		Miner.target, Miner.phase = o, "go"
		Miner.goal = adjacentGoalTest(o.x, o.y, o.z)
		Nav.setGoal({
			test = Miner.goal, hx = o.x, hy = o.y, hz = o.z, tool = tool, label = kind, walkOnly = kind=="chorus",
		})
		statusOnce(("цель: %s (%d, %d, %d)"):format(kind == "ore" and "алмазная руда" or (kind=="debris" and "древние обломки" or "хорус"), o.x, o.y, o.z))
	end
	local t = Miner.target
	if Miner.phase == "go" then
		if Nav.goal == nil then
			Nav.setGoal({ test = Miner.goal, hx = t.x, hy = t.y, hz = t.z, tool = tool, label = kind, walkOnly = kind=="chorus" })
		end
		local r = navTick(c, dt, now)
		if r == "arrived" then
			Miner.phase = "break"
			digReset()
		elseif r == "failed" then
			statusOnce("нет безопасного пути к цели, беру другую")
			dropTarget(120)
		end
		return true
	elseif Miner.phase == "break" then
		Dig.tool = tool
		local r = digCell(c, dt, t.x, t.y, t.z)
		if r == "done" then
			Miner.got += 1
			if kind=="chorus" then Chorus.begin(t,now) return true end
			beginPickup(t)
		elseif r == "unsafe" or r == "stalled" then
			statusOnce("не могу сломать блок (" .. r .. "), беру другую цель")
			dropTarget(180)
		end
		return true
	else
		-- pickup: заходим в клетку, чтобы подобрать выпавшее
		local r = navTick(c, dt, now)
		if r=="arrived" and kind=="debris" then
			Miner.pickupAt=Miner.pickupAt or now
			releaseKeys()
			if now-Miner.pickupAt<1.2 then return true end
		end
		if r == "arrived" or r == "failed" or r == "idle" then
			dropTarget(nil)
			Miner.blacklist[key3(t.x, t.y, t.z)] = now + 30
		end
		return true
	end
end

local function exploreTick(c, dt, now, level)
	if not Explore.goal or Nav.goal ~= Explore.goal then
		Explore.goal = nextExploreGoal(c,level)
		Nav.setGoal(Explore.goal)
		statusOnce("поиск руды: " .. (Explore.goal.label or ""))
	end
	local r = navTick(c, dt, now)
	if r == "arrived" or r == "failed" then
		Explore.goal = nil
		Nav.clear()
		if r == "failed" then
			Explore.heading = (Explore.heading % 4) + 1
			Explore.side = -Explore.side
		end
	end
end

local function minerTick(c, dt, now)
	local tier = pickTierOwned()
	if tier < CONFIG.NeedPickTier then
		if Miner.target then
			dropTarget(nil)
		end
		if tier == 0 then
			releaseKeys()
			statusOnce("нет кирки: жду крафт/подбор" .. (State.Craft and "" or " (включи авто-крафт)"))
			return
		end
		statusOnce("кирка слабее нужной (тир " .. tier .. " < " .. CONFIG.NeedPickTier .. "): только поиск")
		exploreTick(c, dt, now)
		return
	end
	if not bestTool("pickaxe") then
		releaseKeys()
		statusOnce("кирка есть, но не в хотбаре: переложи её в слоты 1-9")
		return
	end
	if harvestTick(c, dt, now, "ore", "pickaxe") then
		Explore.goal = nil
		return
	end
	exploreTick(c, dt, now)
end

local function netheriteTick(c,dt,now)
	if not inNether() then
		if Miner.target and Miner.target.k=="debris" then dropTarget(nil) end
		releaseKeys()
		statusOnce("Авто-незерит: нужно быть в Незере")
		return
	end
	local _,tier=bestTool("pickaxe")
	if tier<CONFIG.Netherite.tier then
		dropTarget(nil)
		Explore.goal=nil
		releaseKeys()
		local owned=pickTierOwned()
		statusOnce(owned>=CONFIG.Netherite.tier and "Авто-незерит: перенеси алмазную/незеритовую кирку в хотбар" or "Авто-незерит: нужна алмазная или незеритовая кирка")
		return
	end
	if harvestTick(c,dt,now,"debris","pickaxe") then
		Explore.goal=nil
	else
		exploreTick(c,dt,now,CONFIG.Netherite.mineY)
	end
end

local function chorusTick(c,dt,now)
	if not inEnd() then
		if (Miner.target and Miner.target.k=="chorus") or Chorus.loot then dropTarget(nil) releaseKeys() end
		Chorus.reset()
		statusOnce("Хорус: нужно быть в Энде")
		return false
	end
	if Miner.target and Miner.target.k~="chorus" then dropTarget(nil) end
	if Chorus.loot then Chorus.collect(c,dt,now) return true end
	if harvestTick(c,dt,now,"chorus","axe") then
		Chorus.empty=0
		return true
	end
	releaseKeys()
	if Scanner.serial~=Chorus.lastScan then
		Chorus.lastScan=Scanner.serial
		local found=false
		for _,o in Scanner.found do
			if o.k=="chorus" and stillBlock(c,o,ChorusSet) then found=true break end
		end
		if found or not world_isLoaded(c.world,floor(c.sim.x),floor(c.sim.z)) then
			Chorus.empty=0
		else
			Chorus.empty+=1
		end
	end
	if Chorus.empty>=3 then Chorus.rtp(c,now)
	else statusOnce("Проверяю, остался ли хорус поблизости") end
	return true
end

local Brain = { fleeing = false, fleeGoalAt = 0 }

local function fleeTick(c, dt, now)
	if not Brain.fleeing or now - Brain.fleeGoalAt > 1.5 then
		Brain.fleeing = true
		Brain.fleeGoalAt = now
		local snap = {}
		for _, t in Threats.list do
			snap[#snap + 1] = t
		end
		local function md(x, y, z)
			local m = 1e9
			for _, t in snap do
				local dx, dy, dz = x + 0.5 - t.x, y - t.y, z + 0.5 - t.z
				local d = math.sqrt(dx * dx + dy * dy + dz * dz)
				if d < m then
					m = d
				end
			end
			return m
		end
		Miner.target, Miner.goal, Miner.phase = nil, nil, "go"
		Explore.goal = nil
		digReset()
		Nav.setGoal({
			test = function(x, y, z)
				return md(x, y, z) >= CONFIG.FleeSafeDist
			end,
			score = md, sprint = true, maxNodes = 2500, tool = "pickaxe", label = "бегство",
		})
		local t0 = snap[1]
		statusOnce(("мобы рядом (%s, %.0f бл.): ухожу по безопасному маршруту"):format(t0 and t0.name or "?", t0 and t0.d or 0))
	end
	local r = navTick(c, dt, now)
	if r == "arrived" or r == "failed" then
		releaseMove()
		setAttack(false)
	end
end

---------------------------------------------------------------------------
-- Переключатели
---------------------------------------------------------------------------
-- Dump_121052588875852: SurvivalClient._applyMode задаёт mayfly.
-- Controller._tick передаёт ввод в preTick. PlayerPhysics.tick распознаёт двойной прыжок.
-- Interaction ограничивает flyingSpeed значением 0.2. Множители от базовых 0.05.
local Flight = { speeds = {0.5, 1, 1.5, 2, 3, 4}, index = 2, sim = nil }
-- Ext.PlayerMovement.feed определяет hasGlider по надетому снаряжению.
-- TouchContext.look и PlayerPhysics.tick: прыжок при падении раскрывает элитры.
-- Ускорение запрашиваем обычным нажатием «Использовать» с ракетой в руке.
function Flight.showAction()
	if Flight.button then
		Flight.button.Text=Flight.wings and "Ракета ↑ (−1)" or ("Скорость ×%g"):format(Flight.speeds[Flight.index])
	end
end

function Flight.boost()
	local c=ctl
	if not State.Fly or not Flight.wings or not c or c.sim~=Flight.sim then return end
	local sim=c.sim
	if not sim.gliding then return setStatus("Дождись раскрытия элитр") end
	if c.uiBlocked or c.frozen or c.vehicle or c.sleepYaw or menuIsOpen() or (ui and ui.screen)
		or UserInputService:GetFocusedTextBox() or not interValid(inter) or inter.enabled==false
		or inter.rightHeld or inter.leftHeld or LP:GetAttribute("MC_Dead")==true then
		return setStatus("Заверши текущее действие перед запуском ракеты")
	end
	if (sim.rockets and #sim.rockets>0) or os.clock()<Flight.nextBoost then
		return setStatus("Предыдущий разгон ещё действует")
	end
	local rocket=InventoryClient:getSelectedStack()
	if not rocket or normId(rocket.id)~="firework_rocket" or not (type(rocket.count)=="number" and rocket.count>0) then
		return setStatus("Выбери ракету в хотбаре и нажми «Ракета ↑»")
	end
	if type(InputBus.tap)~="function" then return setStatus("Не найден InputBus.tap") end
	Gaze.sample(c)
	local pitch=math.min(c.pitch,-45)
	if Gaze.blocked(c.yaw,pitch) then return setStatus("Эндермен на линии взгляда. Повернись в сторону") end
	local oldPitch=c.pitch
	c.pitch=pitch
	if c.aim or inter:pick() or (Entities and Entities.targeted and Entities.targeted()) then
		c.pitch=oldPitch
		Gaze.avoid(c)
		return setStatus("Освободи прицел и направь его в небо")
	end
	if not sim.gliding or c~=ctl or c.sim~=sim or InventoryClient:getSelectedStack()~=rocket then
		c.pitch=oldPitch
		return
	end
	Flight.nextBoost=os.clock()+1.2
	InputBus.tap("key.use")
	setStatus("Нажато использование ракеты. Направляй полёт камерой")
end

function Flight.wingInput(c,input)
	local sim=c.sim
	if c.frozen or c.uiBlocked or c.vehicle or c.sleepYaw or menuIsOpen() or not sim.hasGlider
		or UserInputService:GetFocusedTextBox() or os.clock()>=Flight.deadline then return end
	if sim.gliding then Flight.airborne=true return end
	if Flight.airborne or Flight.opened then return end
	if not Flight.released then
		Flight.released=true
		input.jump=false
	elseif sim.onGround and not Flight.jumped then
		Flight.jumped=true
		input.jump=true
	elseif not sim.onGround and (sim.vy or 0)<-0.1 and not sim.keys.jump
		and sim:_canGlide() and not sim:onClimbable() and not sim:isInLiquid() then
		input.jump=true
		Flight.opened=true
	else
		input.jump=false
	end
end

function Flight.speed()
	return 0.05 * Flight.speeds[Flight.index]
end
function Flight.cycle()
	if Flight.wings then return Flight.boost() end
	Flight.index = Flight.index % #Flight.speeds + 1
	Flight.showAction()
	if State.Fly and Flight.sim and not Flight.localMode and Flight.sim.mayfly then Flight.sim.flyingSpeed = Flight.speed() end
end
function Flight.reset()
	local sim = Flight.sim
	if Flight.wings then
		-- Дальше элитрами управляет игра. Не сбрасываем полёт или скорость в воздухе.
		Flight.wings=false
		Flight.showAction()
	elseif sim and Flight.localMode then
		if Flight.applied then sim.vx,sim.vy,sim.vz=0,0,0 end
	elseif sim then
		sim.flyingSpeed = Flight.oldSpeed
		if not Flight.wasFlying and not sim.noPhysics then sim.flying = false end
	end
	Flight.sim, Flight.stage, Flight.localMode, Flight.applied = nil, nil, nil, nil
	State.Fly = false
end
function Flight.start(c)
	local sim = c.sim
	if State.Fly then return true end
	if Chorus.phase~="idle" or Seller.phase~="idle" then return false,"Дождись завершения /rtp или /sell" end
	if c.frozen or c.uiBlocked or c.vehicle or c.sleepYaw or sim.swimming or Craft.running then
		return false, "Для полёта выйди из меню, воды или транспорта и заверши крафт"
	end
	if (sim.mayfly and type(sim.flyingSpeed) ~= "number") or type(ControllerClass.preTick) ~= "table" then
		return false, "Не найдены параметры полёта"
	end
	Flight.sim, Flight.oldSpeed, Flight.wasFlying = sim, sim.flyingSpeed, sim.flying
	Flight.stage, Flight.deadline = 0, os.clock()+1.5
	Flight.wings=CONFIG.UseElytra and sim.mayfly~=true and sim.hasGlider==true
	Flight.localMode = sim.mayfly~=true and not Flight.wings
	if Flight.wings then
		Flight.stage,Flight.released,Flight.jumped,Flight.opened=nil,false,false,false
		Flight.deadline,Flight.nextBoost=os.clock()+3,0
		Flight.airborne=sim.gliding==true
		releaseKeys()
		dropTarget(nil)
		Flight.showAction()
	elseif Flight.localMode then
		Flight.stage=nil
		if State.Chorus or State.Mine or State.Netherite then releaseKeys() dropTarget(nil) end
	else
		sim.flyingSpeed = Flight.speed()
	end
	State.Fly = true
	return true
end
function Flight.input(c,input)
	Gaze.guard(c,input)
	if not State.Fly or c~=ctl or c.sim~=Flight.sim then return end
	if Flight.wings then return Flight.wingInput(c,input) end
	if Flight.localMode then
		-- Controller._sampleInput, PlayerPhysics._inputTick и _travelInAir.
		-- Client.Controller.frame: 0.05 с за тик. Скорость в блоках за тик, +Y вверх.
		if c.frozen or c.vehicle or c.sleepYaw or c.sim.swimming or c.sim.mayfly then return end
		local blocked=c.uiBlocked or menuIsOpen() or UserInputService:GetFocusedTextBox()~=nil
		local f=blocked and 0 or input.forward or 0
		local s=blocked and 0 or input.strafe or 0
		local up=not blocked and input.jump and not c.autoJumped
		local down=not blocked and input.sneak
		local h=(up and 1 or 0)-(down and 1 or 0)
		local yaw=math.rad(c.yaw)
		local sn,cs=math.sin(yaw),math.cos(yaw)
		local pitch=math.rad(c.pitch)
		local cp,sp=math.cos(pitch),math.sin(pitch)
		-- Камера задаёт направление вперёд, прыжок/приседание добавляют вертикаль.
		local vx,vy,vz=-s*cs-f*sn*cp,h-f*sp,f*cs*cp-s*sn
		local speed=CONFIG.FlyBlocksPerSecond*.05*Flight.speeds[Flight.index]/math.max(1,math.sqrt(vx*vx+vy*vy+vz*vz))
		c.sim.vx,c.sim.vy,c.sim.vz=vx*speed,vy*speed,vz*speed
		input.forward,input.strafe,input.jump,input.sneak,input.sprint=0,0,false,false,false
		Flight.applied=true
		return
	end
	if not Flight.stage then return end
	if not c.sim.mayfly or c.sim.flying or c.uiBlocked or c.frozen or c.vehicle or c.sim.swimming then return end
	-- Сначала отпускание. Если игра уже видела первый прыжок, второго достаточно.
	Flight.stage += 1
	if Flight.stage <= 4 then input.jump = Flight.stage % 2 == 0 end
end
function Flight.check(c)
	if not State.Fly then return end
	if not c or Flight.sim ~= c.sim or c.vehicle or c.frozen or c.sleepYaw or c.sim.swimming
		or (Flight.localMode or Flight.wings or false)~=(c.sim.mayfly~=true) then
		Flight.reset()
	elseif Flight.wings then
		if c.sim.gliding and c.sim.hasGlider then
			if not Flight.airborne then setStatus("Элитры раскрыты. Выбери ракету для подъёма") end
			Flight.airborne=true
			return
		end
		if not Flight.airborne and c.sim.hasGlider and os.clock()<Flight.deadline then return end
		local landed=Flight.airborne
		Flight.reset()
		refreshUi()
		return setStatus(landed and "Планирование завершено" or "Элитры не раскрылись. Проверь место для прыжка")
	elseif Flight.localMode then
		return
	elseif c.sim.flying then
		Flight.stage = nil
		return
	elseif Flight.stage and os.clock() < Flight.deadline then
		return
	else
		Flight.reset()
	end
	refreshUi()
	setStatus("Полёт завершён")
end
if type(ControllerClass.preTick) == "table" then
	table.insert(ControllerClass.preTick, Flight.input)
end

local function setFlag(k, on)
	if destroyed then
		return
	end
	if on and (k == "Xray" or k == "Mine" or k == "Chorus" or k == "Craft" or k == "Fly" or k == "Netherite") then
		local c, err = ensureController()
		if not c then
			setStatus("нужно быть в мире" .. (err and (" (" .. err .. ")") or ""))
			return
		end
	end
	if k=="Netherite" and on and debrisCount==0 then
		return setStatus("Обломки не найдены в BlockRegistry")
	end
	if k == "Fly" then
		if on then
			local ok, reason = Flight.start(ctl)
			if not ok then return setStatus(reason) end
		else
			Flight.reset()
		end
	end
	State[k] = on
	if k == "Xray" then
		if on then
			Scanner.lastStart = -1e9
			applyMarkers(Scanner.found)
		else
			clearMarkers()
		end
	elseif k == "Mine" or k == "Chorus" or k == "Netherite" then
		if k=="Netherite" then Scanner.running,Scanner.ready,Scanner.found=nil,false,{} clearMarkers() end
		if k=="Chorus" then
			Chorus.reset()
			Scanner.running,Scanner.ready=nil,false
		end
		Miner.blacklist = {}
		dropTarget(nil)
		Explore.goal = nil
		Nav.blocked = {}
		Scanner.lastStart = -1e9
		if not on then
			releaseKeys()
		end
	elseif k == "Craft" then
		Craft.cooldownUntil = 0
		Craft.lastCheck = -math.huge
		Craft.success = false
		Craft.status(on and "Проверяю инвентарь" or "")
		if not on then
			Craft.abort = true
		end
	elseif k == "Path" then
		if not on then
			clearPath()
		end
	end
	refreshUi()
	if k=="Fly" and on and Flight.wings then
		setStatus("Элитры. Выбери ракету и нажми «Ракета ↑» после раскрытия")
	elseif k=="Fly" and on and Flight.localMode then
		setStatus("Полёт по камере: смотри вверх/вниз и двигайся вперёд. Прыжок/приседание — вертикаль")
	else
		setStatus(k .. (on and ": ВКЛ" or ": ВЫКЛ"))
	end
end

local function stopAll()
	Chorus.reset()
	Flight.reset()
	Craft.status("")
	for k in State do
		State[k] = false
	end
	Craft.abort = true
	clearMarkers()
	dropTarget(nil)
	Brain.fleeing = false
	Seller.phase = "idle"
	releaseKeys()
	clearPath()
	refreshUi()
	setStatus("всё остановлено")
end

---------------------------------------------------------------------------
-- Главный цикл
---------------------------------------------------------------------------
local lastWorld, lastDimension = nil,nil
local lastSellCheck = 0
local lastErrAt = 0
track(RunService.Heartbeat:Connect(function(dt)
	if destroyed then
		return
	end
	local c = ensureController()
	Flight.check(c)
	local dimension=LP:GetAttribute("MC_Dimension")
	updateHeightBounds()
	if lastWorld and (not c or lastWorld ~= c.world or lastDimension~=dimension) then
		Chorus.reset()
		if State.Mine or State.Chorus or State.Netherite or Craft.running then releaseKeys() end
		Craft.abort = true
		dropTarget(nil)
		digReset()
		clearMarkers()
		Scanner.running, Scanner.ready, Scanner.found, Scanner.lastStart = nil, false, {}, -math.huge
		if State.Craft then Craft.status("Мир сменился, жду инвентарь") end
	end
	lastWorld,lastDimension = c and c.world,dimension
	if not c then
		if Render.route then clearPath() end
		return
	end
	local now = os.clock()
	local world = c.world
	Gaze.guard(c)
	updateThreats(c, now)

	-- сканер (X-ray, майн, хорус)
	if State.Xray or State.Mine or State.Chorus or (State.Netherite and inNether()) then
		if Scanner.running == nil and now - Scanner.lastStart >= CONFIG.ScanInterval then
			Scanner.lastStart = now
			local ex, ey, ez = c:eyePos()
			Scanner.running = newScan(world, ex, ey, ez, State.Xray or State.Mine, State.Chorus and inEnd(), State.Netherite and inNether())
		end
		if Scanner.running then
			local t0 = os.clock()
			repeat
				local ok, done, found = pcall(Scanner.running)
				if not ok then
					say("ошибка сканера:", tostring(done))
					Scanner.running = nil
					break
				end
				if done then
					Scanner.serial += 1
					Scanner.found = found
					Scanner.ready = true
					Scanner.running = nil
					applyMarkers(found)
					break
				end
			until (os.clock() - t0) * 1000 >= CONFIG.ScanBudgetMs
		end
	end

	sellTick()
	if Chorus.phase~="idle" then
		Chorus.rtp(c,now)
		return
	end
	if not Flight.wings and (State.Sell or State.Chorus or State.Netherite) and Seller.phase == "idle" and not Craft.running and not menuIsOpen()
		and not c.frozen and not c.uiBlocked and not (ui and ui.screen) and now - lastSellCheck >= 1 then
		lastSellCheck = now
		sellCheck(now)
	end

	if State.Fly and (Flight.localMode or Flight.wings) then return end
	local active = State.Mine or State.Chorus or (State.Netherite and inNether())
	if State.Netherite and not inNether() and not State.Mine and not State.Chorus then statusOnce("Авто-незерит: нужно быть в Незере") end
	if not active and not State.Craft then
		if Brain.fleeing then
			Brain.fleeing = false
			Nav.clear()
		end
		return
	end

	-- здоровье
	if CONFIG.StopAtHealth ~= nil then
		local hp = LP:GetAttribute("MC_Health")
		if type(hp) == "number" and hp <= CONFIG.StopAtHealth then
			stopAll()
			setStatus("остановлено: MC_Health = " .. tostring(hp) .. " <= " .. CONFIG.StopAtHealth)
			return
		end
	end

	if not (State.Netherite and inNether()) then craftCheck(now) end
	if (State.Chorus or State.Netherite) and not Craft.running and (c.uiBlocked or (ui and ui.screen)) then
		releaseKeys()
		return
	end
	if not active or Craft.running or Seller.phase ~= "idle" or menuIsOpen() or c.frozen then
		return
	end
	if not Scanner.ready then
		return
	end

	-- мы в жидкости: всплываем, дальше разберётся планировщик
	local fx, fy, fz = curCell(c)
	if band(clsLive(world, fx, fy, fz), F_LIQ) ~= 0 then
		key("key.jump", true)
		statusOnce("я в жидкости: всплываю")
	end

	if #Threats.list > 0 or (Brain.fleeing and now - Threats.lastSeen < CONFIG.FleeResumeSec) then
		local ok, e = pcall(fleeTick, c, dt, now)
		if not ok and now - lastErrAt > 5 then
			lastErrAt = now
			say("ошибка бегства:", tostring(e))
		end
		return
	end
	if Brain.fleeing then
		Brain.fleeing = false
		Nav.clear()
		releaseMove()
		statusOnce("угроза ушла, продолжаю")
	end

	local ok, e = pcall(function()
		local worked = false
		if State.Chorus and not (State.Netherite and inNether()) then
			worked = chorusTick(c, dt, now)
		end
		if not worked and State.Netherite and inNether() then
			netheriteTick(c,dt,now)
			worked=true
		end
		if not worked and State.Mine then
			minerTick(c, dt, now)
		end
	end)
	if not ok then
		Chorus.reset()
		setStatus("Ошибка задачи: "..tostring(e))
		State.Mine, State.Chorus, State.Netherite = false, false, false
		dropTarget(nil)
		releaseKeys()
		refreshUi()
	end
end))

track(UserInputService.InputBegan:Connect(function(input, processed)
	if processed or input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	local kc = input.KeyCode
	local hk = CONFIG.Hotkeys
	if kc == hk.StopAll then
		stopAll()
	elseif kc == hk.Xray then
		setFlag("Xray", not State.Xray)
	elseif kc == hk.Mine then
		setFlag("Mine", not State.Mine)
	elseif kc == hk.Sell then
		setFlag("Sell", not State.Sell)
	elseif kc == hk.Craft then
		setFlag("Craft", not State.Craft)
	elseif kc == hk.Fly then
		setFlag("Fly", not State.Fly)
	elseif kc == hk.FlySpeed then
		Flight.cycle()
	elseif kc == hk.Netherite then
		setFlag("Netherite", not State.Netherite)
	elseif kc == hk.Chorus then
		setFlag("Chorus", not State.Chorus)
	end
end))

---------------------------------------------------------------------------
-- Панель
---------------------------------------------------------------------------
local function attachGui(g)
	local getters = {}
	if type(gethui) == "function" then
		table.insert(getters, function()
			return gethui()
		end)
	end
	table.insert(getters, function()
		return game:GetService("CoreGui")
	end)
	table.insert(getters, function()
		return LP:WaitForChild("PlayerGui", 10)
	end)
	for _, get in getters do
		local ok, parent = pcall(get)
		if ok and parent then
			local okSet = pcall(function()
				g.Parent = parent
			end)
			if okSet and g.Parent == parent then
				return true
			end
		end
	end
	return false
end

local function buildGui()
	local g = Instance.new("ScreenGui")
	g.Name = "DiamondXrayPanel"
	g.ResetOnSpawn = false
	g.DisplayOrder = 999

	local order = { "Xray", "Path", "Mine", "Craft", "Sell", "Chorus", "Fly" }
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(276, 339)
	frame.Position = CONFIG.Gui.Position
	frame.BackgroundColor3 = Color3.fromRGB(28, 28, 32)
	frame.BorderSizePixel = 0
	frame.Parent = g
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame
	local scale = Instance.new("UIScale")
	scale.Parent = frame
	local function fit(x,y)
		local size = g.AbsoluteSize
		if size.X < 2 or size.Y < 2 then return end
		scale.Scale = math.min(1, size.X/276, size.Y/339)
		frame.Position = UDim2.fromOffset(math.clamp(x,0,math.max(0,size.X-276*scale.Scale)),
			math.clamp(y,0,math.max(0,size.Y-339*scale.Scale)))
	end
	local function resize()
		local p, s = frame.Position, g.AbsoluteSize
		fit(p.X.Scale*s.X+p.X.Offset,p.Y.Scale*s.Y+p.Y.Offset)
	end
	track(g:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize))
	task.defer(function() if not destroyed and g.Parent then resize() end end)
	local function label(y,h,color)
		local b = Instance.new("TextLabel")
		b.Size = UDim2.new(1,-16,0,h)
		b.Position = UDim2.fromOffset(8,y)
		b.BackgroundTransparency = 1
		b.TextColor3 = color
		b.TextSize = 12
		b.Text = ""
		b.TextWrapped = true
		b.TextXAlignment = Enum.TextXAlignment.Left
		b.Font = Enum.Font.GothamMedium
		b.Parent = frame
		return b
	end
	local title = label(0,28,Color3.fromRGB(230,230,235))
	title.Text = "Алмазы v6  ·  тяни за заголовок"
	title.Active = true
	local function makeButton(i,text,color)
		local b = Instance.new("TextButton")
		b.Size = UDim2.fromOffset(i>=9 and 260 or 127, 34)
		b.Position = UDim2.fromOffset(8+((i-1)%2)*133,28+floor((i-1)/2)*39)
		b.BackgroundColor3 = color
		b.TextColor3 = Color3.new(1,1,1)
		b.TextSize = 12
		b.Font = Enum.Font.GothamMedium
		b.Text = text
		b.Parent = frame
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0,6)
		c.Parent = b
		return b
	end
	for i, k in order do
		local b = makeButton(i,k,Color3.fromRGB(60,60,66))
		buttons[k] = b
		track(b.Activated:Connect(function() setFlag(k,not State[k]) end))
	end
	Flight.button = makeButton(8,("Скорость ×%g"):format(Flight.speeds[Flight.index]),Color3.fromRGB(47,94,153))
	track(Flight.button.Activated:Connect(Flight.cycle))
	local debris = makeButton(9,"Авто-незерит",Color3.fromRGB(60,60,66))
	buttons.Netherite=debris
	track(debris.Activated:Connect(function() setFlag("Netherite",not State.Netherite) end))
	local stop = makeButton(11,"Стоп всё", Color3.fromRGB(170,52,52))
	track(stop.Activated:Connect(stopAll))
	Craft.label = label(259,36,Color3.fromRGB(255,201,112))
	statusLabel = label(295,40,Color3.fromRGB(210,210,220))
	local drag, origin, start
	track(title.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			drag, origin, start = i, i.Position, frame.Position
		end
	end))
	track(UserInputService.InputEnded:Connect(function(i)
		if i == drag then drag = nil end
	end))
	track(UserInputService.InputChanged:Connect(function(i)
		if drag and (i == drag or (drag.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseMovement)) then
			local d = i.Position-origin
			fit(start.X.Offset+d.X,start.Y.Offset+d.Y)
		end
	end))
	return g
end

---------------------------------------------------------------------------
-- Завершение
---------------------------------------------------------------------------
local function destroy()
	if destroyed then
		return
	end
	destroyed = true
	Craft.abort = true
	pcall(Craft.closeOwn)
	Flight.reset()
	if type(ControllerClass.preTick) == "table" then
		local index = table.find(ControllerClass.preTick, Flight.input)
		if index then table.remove(ControllerClass.preTick,index) end
	end
	if Render.overlay then Render.overlay:Destroy() end
	for k in State do
		State[k] = false
	end
	releaseKeys()
	clearMarkers()
	if Render.folder then
		pcall(function()
			Render.folder:Destroy()
		end)
	end
	for _, c in connections do
		pcall(function()
			c:Disconnect()
		end)
	end
	table.clear(connections)
	if gui then
		pcall(function()
			gui:Destroy()
		end)
		gui = nil
	end
	if genv.__MC_DiamondXray and genv.__MC_DiamondXray.destroy == destroy then
		genv.__MC_DiamondXray = nil
	end
end

genv.__MC_DiamondXray = { destroy = destroy }

do
	local overlay = Instance.new("ScreenGui")
	overlay.Name = "DiamondRoute"
	overlay.IgnoreGuiInset = true
	overlay.ScreenInsets = Enum.ScreenInsets.None
	overlay.ResetOnSpawn = false
	overlay.DisplayOrder = 998
	if attachGui(overlay) then
		Render.overlay = overlay
		track(RunService.RenderStepped:Connect(paintPath))
	else
		overlay:Destroy()
		warn("[DiamondXray] не удалось подключить экран маршрута")
	end
end

if CONFIG.Gui.Enabled then
	gui = buildGui()
	if not attachGui(gui) then
		warn("[DiamondXray] панель не закрепилась ни в gethui, ни в CoreGui, ни в PlayerGui: работают только горячие клавиши")
		gui:Destroy()
		gui = nil
		statusLabel = nil
		Craft.label, Flight.button = nil, nil
		table.clear(buttons)
	end
end

refreshUi()
local c0, err0 = ensureController()
say(("модули: Entities=%s Dims=%s Recipes=%s | Interaction=%s UIRoot=%s (ищутся через getgc, могут появиться позже)"):format(
	tostring(Entities ~= nil), tostring(Dims ~= nil), tostring(Recipes ~= nil), tostring(inter ~= nil), tostring(ui ~= nil)
))
setStatus(c0 and "готово" or ("вход в мир не обнаружен" .. (err0 and (": " .. err0) or "") .. ", включай в мире"))
