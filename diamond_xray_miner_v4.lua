--!nocheck
--[[
	LUCID • Miner v32 Classic | Luau | основа: v31 Classic
	Anti AFK: Player.Idled, системный ввод только во время автоматического фарма; результат на клиенте не проверен.
	Полные контуры дальних блоков маршрута; Auto Base — прямоугольная выемка с проверкой размеров и безопасного пола.
	Netherite: резкое наведение на видимую грань, проверка Interaction.pick перед атакой, восстановление после зацикливания.
	Crystal Aura и Anchor Aura: штатные взаимодействия, подтверждения BlockUpdate/Entities/InvSet; серверное принятие не проверено.
	Netherite: навигация v20, короткие отрезки, частичные пути к руде, Y=0..25; актуальные визуалы и прочие функции.
	Авторские текстуры неба, частиц и тумана. Настройки эффектов изначально выключены.
	Авто-майн и авто-незерит продолжают тоннель на текущей высоте без разворотов по таймеру.
	Если нет безопасной клетки, работа приостанавливается. Учитываются только загруженные блоки.
	Карта X/Z показывает последние точки сессии, счётчик добычи использует прирост инвентаря.
	Auto Sell в режиме Netherite: минимум 4 новых ancient_debris; повторные продажи не останавливают фарм на cooldown.
	RightShift или водяной знак — меню. F9 — остановка. Unload — полная выгрузка.
	Полёт Horizon управляется отдельно по горизонтали и высоте, серверное принятие неизвестно.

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
	-- Dump_121052588875852 / Client.Look, Client.Sky
	Scene = {dome="MCSky",bodies="MCCelestial"},
	Radius = 24, -- блоков, радиус подсветки и поиска руды
	MaxMarkers = 200,
	-- Dump_121052588875852, World.BlockRegistry.txt. Names resolved by tryId at startup.
	StorageESP = {radius=28,maxMarkers=96,interval=1.2,budgetMs=1.5,
		names={ESPChest={"chest","trapped_chest"},ESPBarrel={"barrel"},ESPEnderChest={"ender_chest"}},
		colors={ESPChest=Color3.fromRGB(255,185,65),ESPBarrel=Color3.fromRGB(90,220,150),ESPEnderChest=Color3.fromRGB(185,110,255)},
		hex={ESPChest="#FFB941",ESPBarrel="#5ADC96",ESPEnderChest="#B96EFF"}},
	PlayerESP = {radius=96,maxMarkers=64,freshness=4,color=Color3.fromRGB(255,215,128)},
	Aura = {maxReach=6,freshness=1.2,planFreshness=.3,replyWindow=1.5,fastCharge=.92,syncFreshness=.12,syncAngle=8,syncMove=.45}, -- local settings; fastCharge is not a measured server critical threshold
	-- ExplosiveAura: local planning bounds and wait limits, not server constants.
	Explosives = {targetRange=6,targetFollow=3.5,selfDistance=3,maxReach=6,maxCandidates=24,scanInterval=.35,slotDelay=.15,timeout=5,cycleTimeout=45,cooldown=.65,unconfirmedTtl=30},
	Base = {maxSide=32,maxHeight=12,maxVolume=4096,maxPasses=2,verifyBudget=96,centerTolerance=.28,moveTimeout=6,confirmSec=.2}, -- local planning limits
	AntiIdle = {enabled=true,interval=60,resetTolerance=15}, -- local retry interval, not a game constant
	GravelSettleSec = .35,
	ScanInterval = 1.0,
	ScanBudgetMs = 3,

	OreNames = { "diamond_ore", "deepslate_diamond_ore" }, -- TextureIds.lua
	-- Dump_121052588875852: BlockRegistry.txt, SurvivalItems.txt (incorrect_for_iron_tool).
	Netherite = {names={"ancient_debris"}, item="ancient_debris", tier=4, minLevel=0, maxLevel=25, roofScan=8, roofThickness=1, depthRanges={12,24,48}, depthNodes={2000,4000,7000}},
	NetheriteColor = Color3.fromRGB(255, 140, 50),
	ChorusNames = { "chorus_plant", "chorus_flower" }, -- chorus_plant есть в TextureIds.lua, chorus_flower резолвится в рантайме

	-- Продажа: предмет и сколько штук набрать перед /sell
	
	SellCommand = "/sell", -- SmpClient.lua: слэш-команды уходят в SmpRemotes.Chat
	SellMenuTimeout = 8,
	SellStepTimeout = 8,
	SellFailCooldown = 6,
	SellNetheriteMinimum = 4, -- продажа Незера только после 4 новых древних обломков
	SellMinimumGap = 6, -- локальный интервал между попытками, фарм не останавливается
	ProgressTimeout = 12, -- без реального движения или подтверждённого слома
	RouteFreshness = 1.0, -- старые линии не отображаются
	LootRadius = 24, LootStep = 18, -- блоки от растения и секунды на один предмет
	RtpCommand = "/rtp", RtpCooldown = 35, -- локальная пауза, не измерение сервера
	FlyBlocksPerSecond = 5, -- базовая скорость локального полёта
	UseElytra = false, -- Horizon по умолчанию

	-- Прицел и копка
	TurnRate = 540, -- градусов в секунду
	AimToleranceDeg = 4,
	FirstScanWait = 0.65,
	NetherScanInterval = 0.45, NetherTunnel = 16, NetherRetry = 3,
	NetherForwardLook=64, NetherLoadWait=2.5, NetherVerticalNodes=600,
	NetherNearRadius=4,NetherNearInterval=.15,NetherEscapeNodes=128,
	NetherOreNodes=2400, NetherOreThink=.9, NetherPlanWeight=8, NetherStall=2.8, NetherOreStall=4.5, NetherGravelWait=1.2, NetherBlockRetry=.25,
	NetherProgressTimeout=8, NetherRecoverTtl=12, NetherAimFreshness=.3, NetherCacheSweep=10, -- local time limits, not server constants
	-- Dump_121052588875852: Survival.Inventory.click, UI.Screens, Combat, UI.UIRoot.
	-- Порог лечения и задержки выбраны локально.
	Rescue = {lowHp=10, offhand=45, swapButton=40, swapType=2, totem="totem_of_undying", turnAfter=2.5},
	DigStallSec = 4, -- сек без прогресса копки одной клетки до смены точки прицела / пометки клетки
	StepTimeout = 14, -- сек на один шаг маршрута
	IdleReroute = 30, -- сек без движения и без прогресса копки: искать другой маршрут
	BlockedTtl = 90, -- сек, сколько клетка с проблемой считается непроходимой

	-- Безопасность
	MaxFall = 2, -- максимальная безопасная высота падения в клетках
	StopAtHealth = 6, -- остановить всё при MC_Health <= этого (nil = не проверять). Шкала 20 предполагается, не проверена
	-- EntityTypes.txt: minecraft:enderman. Высота глаз 2.55, ширина 0.6, дальность отслеживания 128.
	Enderman = {eyeHeight=2.55, radius=0.3, range=128, marginDeg=9},
	GhastEye = 2.6, -- Dump_121052588875852 EntityTypes.txt, minecraft:ghast
	ThreatScale = 1.0, -- множитель радиусов опасности из таблицы HOSTILE
	FleeSafeDist = 20, -- до какого расстояния от мобов убегать
	FleeResumeSec = 3, -- сек без угроз до возврата к работе

	-- Поиск пути
	PathMaxNodes = 7000,
	PathRange = 48, -- максимальное удаление от старта планирования по X/Z
	DigCost = 6, -- стоимость слома одного блока в A*
	ShowPath = true,

	-- Авто-майн без видимой руды
	TunnelLook = 7, -- число проверяемых клеток на каждой оси
	TunnelStep = 4, -- предел прямого отрезка перед повторной оценкой
	History = 2048, -- последние точки на режим
	TunnelTimeout = 8, -- предел одного шага при отсутствии продвижения
	NeedPickTier = 3, -- 3 = железная кирка минимум для алмазной руды

	FillColor = Color3.fromRGB(0, 110, 255),
	LineColor = Color3.fromRGB(40, 150, 255),
	ChorusColor = Color3.fromRGB(190, 90, 255),
	PathColor = Color3.fromRGB(60, 255, 120),
	BreakColor = Color3.fromRGB(255, 170, 40),
	FillTransparency = 0.55,

	Hotkeys = {
		Menu = Enum.KeyCode.RightShift, Xray = Enum.KeyCode.F6,
		Mine = Enum.KeyCode.F7,
		Sell = Enum.KeyCode.F8,
		StopAll = Enum.KeyCode.F9,
		Craft = Enum.KeyCode.Home,
		Chorus = Enum.KeyCode.End,
		Fly = Enum.KeyCode.F10, FlySpeed = Enum.KeyCode.F11, Netherite = Enum.KeyCode.F12,
	},
	Gui = { Enabled = true, Position = UDim2.new(0.028,0,0.15,0) },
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
	print("[LUCID]", ...)
end

---------------------------------------------------------------------------
-- Зависимости и проверки
---------------------------------------------------------------------------
local MC = ReplicatedStorage:WaitForChild("MC", 15)
local Client = MC and MC:WaitForChild("Client", 15)
local Shared = MC and MC:WaitForChild("Shared", 15)
if not (Client and Shared) then
	warn("[LUCID] ReplicatedStorage.MC.Client/Shared не найдены: другая игра или ещё не загрузилась")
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
local FoodRules = req(Shared,"Vitals","Rules")
local OwnData = req(Shared,"Runtime","OwnData")
local StackRules = req(Shared,"Survival","ItemStack")
local BlockRaycast = req(Shared, "Runtime", "BlockRaycast")
local BlockRules = req(Shared, "Runtime", "BlockRules")

for _, pair in { { InputBus, e1 }, { ControllerClass, e2 }, { InventoryClient, e3 }, { BlockRegistry, e4 } } do
	if type(pair[1]) ~= "table" then
		warn("[LUCID] не удалось подключить модуль игры:", tostring(pair[2]))
		return
	end
end
if type(InputBus.action) ~= "function" or type(BlockRegistry.tryId) ~= "function" or type(BlockRegistry.name) ~= "function" then
	warn("[LUCID] в этой сборке нет InputBus.action или BlockRegistry.tryId/name")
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
	if type(id)~="number" or id<0 or id%1~=0 then return F_UNK end
	local c = classCache[id]
	if c then
		return c
	end
	if id == 0 then
		c = F_AIR
	else
		c = F_UNK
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
	warn("[LUCID] ни одно имя из CONFIG.OreNames не найдено в BlockRegistry этой сборки")
	return
end
local ChorusSet, chorusCount, chorusMissing = idsOf(CONFIG.ChorusNames)
local DebrisSet, debrisCount = idsOf(CONFIG.Netherite.names)
local StorageSet,StorageCount={},{}
for kind,names in CONFIG.StorageESP.names do
	local set,count=idsOf(names)
	StorageCount[kind]=count
	for id in set do StorageSet[id]=kind end
end
-- BlockEntityVisuals.sortBlocks groups copper-chest variants by this exact
-- name fragment. Discover only names that the live registry actually contains.
if type(BlockRegistry.COUNT)=="number" and BlockRegistry.COUNT>=1 and BlockRegistry.COUNT<=65536 then
	for id=1,BlockRegistry.COUNT-1 do
		local name=BlockRegistry.name(id)
		if type(name)=="string" and name:find("copper_chest",1,true) and not StorageSet[id] then
			StorageSet[id]="ESPChest"
			StorageCount.ESPChest+=1
		end
	end
end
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
local State = { Xray = false, Mine = false, Sell = true, AntiDie = false, AutoTotem=false, ShaderSky=false, RiverMist=false, WorldFX=false, Eat = false, Craft = false, Chorus = false, Netherite = false, AutoBase=false, Fly = false, Path = CONFIG.ShowPath, StorageESP=false, ESPTracers=false, ESPChest=true, ESPBarrel=true, ESPEnderChest=true, KillAura=false, SilentAim=true, AuraFast=true, CrystalAura=false, AnchorAura=false, PlayerESP=false, PlayerNames=true, PlayerBoxes=true }
local connections = {}
local destroyed = false
local gui, statusLabel, buttons = nil, nil, {}
local Panel = {focused=true}
local destroy

local function track(c)
	table.insert(connections, c)
	return c
end

local function setStatus(text)
	Panel.lastStatus=text
	say(text)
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
		if inter and rawget(inter,"leftHeld")==true then return end
		key("key.attack",false)
		Panel.attackOwner=inter
		key("key.attack",true)
	else
		Panel.digAim=nil
		key("key.attack",false)
		-- Interaction.InputEnded leaves leftHeld set in toggle-attack mode.
		-- Release only the attack initiated by this script.
		local owner=Panel.attackOwner
		if owner and rawget(owner,"leftHeld")==true then owner.leftHeld=false end
		Panel.attackOwner=nil
	end
end

local function releaseKeys()
	setAttack(false)
	key("key.forward", false)
	key("key.jump", false)
	key("key.sprint", false)
end

track(UserInputService.WindowFocusReleased:Connect(function()
	Panel.focused=false
	if State.Eat or State.AntiDie then key("key.use",false) end
	if State.Mine or State.Netherite or State.Chorus or State.AutoBase or State.Craft or State.AntiDie then releaseKeys() end
end))
track(UserInputService.WindowFocused:Connect(function() Panel.focused=true end))

local function refreshUi()
	Panel.dirty=true
end
-- UI errors never propagate into mining / watchdog recovery.
function Panel.guard(where,fn,...)
	local ok,err=pcall(fn,...)
	if not ok then
		local now=os.clock()
		Panel.errors=Panel.errors or {}
		if now-(Panel.errors[where] or -math.huge)>=5 then
			Panel.errors[where]=now
			say("Интерфейс ("..where.."): "..tostring(err))
		end
	end
	return ok
end

-- Мир
---------------------------------------------------------------------------
local function world_isLoaded(world, x, z)
	local f = world.isLoaded
	if type(f) ~= "function" then
		return false
	end
	return f(world, x, z)
end

local NEIGH = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }

-- WorldView.getBlock: Y вне -64..319 и незагруженный чанк возвращают 0 (воздух). Поэтому всегда проверяем isLoaded.
local MIN_Y, MAX_Y = -64, 319
local function updateHeightBounds()
	local dim=LP:GetAttribute("MC_Dimension")
	if Dims and Dims.info and Dims.info[dim] and Dims.minY and Dims.maxY then
		MIN_Y,MAX_Y=Dims.minY(dim),Dims.maxY(dim)
	elseif inNether() or dim=="minecraft:the_end" then
		MIN_Y,MAX_Y=0,255
	else
		MIN_Y,MAX_Y=-64,319
	end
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

-- Проверка не связана с X-Ray. Слой породы между тоннелем и лавой
-- сохраняем также на поворотах, под полом и над потолком.
local function unsafeAround(read,x,y,z,sealed)
	local function barrier(dx,dy,dz)
		return sealed and band(read(x+dx,y+dy,z+dz),F_AIR+F_PASS+F_LIQ+F_FALL+F_HAZ+F_UNK)==0
	end
	if band(read(x,y,z),F_LIQ+F_HAZ+F_UNK)~=0 then return true end
	for _,d in NEIGH do
		if band(read(x+d[1],y+d[2],z+d[3]),F_LIQ+F_HAZ+F_UNK)~=0 then return true end
		if band(read(x+2*d[1],y+2*d[2],z+2*d[3]),F_LAVA)~=0 and not barrier(d[1],d[2],d[3]) then return true end
	end
	for _,a in {-1,1} do
		for _,b in {-1,1} do
			if band(read(x+a,y,z+b),F_LAVA)~=0 and not (barrier(a,0,0) and barrier(0,0,b)) then return true end
			if band(read(x+a,y+b,z),F_LAVA)~=0 and not (barrier(a,0,0) and barrier(0,b,0)) then return true end
			if band(read(x,y+a,z+b),F_LAVA)~=0 and not (barrier(0,a,0) and barrier(0,0,b)) then return true end
		end
	end
	return false
end

local function dangerNearLive(world,x,y,z)
	return unsafeAround(function(a,b,c) return clsLive(world,a,b,c) end,x,y,z,State.Netherite and inNether())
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

-- Roblox's idle timer is separate from the game's synthetic InputBus (dump: InputBus.action/key/mouse).
-- API access and actual idle-clock reset depend on the running client.
Panel.idle=(function()
	local A={nextTry=0,cursor=1,note="Ожидание",sent=0,resetObserved=0}
	local keysModule
	local function active()
		return CONFIG.AntiIdle.enabled and not destroyed and (State.Mine or State.Netherite or State.Chorus or State.AutoBase or State.Craft)
	end
	local function safeKey()
		if not keysModule then
			local title=Client:FindFirstChild("Title")
			local module=title and title:FindFirstChild("Keys")
			if not module then return nil end
			keysModule=require(module)
		end
		if type(keysModule)~="table" or type(keysModule.DEFAULTS)~="table" or type(keysModule.current)~="table" then return nil end
		for _,name in {"F15","F14","F13"} do
			local k=Enum.KeyCode[name]
			local binding="k:"..name
			local used=false
			if k then
				for _,value in CONFIG.Hotkeys do if value==k then used=true break end end
				for _,value in keysModule.DEFAULTS do if value==binding then used=true break end end
				for _,value in keysModule.current do if value==binding then used=true break end end
				if not used and not UserInputService:IsKeyDown(k) then return k end
			end
		end
		return nil
	end
	local function paired(send,k)
		local down,err=pcall(send,true,k)
		local up,upErr=pcall(send,false,k)
		if not up then up,upErr=pcall(send,false,k) end
		if not up then error("отпускание: "..tostring(upErr)) end
		if not down then error(err) end
	end
	local virtual
	local methods={
		{name="VirtualInput",send=function()
			local k=safeKey()
			if not k then error("нет свободной клавиши") end
			virtual=virtual or UserInputService:CreateVirtualInput()
			if not virtual then error("API недоступен") end
			paired(function(down,keyCode) virtual:SendKey(down,keyCode,false) end,k)
		end},
		{name="VirtualInputManager",send=function()
			local k=safeKey()
			if not k then error("нет свободной клавиши") end
			local vim=game:GetService("VirtualInputManager")
			paired(function(down,keyCode) vim:SendKeyEvent(down,keyCode,false,game) end,k)
		end},
		{name="VirtualUser",send=function()
			-- No attack/use clicks or movement/jump commands. Restore cursor position.
			local camera=workspace.CurrentCamera
			if not camera then error("нет камеры") end
			local p=UserInputService:GetMouseLocation()
			local size=camera.ViewportSize
			if p.X<0 or p.Y<0 or p.X>=size.X or p.Y>=size.Y or size.X<3 then error("курсор вне окна") end
			local q=p+Vector2.new(p.X+1<size.X and 1 or -1,0)
			local vu=game:GetService("VirtualUser")
			local moved,err=pcall(function() vu:MoveMouse(q,camera.CFrame) end)
			local restored,restoreErr=pcall(function() vu:MoveMouse(p,camera.CFrame) end)
			if not restored then error(restoreErr) end
			if not moved then error(err) end
		end},
	}
	function A.active() return active() end
	function A.status()
		if not CONFIG.AntiIdle.enabled then return "Выключен" end
		if not active() then return "Ожидает фарм" end
		return A.note
	end
	function A.onIdle(age)
		if not active() then
			A.nextTry,A.lastAt,A.lastAge=0,nil,nil
			A.note="Ожидание"
			return
		end
		if type(age)~="number" or age~=age or age<0 or age==math.huge then return end
		local now=os.clock()
		if not Panel.focused or UserInputService:GetFocusedTextBox() or (ui and ui.chat and ui.chat.isOpen) then
			A.note="Пауза: фокус / чат"
			return
		end
		if now<A.nextTry then return end
		if A.lastAt and A.lastAge then
			-- A successful API call is not proof of activity. If the reported idle age
			-- keeps growing, switch methods. A reset may also be genuine user input.
			local elapsed=now-A.lastAt
			if age+CONFIG.AntiIdle.resetTolerance<A.lastAge+elapsed then
				A.resetObserved+=1
				say("Anti AFK: замечен сброс таймера Idled")
			else
				A.cursor=A.cursor%#methods+1
			end
		end
		A.nextTry=now+CONFIG.AntiIdle.interval
		A.lastAt,A.lastAge=nil,nil
		local first=A.cursor
		local errors={}
		for i=0,#methods-1 do
			if not active() then return end
			local idx=(first+i-1)%#methods+1
			local method=methods[idx]
			local ok,err=pcall(method.send)
			if ok then
				A.cursor=idx
				A.lastAt,A.lastAge=now,age
				A.sent+=1
				A.note=(A.resetObserved>0 and "Сброс замечен · " or "Ввод · ")..method.name
				say("Anti AFK: ввод отправлен через",method.name,"Idled:",math.floor(age))
				return
			end
			errors[#errors+1]=method.name..": "..tostring(err)
		end
		A.note="Нет доступного ввода"
		say("Anti AFK: "..table.concat(errors," | "))
	end
	function A.connect()
		track(LP.Idled:Connect(function(age) Panel.guard("Anti AFK",A.onIdle,age) end))
	end
	return A
end)()


---------------------------------------------------------------------------
-- Сканирование мира (по кусочкам, чтобы не было просадок кадра)
---------------------------------------------------------------------------
local Scanner = { serial = 0, found = {}, running = nil, lastStart = -1e9, ready = false }

local function newScan(world, ex, ey, ez, wantOre, wantChorus, wantDebris, wantStorage)
	local r = wantStorage and CONFIG.StorageESP.radius or CONFIG.Radius
	local r2 = r * r
	return coroutine.wrap(function()
		local found = {}
		local n,reads = 0,0
		local x0, x1 = floor(ex - r), floor(ex + r)
		local y0, y1 = floor(ey - r), floor(ey + r)
		if wantDebris then
			if wantOre or wantChorus or wantStorage then
				y0,y1=math.min(y0,CONFIG.Netherite.minLevel),math.max(y1,CONFIG.Netherite.maxLevel)
			else y0,y1=CONFIG.Netherite.minLevel,CONFIG.Netherite.maxLevel end
		end
		local z0, z1 = floor(ez - r), floor(ez + r)
		for x = x0, x1 do
			local dx = x + 0.5 - ex
			for z = z0, z1 do
				local dz = z + 0.5 - ez
				if dx * dx + dz * dz <= r2 and world_isLoaded(world, x, z) then
					for y = math.max(y0, MIN_Y), math.min(y1, MAX_Y) do
						local dy = y + 0.5 - ey
						local spherical=dx*dx+dy*dy+dz*dz<=r2
						local debrisBand=wantDebris and y>=CONFIG.Netherite.minLevel and y<=CONFIG.Netherite.maxLevel
						if spherical or debrisBand then
							local id = world:getBlock(x, y, z)
							reads+=1
							if wantDebris and reads%256==0 then coroutine.yield(false) end
							if spherical and wantStorage and StorageSet[id] then
								found[#found + 1] = { x=x,y=y,z=z,d=dx*dx+dy*dy+dz*dz,k=StorageSet[id],id=id }
							elseif spherical and wantOre and OreSet[id] then
								found[#found + 1] = { x = x, y = y, z = z, d = dx * dx + dy * dy + dz * dz, k = "ore", id = id }
							elseif debrisBand and DebrisSet[id] then
								found[#found + 1] = { x = x, y = y, z = z, d = dx * dx + dy * dy + dz * dz, k = "debris", id = id }
							elseif spherical and wantChorus and ChorusSet[id] then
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
	f.Name = "LucidMarkers"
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
	return part,fill,wire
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

-- ESP for loaded storage blocks; independent of the mining scanner and ore markers.
local StorageESP={markers={},lines={},used=0,found={},lastStart=-math.huge,counts={}}
function StorageESP.hideLines()
	for i=1,StorageESP.used do StorageESP.lines[i].Visible=false end
	StorageESP.used=0
end
function StorageESP.remove(key)
	local m=StorageESP.markers[key]
	if m then
		m.part:Destroy()
		StorageESP.markers[key]=nil
	end
end
function StorageESP.clear()
	for key in StorageESP.markers do StorageESP.remove(key) end
	StorageESP.running,StorageESP.world,StorageESP.dimension=nil,nil,nil
	StorageESP.found,StorageESP.counts={},{}
	StorageESP.lastStart,StorageESP.nextRefresh=-math.huge,0
	StorageESP.hideLines()
end
function StorageESP.active()
	return State.StorageESP and (State.ESPChest or State.ESPBarrel or State.ESPEnderChest)
end
function StorageESP.refresh(c)
	local counts,want={},{}
	local ex,ey,ez=c:eyePos()
	local total=0
	for _,o in StorageESP.found do
		if not State[o.k] or not world_isLoaded(c.world,o.x,o.z)
			or o.y<MIN_Y or o.y>MAX_Y
			or (o.x+.5-ex)^2+(o.y+.5-ey)^2+(o.z+.5-ez)^2>CONFIG.StorageESP.radius^2
			or StorageSet[c.world:getBlock(o.x,o.y,o.z)]~=o.k then continue end
		total+=1
		if total>CONFIG.StorageESP.maxMarkers then break end
		local key=key3(o.x,o.y,o.z)
		want[key]=o
		counts[o.k]=(counts[o.k] or 0)+1
	end
	for key,m in StorageESP.markers do
		local o=want[key]
		if not o or m.kind~=o.k or not m.part.Parent then StorageESP.remove(key) end
	end
	for key,o in want do
		if not StorageESP.markers[key] then
			local color=CONFIG.StorageESP.colors[o.k]
			local part,fill,wire=makeMarker(o.x,o.y,o.z,color,color)
			part.Name="StorageESPAnchor"
			StorageESP.markers[key]={part=part,fill=fill,wire=wire,kind=o.k,
				position=Vector3.new(o.x+.5,o.y+.5,o.z+.5)*STUDS}
		end
	end
	StorageESP.counts=counts
end
function StorageESP.tick(c,now,dimension)
	if not c or not StorageESP.active() then
		if StorageESP.world or next(StorageESP.markers) or StorageESP.used>0 then StorageESP.clear() end
		return
	end
	if StorageESP.world~=c.world or StorageESP.dimension~=dimension then
		StorageESP.clear()
		StorageESP.world,StorageESP.dimension=c.world,dimension
	end
	if not StorageESP.running and now-StorageESP.lastStart>=CONFIG.StorageESP.interval then
		StorageESP.lastStart=now
		local x,y,z=c:eyePos()
		StorageESP.running=newScan(c.world,x,y,z,false,false,false,true)
	end
	if StorageESP.running then
		local t0=os.clock()
		for _=1,6 do
			local ok,done,found=pcall(StorageESP.running)
			if not ok then
				StorageESP.running=nil
				error(done)
			end
			if done then
				-- Retain the nearest candidates per type so a dense room cannot
				-- crowd out another type when its independent toggle is enabled.
				local near,counts={},{}
				for _,o in found do
					local n=counts[o.k] or 0
					if n<CONFIG.StorageESP.maxMarkers*2 then
						near[#near+1]=o
						counts[o.k]=n+1
					end
				end
				StorageESP.found=near
				StorageESP.nextRefresh=0
				StorageESP.running=nil
				break
			end
			if (os.clock()-t0)*1000>=CONFIG.StorageESP.budgetMs then break end
		end
	end
	-- Validate live cells even between completed scans; remove unloaded/stale markers promptly.
	if now>=(StorageESP.nextRefresh or 0) then
		StorageESP.nextRefresh=now+.12
		StorageESP.refresh(c)
	end
end
function StorageESP.color(kind,hex)
	if not CONFIG.StorageESP.colors[kind] or type(hex)~="string" then return false end
	hex=hex:match("^%s*#?(%x%x%x%x%x%x)%s*$")
	if not hex then return false end
	local color=Color3.fromRGB(tonumber(hex:sub(1,2),16),tonumber(hex:sub(3,4),16),tonumber(hex:sub(5,6),16))
	CONFIG.StorageESP.colors[kind]=color
	CONFIG.StorageESP.hex[kind]="#"..hex:upper()
	for _,m in StorageESP.markers do
		if m.kind==kind then m.fill.Color3=color m.wire.Color3=color end
	end
	for _,line in StorageESP.lines do line.Visible=false end
	StorageESP.used=0
	return true
end
function StorageESP.paint()
	if destroyed or not StorageESP.overlay or not StorageESP.active() or not State.ESPTracers then return StorageESP.hideLines() end
	local cam=workspace.CurrentCamera
	if not cam or cam.ViewportSize.X<2 or cam.ViewportSize.Y<2 then return StorageESP.hideLines() end
	local w,h=cam.ViewportSize.X,cam.ViewportSize.Y
	local origin=Vector2.new(w*.5,h-2)
	local used=0
	for _,m in StorageESP.markers do
		if not State[m.kind] or not m.part.Parent then continue end
		local p=cam:WorldToViewportPoint(m.position)
		if not (p.Z>0 and math.abs(p.X)<math.huge and math.abs(p.Y)<math.huge) then continue end
		local x,y,dx,dy=clipLine(origin,p,w,h)
		if not x then continue end
		local length=math.sqrt(dx*dx+dy*dy)
		if not (length>=.5 and length<math.huge) then continue end
		used+=1
		local line=StorageESP.lines[used]
		if not line then
			line=Instance.new("Frame")
			line.Name="StorageTracer"
			line.AnchorPoint=Vector2.new(.5,.5)
			line.BorderSizePixel=0
			line.Active=false
			line.ZIndex=4
			line.Parent=StorageESP.overlay
			StorageESP.lines[used]=line
		end
		line.BackgroundColor3=CONFIG.StorageESP.colors[m.kind]
		line.Position=UDim2.fromOffset(x+dx/2,y+dy/2)
		line.Size=UDim2.fromOffset(length+1,2)
		line.Rotation=math.deg(math.atan2(dy,dx))
		line.Visible=true
	end
	for i=used+1,StorageESP.used do StorageESP.lines[i].Visible=false end
	StorageESP.used=used
end

local function hideLines(used)
	for i = used + 1, Render.used do Render.lines[i].Visible = false end
	Render.used = used
end

local function clearPath()
	Render.route, Render.from, Render.first, Render.drawAt, Render.lastCamera = nil, nil, nil, nil, nil
	table.clear(Render.segments)
end

local function drawPath(path, from, sx, sy, sz, goal)
	if not State.Path or not path then return clearPath() end
	Render.drawAt=os.clock()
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
	local vertices,edges,boxes={},{},{}
	local function vertex(x,y,z)
		local k=key3(x,y,z)
		if not vertices[k] then vertices[k]=Vector3.new(x,y,z)*STUDS end
		return vertices[k],k
	end
	for i = from, math.min(#path, from + 120) do
		local n = path[i]
		local nextPoint = center(n.x, n.y, n.z)
		table.insert(segments, {prev, nextPoint, CONFIG.PathColor, 4})
		prev = nextPoint
		for _, b in n.breaks or {} do
			local key=key3(b[1],b[2],b[3])
			if boxes[key] then continue end
			boxes[key]=true
			local corners,keys={},{}
			for j=0,7 do
				corners[j],keys[j]=vertex(b[1]+j%2,b[2]+floor(j/2)%2,b[3]+floor(j/4))
				for _,bit in {1,2,4} do
					if band(j,bit)==0 then continue end
					local k=keys[j-bit]..":"..bit
					if not edges[k] then
						edges[k]=true
						table.insert(segments,{corners[j-bit],corners[j],CONFIG.BreakColor,2})
					end
				end
			end
		end
	end
	if goal and goal.label=="debris" then
		table.insert(segments,{prev,center(goal.hx,goal.hy,goal.hz),CONFIG.NetheriteColor,4})
	end
end

local function paintPath()
	if destroyed or not Render.overlay or not State.Path or #Render.segments==0 or not Render.drawAt or os.clock()-Render.drawAt>CONFIG.RouteFreshness then
		Render.lastCamera=nil
		return hideLines(0)
	end
	local cam = workspace.CurrentCamera
	if not cam or not State.Path then Render.lastCamera = nil return hideLines(0) end
	local size, cf = cam.ViewportSize, cam.CFrame
	if size.X < 2 or size.Y < 2 then Render.lastCamera = nil return hideLines(0) end
	if Render.lastCamera == cam and Render.lastCf == cf and Render.lastSize == size and Render.lastFov == cam.FieldOfView then
		return
	end
	local used, near = 0, 0.08
	local projected={}
	local function project(p)
		local v=projected[p]
		if not v then
			local depth=-cf:PointToObjectSpace(p).Z
			v={depth=depth,point=depth>=near and cam:WorldToViewportPoint(p) or nil}
			projected[p]=v
		end
		return v.depth,v.point
	end
	for _, seg in Render.segments do
		local a,b = seg[1],seg[2]
		local za,pa=project(a)
		local zb,pb=project(b)
		if za < near and zb < near then continue end
		if za < near then pa=cam:WorldToViewportPoint(a:Lerp(b,(near-za)/(zb-za)))
		elseif zb < near then pb=cam:WorldToViewportPoint(b:Lerp(a,(near-zb)/(za-zb))) end
		if not (pa and pb and math.abs(pa.X)<math.huge and math.abs(pa.Y)<math.huge and math.abs(pb.X)<math.huge and math.abs(pb.Y)<math.huge) then continue end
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
	Render.lastCamera, Render.lastCf, Render.lastSize, Render.lastFov = cam, cf, size, cam.FieldOfView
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

-- Dump_121052588875852: Entity.Defs.Builtin (falling_block, width/height .98,
-- data.block), Entities.all/onMove and SurvivalItems (shovels).
local Falling={nextSwap=0}
function Falling.shovelBlock(id)
	if band(classify(id),F_FALL)==0 then return false end
	local name=BlockRegistry.name(id)
	return type(name)=="string" and name:match("anvil$")==nil
end
function Falling.equipShovel(now)
	local slot=bestTool("shovel")
	if slot then return slot end
	local src=bestTool("shovel",9,35)
	if not src then return nil end
	if not InventoryClient.ready or InventoryClient.carried or InventoryClient.mode=="spectator"
		or menuIsOpen() or (ui and (ui.screen or ui.container)) or now<Falling.nextSwap then return nil end
	local dest,free
	for i=36,44 do if not InventoryClient.slots[i] then dest=i break end end
	if not dest then
		-- The dumped SWAP branch reliably moves into an empty hotbar slot.
		-- If the hotbar is full, first move a nonessential stack to an empty inventory slot.
		for i=9,35 do if not InventoryClient.slots[i] then free=i break end end
		if not free then return nil end
		local pick=bestTool("pickaxe")
		for i=44,36,-1 do
			local st=InventoryClient.slots[i]
			if i~=pick and st and st.id and st.count and st.count>0
				and normId(st.id)~="totem_of_undying" and normId(st.id)~="shield"
				and not (FoodRules and FoodRules.food and FoodRules.food(st)) then dest=i break end
		end
	end
	if not dest then return nil end
	local folder=MC:FindFirstChild("Remotes")
	if not folder or not folder:FindFirstChild("InvClick") then return nil end
	Falling.nextSwap=now+2
	setAttack(false)
	if free then
		local old=InventoryClient.slots[dest]
		local id,count=old.id,old.count
		local function same(st) return st and st.id==id and st.count==count end
		local ok=pcall(InventoryClient.click,InventoryClient,dest,0,0)
		if ok and same(InventoryClient.carried) and not InventoryClient.slots[dest] and not InventoryClient.slots[free] then
			pcall(InventoryClient.click,InventoryClient,free,0,0)
		end
		if InventoryClient.carried then
			if same(InventoryClient.carried) and not InventoryClient.slots[dest] then
				pcall(InventoryClient.click,InventoryClient,dest,0,0)
			end
			return nil
		end
		if not same(InventoryClient.slots[free]) or InventoryClient.slots[dest] then return nil end
	end
	if InventoryClient.carried or InventoryClient.slots[dest] then return nil end
	local expected=InventoryClient.slots[src]
	local id,count=expected.id,expected.count
	setAttack(false)
	local ok=pcall(InventoryClient.click,InventoryClient,src,dest-36,2)
	local actual=InventoryClient.slots[dest]
	if ok and actual and actual.id==id and actual.count==count and toolTier(normId(id),"shovel")>0 then return dest end
	return nil
end
function Falling.inColumn(x,y,z)
	if not Entities or type(Entities.all)~="function" then return false end
	local ok,all=pcall(Entities.all)
	if not ok or type(all)~="table" then return false end
	local function intersects(a,b,c)
		return type(a)=="number" and type(b)=="number" and type(c)=="number"
			and math.abs(toLocalX(a)-(x+.5))<.99 and math.abs(c-(z+.5))<.99
			and b>y-.99 and b<y+6
	end
	for _,e in all do
		if type(e)=="table" and e.type=="minecraft:falling_block" and not e.removed
			and (intersects(e.x,e.y,e.z) or intersects(e.tx,e.ty,e.tz)) then return true end
	end
	return false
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
	if destroyed or not Panel.focused or c~=ctl or c.frozen or c.uiBlocked or c.sleepYaw or c.vehicle then return end
	if not (State.Chorus or State.Mine or State.Netherite or State.AutoBase or State.Fly or State.Craft) then
		if #Gaze.eyes>0 then table.clear(Gaze.eyes) end
		return
	end
	Gaze.sample(c)
	if Gaze.avoid(c) then
		if input then input.pitch,input.yaw=c.pitch,c.yaw end
		if inter and inter.leftHeld and (State.Chorus or State.Mine or State.Netherite or State.AutoBase) then setAttack(false) end
	end
end

-- Runtime.BlockRaycast.cast: единичный вектор и длина в блоках.
-- Укрытие подтверждаем двумя лучами к мобу. Ошибка чтения не считается стеной.
function Threats.covered(c,e,x)
	if not BlockRaycast or type(BlockRaycast.cast)~="function" then return false end
	local ox,oy,oz=c:eyePos()
	local def=type(e.def)=="table" and e.def or {}
	local eye=def.eyeHeight
	if type(eye)~="number" or not (eye>0 and eye<=32) then
		eye=normId(e.type)=="ghast" and CONFIG.GhastEye or oy-c.sim.y
	end
	local function wall(fromY,toY)
		local dx,dy,dz=x-ox,toY-fromY,e.z-oz
		local d=math.sqrt(dx*dx+dy*dy+dz*dz)
		if not (d>.05 and d<128) then return false end
		local ok,h=pcall(BlockRaycast.cast,c.world,ox,fromY,oz,dx/d,dy/d,dz/d,d-.02,nil,false)
		if not ok or type(h)~="table" or h.fluid or not h.shape or type(h.dist)~="number" or not (h.dist>0 and h.dist<d-.01) then return false end
		if type(h.x)~="number" or type(h.y)~="number" or type(h.z)~="number" then return false end
		return band(clsLive(c.world,h.x,h.y,h.z),F_AIR+F_PASS+F_LIQ+F_UNK)==0
	end
	return wall(oy,e.y+eye) and wall((c.sim.y+oy)*.5,e.y+eye*.5)
end

local function updateThreats(c, now)
	if now - Threats.updatedAt < 0.2 then
		return
	end
	Threats.updatedAt = now
	local covered=false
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
							if Threats.covered(c,e,ex) then covered=true continue end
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
	elseif covered then
		Threats.lastSeen = -math.huge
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

-- Target height is the player's feet in MC world coordinates, not Roblox studs.
local Depth={}
function Depth.active()
	return State.Netherite and inNether()
end
function Depth.roof(read,x,y,z,skip)
	local thick=0
	for h=2,CONFIG.Netherite.roofScan do
		local by=y+h
		local cl=by==skip and F_AIR or read(x,by,z)
		if band(cl,F_UNK+F_LIQ+F_HAZ)~=0 then return false end
		if solidFloor(cl) and band(cl,F_FALL)==0 then
			thick+=1
			if thick>=CONFIG.Netherite.roofThickness then return true end
		else thick=0 end
	end
	return false
end
function Depth.inRange(y)
	return y>=math.max(MIN_Y,CONFIG.Netherite.minLevel) and y<=math.min(MAX_Y,CONFIG.Netherite.maxLevel)
end
function Depth.distance(y)
	return math.max(0,math.max(MIN_Y,CONFIG.Netherite.minLevel)-y,y-math.min(MAX_Y,CONFIG.Netherite.maxLevel))
end
function Depth.covered(w,x,y,z)
	return Depth.roof(function(a,b,c) return clsLive(w,a,b,c) end,x,y,z)
end
function Depth.tunnelRoof(w,x,y,z)
	for h=2,CONFIG.Netherite.roofThickness+1 do
		local cl=clsLive(w,x,y+h,z)
		if not solidFloor(cl) or band(cl,F_FALL)~=0 then return false end
	end
	return true
end
function Depth.stand(read,x,y,z)
	local below=read(x,y-1,z)
	return solidFloor(below) and band(below,F_FALL)==0 and Depth.roof(read,x,y,z)
end
function Depth.safe(c)
	local x,y,z=floor(c.sim.x),floor(c.sim.y+1e-4),floor(c.sim.z)
	return Depth.inRange(y) and world_isLoaded(c.world,x,z) and Depth.covered(c.world,x,y,z)
end
function Depth.needsEntry(c)
	return not Depth.safe(c)
end
function Depth.ready(c)
	local x,y,z=floor(c.sim.x),floor(c.sim.y+1e-4),floor(c.sim.z)
	return Depth.inRange(y) and world_isLoaded(c.world,x,z)
		and isPassable(clsLive(c.world,x,y,z)) and isPassable(clsLive(c.world,x,y+1,z))
		and solidFloor(clsLive(c.world,x,y-1,z)) and band(clsLive(c.world,x,y-1,z),F_FALL)==0
		and Depth.covered(c.world,x,y,z)
end
function Depth.edge(read,sx,sy,sz,x,y,z,kind,transfer,originY,originCovered)
	if not Depth.inRange(y) and (not transfer or Depth.distance(sy)==0 or Depth.distance(y)>Depth.distance(sy)) then return false end
	if not transfer then
		if not Depth.stand(read,x,y,z) then return false end
		if kind=="ascend" and not Depth.roof(read,sx,sy,sz,sy+2) then return false end
		if kind=="descend" and not Depth.roof(read,x,sy,z) then return false end
		return true
	end
	-- Entry can recover from outside the farming band, without deliberately
	-- moving farther outside it. There is no preferred level within the band.
	if not Depth.inRange(y) and Depth.distance(y)>Depth.distance(originY) then return false end
	if not solidFloor(read(x,y-1,z)) or band(read(x,y-1,z),F_FALL)~=0 then return false end
	local roof=Depth.roof(read,x,y,z)
	local sourceRoof=Depth.roof(read,sx,sy,sz)
	if sourceRoof or originCovered then
		if not roof then return false end
		if kind=="ascend" and not Depth.roof(read,sx,sy,sz,sy+2) then return false end
	elseif not roof and y>sy then
		return false
	end
	return true
end
function Depth.reset()
	Depth.goal,Depth.world,Depth.originY,Depth.originCovered,Depth.enrolled=nil,nil,nil,nil,nil
	Depth.seen,Depth.trail,Depth.serial={}, {},0
	Depth.attempt,Depth.wait,Depth.last=1,0,nil
	Depth.x,Depth.y,Depth.z=nil,nil,nil
end
Depth.reset()
function Depth.visit(x,y,z)
	local key=key3(x,y,z)
	if Depth.last==key and Depth.seen[key] then return end
	Depth.last=key
	Depth.serial+=1
	local i=(Depth.serial-1)%2048+1
	local old=Depth.trail[i]
	if old and Depth.seen[old]==Depth.serial-2048 then Depth.seen[old]=nil end
	Depth.trail[i],Depth.seen[key]=key,Depth.serial
end

-- spec: sx,sy,sz (клетка ног), test(x,y,z)->bool, hx,hy,hz (точка для эвристики, nil = Дейкстра), score(node)->число
-- для выбора лучшего неполного пути, blocked{key3->время}, threats{{x,y,z,r}}, range, maxNodes.
-- Корутина: yield(false) пока считает; финал yield(true, путь|nil, неполный).
local function makePlanner(world, spec)
	return coroutine.wrap(function()
		local sx, sy, sz = spec.sx, spec.sy, spec.sz
		local range = spec.range or CONFIG.PathRange
		local now = os.clock()
		local deadline=spec.ore and now+CONFIG.NetherOreThink or math.huge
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
		local sealed=State.Netherite and inNether()
		local hazard={}
		local function dangerNear(x,y,z)
			local k=((x-sx+1024)*2048+(z-sz+1024))*512+(y+64)
			if hazard[k]==nil then hazard[k]=unsafeAround(cls,x,y,z,sealed) end
			return hazard[k]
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
			if not solidFloor(cls(x, y - 1, z)) or (sealed and band(cls(x,y-1,z),F_FALL)~=0) then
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
			if spec.depthTransfer then return Depth.distance(y)*12 end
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
		local weight=spec.weight or 1
		open:push(heur(sx, sy, sz)*weight, start)

		local function relax(par, x, y, z, cost, kind)
			if sealed then
				if not Depth.edge(cls,par.x,par.y,par.z,x,y,z,kind,spec.depthTransfer,spec.depthOriginY or sy,par.sheltered or spec.depthOriginCovered) then return end
				if spec.depthTransfer and not Depth.roof(cls,x,y,z) then cost+=14 end
			end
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
			if spec.depthTransfer then n.sheltered=par.sheltered or spec.depthOriginCovered or Depth.roof(cls,x,y,z) end
			open:push(g + heur(x, y, z)*weight, n)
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
				if test(n.x,n.y,n.z,cls) and (not sealed or (Depth.stand(cls,n.x,n.y,n.z) and (not spec.depthTransfer or Depth.inRange(n.y)))) then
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
				if expansions >= maxNodes or expansions%24==0 and os.clock()>=deadline then
					break
				end
				if expansions % (spec.ore and 24 or 48) == 0 then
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

		if (spec.walkOnly or spec.verticalExplore) and not goalNode then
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
local function aimAt(c, tx, ty, tz, dt, holdPitch)
	local ex, ey, ez = c:eyePos()
	local dx, dy, dz = tx - ex, ty - ey, tz - ez
	local h = math.sqrt(dx * dx + dz * dz)
	-- Controller.lookVec: dir = (-sin(yaw)cos(p), -sin(p), cos(yaw)cos(p))
	local direct=(State.AutoBase or State.Netherite and inNether()) and not holdPitch
	local yawT = h > (direct and 1e-6 or 0.05) and math.deg(math.atan2(-dx, dz)) or c.yaw
	local pitchT = math.deg(-math.atan2(dy, math.max(h, 1e-4)))
	local blocked=Gaze.blocked(yawT,pitchT)
	if blocked then pitchT=Gaze.safePitch(yawT) or c.pitch end
	local dyaw = ((yawT - c.yaw + 180) % 360) - 180
	local dpitch = pitchT - c.pitch
	local maxStep = CONFIG.TurnRate * math.max(dt, 1 / 120)
	local yawStep,pitchStep=math.clamp(dyaw,-maxStep,maxStep),math.clamp(dpitch,-maxStep,maxStep)
	if direct then yawStep,pitchStep=dyaw,dpitch end
	c.yaw+=yawStep
	c.pitch=math.clamp(c.pitch+pitchStep,-90,90)
	local diverted=Gaze.avoid(c)
	local tol = CONFIG.AimToleranceDeg
	local yawOk = direct or h < 0.3 or math.abs(dyaw) <= tol
	return not blocked and not diverted and yawOk and (direct or math.abs(dpitch) <= tol), dyaw, dpitch, blocked or diverted
end

local function releaseMove()
	key("key.forward", false)
	key("key.jump", false)
	key("key.sprint", false)
end

local function walkToward(c, dt, tx, tz, jump, sprint)
	local _, ey = c:eyePos()
	local _,dyaw,_,diverted=aimAt(c,tx,ey,tz,dt,true)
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
	Nav.blocked[key3(x, y, z)] = os.clock() + (Depth.active() and CONFIG.NetherRetry or CONFIG.BlockedTtl)
end

function Nav.setGoal(goal)
	clearPath()
	Nav.goal = goal
	Nav.path, Nav.plan, Nav.partial, Nav.giveUp = nil, nil, false, false
	Nav.moveAt = os.clock()
	if Depth.active() then
		Nav.i,Nav.stepAt=1,Nav.moveAt
		if ctl and ctl.sim then Nav.markX,Nav.markY,Nav.markZ=ctl.sim.x,ctl.sim.y,ctl.sim.z end
	end
	Nav.invalidReason=nil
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

local function curCell(c)
	return floor(c.sim.x), floor(c.sim.y + 1e-4), floor(c.sim.z)
end

-- Статистика хранится только до выгрузки. Считаем прирост инвентаря отдельно
-- от изменений мира: один разрушенный блок не равен одному предмету.
local Farm = {rows={}, active=nil, pending={}, nextPoll=0, confirmed=0}
for k,item in {Mine="diamond",Netherite=CONFIG.Netherite.item} do
	Farm.rows[k]={item=item,amount=0,elapsed=0,dug=0,points={},serial=0}
end

function Farm.push(r,x,y,z,dug)
	if not dug and r.x==x and r.y==y and r.z==z then return end
	if dug then r.dug+=1 Farm.confirmed+=1 else r.x,r.y,r.z=x,y,z end
	r.serial+=1
	r.points[(r.serial-1)%CONFIG.History+1]={x=x,y=y,z=z,dug=dug}
end

function Farm.inventory()
	local r=Farm.active
	if destroyed or not r then return end
	if not InventoryClient.ready or InventoryClient.carried or menuIsOpen() or (ui and ui.container) then
		r.baseline=nil
		return
	end
	local amount=countItem(r.item)
	if r.baseline and amount>r.baseline then r.amount+=amount-r.baseline end
	r.baseline=amount
end

function Farm.watch(world,x,y,z,now)
	if not Farm.active then return end
	local k=key3(x,y,z)
	if not Farm.pending[k] then
		Farm.pending[k]={world=world,x=x,y=y,z=z,row=Farm.active,at=now}
	else Farm.pending[k].at=now end
end

function Farm.pause()
	if Farm.active then Farm.active.baseline=nil end
	Farm.active=nil
	table.clear(Farm.pending)
end

function Farm.update(c,mode,now,dt)
	local r=mode and Farm.rows[mode]
	if Farm.active~=r then
		Farm.pause()
		Farm.active=r
		if r then Farm.inventory() end
	end
	if not r then return end
	r.elapsed+=dt
	local x,y,z=curCell(c)
	Farm.push(r,x,y,z,false)
	for k,p in Farm.pending do
		if p.world~=c.world or p.row~=r or now-p.at>12 then
			Farm.pending[k]=nil
		elseif not isPassable(clsLive(p.world,p.x,p.y,p.z)) then
			p.emptyAt=nil
		elseif not p.emptyAt then
			p.emptyAt=r.elapsed
		elseif r.elapsed-p.emptyAt>=0.19 then
			Farm.push(r,p.x,p.y,p.z,true)
			Farm.pending[k]=nil
		end
	end
	if now>=Farm.nextPoll then
		Farm.nextPoll=now+0.2
		Farm.inventory()
	end
end
if InventoryClient.changed then track(InventoryClient.changed:Connect(Farm.inventory)) end

local ALT = { { 0, 0, 0 }, { 0.28, 0, 0 }, { -0.28, 0, 0 }, { 0, 0, 0.28 }, { 0, 0, -0.28 }, { 0, 0.3, 0 }, { 0, -0.3, 0 } }
local Dig = { key = nil, since = 0, lastActive = 0, alt = 1, mismatchSince = nil, altRot = 0, stalls = 0, override = nil, tool = "pickaxe" }

local function digReset()
	Dig.attempt=0
	Dig.progressAt,Dig.point,Panel.digAim=nil,nil,nil
	Dig.key, Dig.override, Dig.mismatchSince, Dig.altRot, Dig.stalls, Dig.progress, Dig.id = nil, nil, nil, 0, 0, nil, nil
end

-- SmpClient.attach: Event("chat", text, sender). Таймеры заданы локально.
local Retry={delay=7.5,maxRounds=4,chatSeen=setmetatable({},{__mode="k"})}
function Retry.clear()
	Retry.last,Retry.waiting,Retry.untilAt,Retry.countdown,Retry.rounds,Retry.reason=nil,nil,nil,nil,nil,nil
end
function Retry.wait(p,now,delay,reason)
	if Retry.waiting~=p then Retry.rounds=0 end
	Retry.waiting=p
	Retry.rounds=(Retry.rounds or 0)+1
	Retry.untilAt=now+(delay or Retry.delay)
	Retry.reason=reason or "loading"
	clearPath()
	Retry.countdown=nil
	releaseKeys()
	digReset()
end
function Retry.message(kind,msg,sender,now)
	if destroyed or kind~="chat" or type(msg)~="string" or (sender~=nil and sender~=0 and sender~=false) then return end
	local text=msg:gsub("§%w",""):lower():match("^%s*(.-)%s*$")
	if not (text:match("^loading this area%f[%A]") or text:match("^loading this arena%f[%A]")) then return end
	local p=Retry.last or Retry.waiting
	if not p or (not Retry.waiting and now-p.at>5) or not ctl or ctl.world~=p.world or not State[p.mode] or State.Fly then return end
	if Retry.waiting and Retry.countdown~=0 then
		if Retry.reason~="loading" then
			Retry.reason="loading"
			Retry.untilAt=now+Retry.delay
		end
		return
	end
	Retry.wait(p,now)
end
-- Chat._add inserts newest entries first; ignore existing history on attachment.
function Retry.poll(now)
	local lines=ui and ui.chat and ui.chat.lines
	if type(lines)~="table" then return end
	local fresh=Retry.chatLines~=lines
	Retry.chatLines=lines
	for i=math.min(#lines,100),1,-1 do
		local line=lines[i]
		if type(line)=="table" and not Retry.chatSeen[line] then
			Retry.chatSeen[line]=true
			if not fresh then Retry.message("chat",line.text,line.from,now) end
		end
	end
end

-- Dump_121052588875852: Controller.look prefers TouchHud's c.aim over
-- yaw/pitch; Interaction.frame refreshes target AFTER Controller.frame/onTick.
-- During owned Netherite digging, use the actual native ray rather than the
-- previous rendered target. Do not retain or restore a stale touch ray.
;(function()
	local function same(hit,x,y,z,id)
		return type(hit)=="table" and hit.x==x and hit.y==y and hit.z==z and hit.id==id
	end
	function Dig.pick(c,x,y,z,id)
		if not interValid(inter) or type(inter.pick)~="function" then return false,nil end
		c.aim=nil
		local hit=inter:pick()
		-- Native Interaction.tick consumes target from the preceding frame.
		local matched=same(hit,x,y,z,id)
		inter.target=matched and hit or nil
		return matched,hit
	end
	function Dig.choosePoint(c,x,y,z,id,now)
		local ex,ey,ez=c:eyePos()
		local p=Dig.point
		if p and p.id==id and p.x==x and p.y==y and p.z==z and p.alt==Dig.alt and now-p.at<.3
			and (ex-p.ex)^2+(ey-p.ey)^2+(ez-p.ez)^2<.04 then return p.ax,p.ay,p.az end
		local reach=interValid(inter) and type(inter.reach)=="function" and inter:reach()
		if type(reach)~="number" or reach<=0 or reach~=reach or not BlockRaycast or type(BlockRaycast.cast)~="function" then return end
		local function sample(ox,oy,oz)
			local ax,ay,az=x+ox,y+oy,z+oz
			local dx,dy,dz=ax-ex,ay-ey,az-ez
			local d=math.sqrt(dx*dx+dy*dy+dz*dz)
			if d<1e-5 or d>reach+.75 then return end
			local ux,uy,uz=dx/d,dy/d,dz/d
			if Gaze.risky(ux,uy,uz) then return end
			local hit=BlockRaycast.cast(c.world,ex,ey,ez,ux,uy,uz,reach,nil,false)
			if same(hit,x,y,z,id) then return ax,ay,az end
		end
		-- Aiming at the joint (feetY+1.1) frequently selects the wrong block.
		-- Aim at the centre, then test actual visible face/interior samples.
		-- For overhead blocks the upper half is useful when the lower edge is occluded.
		local ys=y>=floor(c.sim.y+1e-4)+1 and {.72,.5,.18} or {.5,.72,.18}
		local offsets={{.5,.5},{.18,.5},{.82,.5},{.5,.18},{.5,.82},{.18,.18},{.18,.82},{.82,.18},{.82,.82}}
		local ax,ay,az
		for j=1,#ys do
			for i=1,#offsets do
				local o=offsets[(i+Dig.alt-2)%#offsets+1]
				ax,ay,az=sample(o[1],ys[j],o[2])
				if ax then break end
			end
			if ax then break end
		end
		if ax then Dig.point={id=id,x=x,y=y,z=z,alt=Dig.alt,at=now,ex=ex,ey=ey,ez=ez,ax=ax,ay=ay,az=az} end
		return ax,ay,az
	end
	function Dig.sync(c,input)
		local a=Panel.digAim
		if not a then return end
		local now=os.clock()
		if destroyed or not Panel.focused or c~=ctl or c~=a.owner or c.world~=a.world or not (Depth.active() or State.AutoBase) or State.Fly
			or not interValid(inter) or inter~=a.actor or inter.enabled==false or c.frozen or c.uiBlocked or c.vehicle or c.sleepYaw
			or menuIsOpen() or InventoryClient.carried or (ui and (ui.screen or ui.container or ui.chat and ui.chat.isOpen)) or UserInputService:GetFocusedTextBox()
			or LP:GetAttribute("MC_Dead")==true or now-a.at>CONFIG.NetherAimFreshness
			or selectedHotbarSlot()~=a.slot or not world_isLoaded(c.world,a.x,a.z) or c.world:getBlock(a.x,a.y,a.z)~=a.id
			or not Depth.canDig(c,a.x,a.y,a.z) or dangerNearLive(c.world,a.x,a.y,a.z) then
			if inter==a.actor and Panel.attackOwner==inter then inter.target=nil end
			setAttack(false) return
		end
		local _,_,_,diverted=aimAt(c,a.ax,a.ay,a.az,0)
		if diverted then inter.target=nil setAttack(false) return end
		local matched=Dig.pick(c,a.x,a.y,a.z,a.id)
		if not matched or Entities and type(Entities.targeted)=="function" and Entities.targeted() then inter.target=nil setAttack(false) return end
		input.yaw,input.pitch=c.yaw,c.pitch
	end
end)()

-- Ломает клетку (bx,by,bz). Возвращает "digging" | "done" | "unsafe" | "stalled".
-- Прицел сверяется с реальной целью игры (Interaction.target), а не с собственным расчётом:
-- игра ломает блок, который попал под луч, поэтому мешающий блок между глазами и целью надо ломать первым.
function Depth.oreReach(read,px,py,pz,x,y,z)
	if not Depth.inRange(y) or not Depth.inRange(py) then return false end
	local horiz=math.abs(px-x)+math.abs(pz-z)
	if not (horiz==1 and (y==py or y==py+1) or horiz==0 and (y==py-1 or y==py+2)) then return false end
	if not Depth.roof(read,px,py,pz,horiz==0 and y or nil) then return false end
	if horiz==0 and y==py-1 then
		local below=read(x,y-1,z)
		if not solidFloor(below) or band(below,F_FALL)~=0 or not Depth.roof(read,x,y,z) then return false end
	end
	return true
end
function Depth.canDig(c,x,y,z)
	if State.AutoBase then return Panel.base and Panel.base.canDig(c,x,y,z) end
	if not Depth.active() then return true end
	local px,py,pz=curCell(c)
	local read=function(a,b,d) return clsLive(c.world,a,b,d) end
	local goal=Nav.goal
	if goal and goal.ore and goal.ore.x==x and goal.ore.y==y and goal.ore.z==z and Depth.oreReach(read,px,py,pz,x,y,z) then
		return true
	end
	local step=Nav.path and Nav.path[Nav.i]
	if not goal or not step then return false end
	if not Depth.edge(read,step.sx,step.sy,step.sz,step.x,step.y,step.z,step.kind,goal.depthTransfer,Depth.originY or py,Depth.originCovered) then return false end
	-- Same clearing cells as navTick, including a block which fell after planning.
	if step.kind=="walk" or step.kind=="descend" then
		return x==step.x and z==step.z and (y==step.sy or y==step.sy+1)
	elseif step.kind=="ascend" then
		return (x==step.sx and z==step.sz and y==step.sy+2)
			or (x==step.x and z==step.z and (y==step.y or y==step.y+1))
	end
	return x==step.sx and z==step.sz and y==step.sy-1
end
local function digCell(c, dt, bx, by, bz, escaping)
	local world = c.world
	if not escaping and not Depth.canDig(c,bx,by,bz) then setAttack(false) digReset() return "unsafe" end
	local now = os.clock()
	local baseCl = clsLive(world, bx, by, bz)
	if isPassable(baseCl) then
		setAttack(false)
		digReset()
		return "done"
	end
	if band(baseCl, F_UNK + F_LIQ + F_HAZ + F_UNB) ~= 0 or (not escaping and dangerNearLive(world, bx, by, bz)) then
		setAttack(false)
		return "unsafe"
	end
	local tx, ty, tz = bx, by, bz
	local ov = not escaping and Dig.override
	if ov then
		if isPassable(clsLive(world, ov[1], ov[2], ov[3])) then
			Dig.override = nil
		else
			tx, ty, tz = ov[1], ov[2], ov[3]
		end
	end
	if ov and (not Depth.canDig(c,tx,ty,tz) or band(clsLive(world,tx,ty,tz),F_UNK+F_UNB+F_LIQ+F_HAZ)~=0 or dangerNearLive(world,tx,ty,tz)) then
		setAttack(false)
		digReset()
		return "unsafe"
	end
	local k = key3(tx, ty, tz)
	local blockId=world:getBlock(tx,ty,tz)
	if Dig.key ~= k or Dig.id~=blockId then
		Dig.id=blockId
		Dig.progressAt,Dig.point,Panel.digAim=nil,nil,nil
		Dig.attempt=0
		Dig.key, Dig.since, Dig.lastActive, Dig.alt, Dig.progress = k, now, now, 1, nil
		Dig.mismatchSince, Dig.altRot, Dig.stalls = nil, 0, 0
	end

	local kind = Dig.tool
	local slot=bestTool(kind)
	if Falling.shovelBlock(blockId) then
		local shovel=State.Netherite and inNether() and Falling.equipShovel(now) or bestTool("shovel")
		if shovel then kind,slot="shovel",shovel end
	end
	if InventoryClient.carried then setAttack(false) return "digging" end
	if escaping and not slot then
		-- No shovel/pickaxe: use an empty hand if possible; otherwise the held item.
		for i=36,44 do
			if not InventoryClient.slots[i] then selectSlotIndex(i) break end
		end
	end
	if slot then
		if selectedHotbarSlot()~=slot then
			setAttack(false)
			selectSlotIndex(slot)
		end
		local actual=InventoryClient.slots[slot]
		if selectedHotbarSlot()~=slot or not actual or toolTier(normId(actual.id),kind)==0 then return "digging" end
	end

	local t = inter and rawget(inter,"target")
	local match=type(t)=="table" and t.x==tx and t.y==ty and t.z==tz
	local aimed,diverted=false,false
	local direct=State.AutoBase or State.Netherite and inNether()
	local off=ALT[Dig.alt]
	local ax,ay,az=tx+.5+off[1],ty+.5+off[2],tz+.5+off[3]
	if direct then
		local px,py,pz=Dig.choosePoint(c,tx,ty,tz,blockId,now)
		if px then ax,ay,az=px,py,pz end
		c.aim=nil
	end
	local yawError,pitchError
	aimed,yawError,pitchError,diverted=aimAt(c,ax,ay,az,dt)
	if direct and not diverted then match,t=Dig.pick(c,tx,ty,tz,blockId) end
	if diverted then
		setAttack(false)
		if os.clock()-Dig.since>CONFIG.DigStallSec then return "stalled" end
		return "digging"
	end
	if not inter and not direct then match=aimed end
	-- Interaction.tick: если в прицеле ближе блока стоит сущность (моб, предмет), блок не ломается совсем
	local entityBlocks = false
	if match and Entities and type(Entities.targeted) == "function" then
		local okE, ent = pcall(Entities.targeted)
		if okE and ent ~= nil then
			entityBlocks = true
			match = false
			if direct then aimed=true end
		end
	end

	if aimed and not match then
		if not Dig.mismatchSince then
			Dig.mismatchSince = now
		end
		if now - Dig.mismatchSince > (direct and 0.28 or 0.5) then
			Dig.alt = Dig.alt % #ALT + 1
			Dig.mismatchSince = now
			Dig.altRot += 1
		end
		if Dig.altRot >= #ALT and escaping then
			Dig.altRot=0
		elseif Dig.altRot >= #ALT and type(t) == "table" and not Dig.override then
			-- ни одна точка не даёт попасть: мешает другой блок, ломаем его, если безопасно
			local tc = clsLive(world, t.x, t.y, t.z)
			if entityBlocks or (t.x == tx and t.y == ty and t.z == tz) then
				Nav.blockCell(bx, by, bz)
				setAttack(false)
				return "stalled"
			elseif Depth.canDig(c,t.x,t.y,t.z) and not isPassable(tc) and band(tc, F_UNK + F_LIQ + F_HAZ + F_UNB) == 0 and not dangerNearLive(world, t.x, t.y, t.z) then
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
	if match then
		Farm.watch(world,tx,ty,tz,now)
		if Farm.active and Dig.tool=="pickaxe" and not escaping then
			local p=Retry.last
			local mode=Farm.active==Farm.rows.Mine and "Mine" or "Netherite"
			if not p or p.world~=world or p.x~=tx or p.y~=ty or p.z~=tz or p.mode~=mode or p.id~=blockId then
				p={world=world,x=tx,y=ty,z=tz,id=blockId,mode=mode,falling=band(classify(blockId),F_FALL)~=0}
				Retry.last=p
			end
			p.at=now
		end
	end
	if direct and match and not escaping then
		Panel.digAim={owner=c,actor=inter,world=world,x=tx,y=ty,z=tz,id=blockId,ax=ax,ay=ay,az=az,slot=selectedHotbarSlot(),at=now}
	end
	setAttack(match == true)

	local sv = inter and rawget(inter, "survival")
	local dp = sv and rawget(sv, "destroyPos")
	local active = sv ~= nil and rawget(sv, "isDestroying") == true and type(dp) == "table" and dp[1] == tx and dp[2] == ty and dp[3] == tz
	-- SurvivalClient._progress/_destroyTick: destroyProgress increases during actual digging.
	local progress=active and rawget(sv,"destroyProgress")
	if type(progress)=="number" and progress>0 and progress<=1 and progress>(Dig.progress or 0) then
		Dig.progress=progress
		Dig.lastActive,Dig.progressAt=now,now
	elseif type(progress)=="number" and progress>=0 and progress<(Dig.progress or 0) and Falling.shovelBlock(blockId) then
		-- A new falling block can settle at the previous coordinates.
		Dig.progress=progress
	end
	local stall=Depth.active() and (DebrisSet[blockId] and CONFIG.NetherOreStall or CONFIG.NetherStall) or CONFIG.DigStallSec
	if now-Dig.since>CONFIG.StepTimeout or now-Dig.lastActive>stall then
		setAttack(false)
		if isPassable(clsLive(world,tx,ty,tz)) then return "digging" end
		Dig.attempt+=1
		if Dig.attempt>3 then
			if not escaping then Nav.blockCell(tx,ty,tz) end
			return "stalled"
		end
		Dig.since,Dig.lastActive,Nav.stepAt,Nav.moveAt=now,now,now,now
		Dig.alt=Dig.alt%#ALT+1
		Dig.progress=nil
		setStatus("Блок остался  ·  повтор "..Dig.attempt.."/3")
		if not escaping and Farm.active and Retry.last and not Retry.waiting and match then Retry.wait(Retry.last,now,Depth.active() and CONFIG.NetherBlockRetry or 1,"block") end
	end
	return "digging"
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
	if goal.tunnel and (not Nav.path or now-Nav.stepAt>CONFIG.TunnelTimeout) then
		releaseKeys()
		return "failed"
	end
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

	if Depth.active() and not goal.depthTransfer and not Depth.safe(c) then
		releaseKeys()
		return "failed"
	end
	if goal.test(cx, cy, cz) and (not goal.depthTransfer or Depth.ready(c)) and (not goal.ore or Depth.stand(function(a,b,d) return clsLive(world,a,b,d) end,cx,cy,cz)) then
		setAttack(false)
		if goal.label=="debris" and State.Path then
			if not Render.route then drawPath({},1,cx,cy,cz,goal) end
			Render.drawAt=now
		else clearPath() end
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
		Nav.planAt=now
		Nav.plan = makePlanner(world, {
			sx = cx, sy = cy, sz = cz, test = goal.test, hx = goal.hx, hy = goal.hy, hz = goal.hz, score = goal.score,
			blocked = Nav.blocked, threats = threats, maxNodes = goal.maxNodes or (goal.ore and CONFIG.NetherOreNodes or nil), walkOnly=goal.walkOnly,
			range=goal.range or (goal.ore and math.max(12,math.max(math.abs(cx-goal.hx),math.abs(cz-goal.hz))+8) or nil),
			weight=goal.ore and CONFIG.NetherPlanWeight or 1,
			depthTransfer=goal.depthTransfer,depthOriginY=Depth.originY,depthOriginCovered=Depth.originCovered,ore=goal.ore,verticalExplore=goal.verticalExplore,
		})
		Nav.nextPlanAt = now + (goal.ore and .1 or .4)
		return "planning"
	end

	local path = Nav.path
	if Nav.i > #path then
		if goal.depthTransfer and not Nav.partial then releaseKeys() return "failed" end
		Nav.path = nil
		clearPath()
		return "planning"
	end
	local step = path[Nav.i]
	local src = { x = step.sx, y = step.sy, z = step.sz }
	if cx == step.x and cy == step.y and cz == step.z then
		if Depth.active() then releaseMove() setAttack(false) end
		Nav.i += 1
		if State.Netherite and inNether() then Render.drawAt=now else clearPath() end
		Nav.stepAt = now
		digReset()
		return "moving"
	end
	if not inBox(cx, cy, cz, src, step) then
		if Depth.active() then
			local advanced
			if goal.tunnel and step.kind=="walk" then
				for j=Nav.i+1,math.min(#path,Nav.i+3) do
					local s=path[j]
					if s.kind~="walk" or s.y~=cy or not isPassable(clsLive(world,s.x,s.y,s.z))
						or not isPassable(clsLive(world,s.x,s.y+1,s.z)) or not Depth.stand(function(a,b,d) return clsLive(world,a,b,d) end,s.x,s.y,s.z)
						or dangerNearLive(world,s.x,s.y,s.z) or dangerNearLive(world,s.x,s.y+1,s.z) then break end
					if s.x==cx and s.z==cz then advanced=j break end
				end
				if advanced and isPassable(clsLive(world,step.x,step.y,step.z)) and isPassable(clsLive(world,step.x,step.y+1,step.z))
					and Depth.stand(function(a,b,d) return clsLive(world,a,b,d) end,step.x,step.y,step.z)
					and not dangerNearLive(world,step.x,step.y,step.z) and not dangerNearLive(world,step.x,step.y+1,step.z) then
					Nav.i,Nav.stepAt,Nav.moveAt=advanced+1,now,now
					digReset()
					releaseKeys()
					return "moving"
				end
			end
			releaseKeys()
			Nav.invalidReason="desync"
			Nav.path=nil
			clearPath()
			return "planning"
		end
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
		if State.Netherite and inNether() and (goal.label=="debris" or goal.tunnel) then
			drawPath(path,1,path[1].sx,path[1].sy,path[1].sz,not Nav.partial and goal or nil)
		else
			drawPath(path, Nav.i, cx, cy, cz)
		end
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
	-- Revalidate live cover, height, floor and lava before breaking or moving.
	if Depth.active() and not Depth.edge(function(a,b,d) return clsLive(world,a,b,d) end,
		src.x,src.y,src.z,step.x,step.y,step.z,step.kind,goal.depthTransfer,Depth.originY or cy,Depth.originCovered) then
		releaseKeys()
		Nav.blockCell(step.x,step.y,step.z)
		Nav.path=nil
		clearPath()
		return "planning"
	end
	-- мир мог измениться: цель шага должна оставаться безопасной
	if dangerNearLive(world, step.x, step.y, step.z) or dangerNearLive(world, step.x, step.y + 1, step.z) then
		setAttack(false)
		Nav.blockCell(step.x, step.y, step.z)
		Nav.path = nil
		clearPath()
		releaseMove()
		return "planning"
	end

	-- клетки, которые надо расчистить, сверху вниз как их видит луч из глаз
	local settling=State.Netherite and inNether()
	if settling then
		if Falling.step~=step then Falling.step,Falling.quietUntil,Falling.since=step,nil,nil end
	end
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
			if settling and band(cl,F_FALL)~=0 then
				Falling.quietUntil,Falling.since=now+CONFIG.GravelSettleSec,nil
			end
			if goal.walkOnly or band(cl, F_UNK + F_LIQ + F_HAZ + F_UNB) ~= 0 or dangerNearLive(world, cell[1], cell[2], cell[3]) then
				setAttack(false)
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
			if Dig.lastActive and Dig.lastActive>Nav.stepAt then Nav.stepAt=Dig.lastActive end
			return "digging"
		end
	end
	setAttack(false)
	digReset()
	if settling then
		-- The voxel may be briefly air before the falling entity becomes a block again.
		if Falling.inColumn(step.x,step.y,step.z) then
			Falling.since=Falling.since or now
			-- A still-present falling entity is not permission to move into its column.
			-- If it remains there without settling, try a different safe route promptly.
			if now-Falling.since>=CONFIG.NetherGravelWait then
				releaseMove()
				Nav.blocked[key3(step.x,step.y,step.z)]=now+1.5
				Nav.path=nil
				return "planning"
			end
			Falling.quietUntil=now+CONFIG.GravelSettleSec
			Nav.stepAt,Nav.moveAt=now,now
			releaseMove()
			return "digging"
		end
		Falling.since=nil
		if Falling.quietUntil and now<Falling.quietUntil then releaseMove() return "digging" end
		if step.kind~="down" then
			local floorCl=clsLive(world,step.x,step.y-1,step.z)
			if not solidFloor(floorCl) or band(floorCl,F_FALL)~=0 then
				releaseMove()
				Nav.blockCell(step.x,step.y,step.z)
				Nav.path=nil
				clearPath()
				return "planning"
			end
		end
	end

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
-- Продажа (меню /sell: DonutMenu.lua). Защищённый остаток и добыча текущей сессии
---------------------------------------------------------------------------
local Remotes = MC:FindFirstChild("SmpRemotes")
local ChatRemote = Remotes and Remotes:FindFirstChild("Chat")
local EventRemote = Remotes and Remotes:FindFirstChild("Event")

local Seller = {phase="idle",cooldownUntil={},nextAttempt=0,remoteAt=-math.huge,note="Готов"}

-- Original stock and earned surplus are tracked by normalized item ID.
local Loot={previous=nil,credit={},reserve={},paused=false,nextSell=0}
function Loot.snapshot()
	local t={}
	forEachStack(function(_,id,s) if id then t[id]=(t[id] or 0)+s.count end end,5,45)
	return t
end
function Loot.begin()
	if not InventoryClient.ready or InventoryClient.carried or menuIsOpen() then return false end
	Loot.previous=Loot.snapshot()
	Loot.reserve=table.clone(Loot.previous)
	Loot.credit={}
	Loot.nextSell=os.clock()+1
	return true
end
function Loot.observe(earning)
	if Loot.paused or Seller and Seller.phase~="idle" or not Loot.previous or not InventoryClient.ready or InventoryClient.carried or menuIsOpen() or (ui and ui.container) then return end
	local current=Loot.snapshot()
	for id,old in Loot.previous do
		local delta=(current[id] or 0)-old
		if delta<0 then Loot.credit[id]=math.max(0,(Loot.credit[id] or 0)+delta) end
	end
	for id,n in current do
		local delta=n-(Loot.previous[id] or 0)
		if delta>0 then
			if earning then Loot.credit[id]=(Loot.credit[id] or 0)+delta
			else Loot.reserve[id]=math.max(Loot.reserve[id] or 0,n-(Loot.credit[id] or 0)) end
		end
	end
	Loot.previous=current
end
function Loot.allow(stack,id)
	if not id or not FoodRules or not StackRules or type(FoodRules.food)~="function" or type(StackRules.maxStackSize)~="function" then return false end
	if id:find("pickaxe$") or id:find("_axe$") or id:find("_shovel$") or id:find("_hoe$") or id:find("_sword$") or id:find("_helmet$") or id:find("_chestplate$") or id:find("_leggings$") or id:find("_boots$") or id=="shield" or id=="totem_of_undying" or id=="firework_rocket" or id:find("bucket") or id:find("potion") then return false end
	-- Survival.ItemStack.plain permits guard_id and zero repair_cost only.
	if stack.components~=nil then
		if type(stack.components)~="table" then return false end
		if next(stack.components) then
			if type(StackRules.plain)~="function" then return false end
			local valid,plain=pcall(StackRules.plain,stack)
			if not valid or plain~=true then return false end
		end
	end
	local ok,food=pcall(FoodRules.food,stack)
	if not ok or food and not (id=="chorus_fruit" and State.Chorus) then return false end
	local good,size=pcall(StackRules.maxStackSize,stack)
	return good and type(size)=="number" and size>1
end
function Loot.available(id,counts)
	return math.max(0,math.min(Loot.credit[id] or 0,(counts[id] or 0)-(Loot.reserve[id] or 0)))
end
-- Whole stacks are transferred by the game's sell menu. Separate a mixed
-- stack using normal inventory PICKUP clicks, before opening the sell menu.
function Loot.split(slot,id,amount)
	local inv=InventoryClient
	local stack=inv.slots[slot]
	if not stack or normId(stack.id)~=id or inv.carried or not Loot.allow(stack,id) or amount<1 or amount>=stack.count or stack.count>64 then return false end
	local dest
	for i=9,44 do if not inv.slots[i] then dest=i break end end
	if not dest then return false end
	local total=stack.count
	Loot.paused=true
	local function n(s) return s and normId(s.id)==id and s.count or 0 end
	local ok,result=pcall(function()
		inv:click(slot,0,0)
		if n(inv.carried)~=total or inv.slots[slot] then return false end
		local small=math.min(amount,total-amount)
		local target=amount<=total-amount and dest or slot
		local other=target==dest and slot or dest
		for i=1,small do
			inv:click(target,1,0)
			if n(inv.slots[target])~=i or n(inv.carried)~=total-i then return false end
		end
		inv:click(other,0,0)
		return not inv.carried and n(inv.slots[dest])==amount and n(inv.slots[slot])==total-amount
	end)
	-- If interrupted, leave the cursor in the normal inventory for manual recovery.
	Loot.paused=false
	return ok and result==true
end

-- DonutMenu.update/closed: current screen packet and token identify our menu.
function Seller.ownScreen()
	local screen=ui and ui.screen
	local p=screen and screen.donut and screen.packet
	return type(p)=="table" and p.selling==true and p.token~=nil and p.token==Seller.token and screen or nil
end
function Seller.status(msg)
	Seller.note=msg
	say("SELL:",msg)
end
function Seller.close()
	if Seller.token==nil then return end
	Seller.closingToken=Seller.token
	Seller.closeUntil=os.clock()+12
	if Seller.ownScreen() then
		local ok=pcall(function() ui:closeScreen() end)
		if ok then return end
	end
	if EventRemote then pcall(function() EventRemote:FireServer("donutExit",Seller.token) end) end
end
local function sellFinish(msg, failed)
	local now=os.clock()
	local oldPhase=Seller.phase
	-- Record late response only for an opening we sent; never confirm a late menu.
	if failed and oldPhase=="opening" and Seller.token==nil then Seller.lateUntil=now+12 end
	Seller.phase="idle"
	if failed then
		Seller.close()
		if Seller.pending and oldPhase=="moving" then
			Seller.cooldownUntil[Seller.pending.id]=now+CONFIG.SellFailCooldown
		end
		Seller.nextAttempt=math.max(Seller.nextAttempt or 0,now+CONFIG.SellFailCooldown)
	end
	Seller.pending=nil
	Loot.nextSell=now+5
	if not failed then Loot.observe(false) end
	releaseKeys()
	Nav.clear()
	digReset()
	Retry.clear()
	Seller.status(msg)
end

function Seller.fail(msg)
	sellFinish(msg,true)
end

-- UIRoot.closeScreen can defer closure while clicking. Retry only an owned token.
-- A delayed selling screen immediately following an unanswered automatic /sell is closed, never sold.
function Seller.recover(now,c)
	local screen=ui and ui.screen
	local p=screen and screen.donut and screen.packet
	if Seller.phase=="idle" and type(p)=="table" and p.selling==true and p.token~=nil then
		if (p.token==Seller.closingToken and now<(Seller.closeUntil or 0)) or (State.Sell and now<(Seller.lateUntil or 0)) then
			Seller.closingToken=p.token
			Seller.lateUntil=nil
			if not Seller.closeUntil or Seller.closeUntil<=now then Seller.closeUntil=now+12 end
			if now>=(Seller.closeAgain or 0) then
				Seller.closeAgain=now+0.5
				pcall(function() ui:closeScreen() end)
			end
			return true
		end
	end
	if Seller.closingToken and not screen and now<(Seller.closeUntil or 0) and c and c.uiBlocked
		and uiValid(ui) and not ui.loading and not ui.container and not (ui.chat and ui.chat.isOpen)
		and not menuIsOpen() and not c.frozen and not UserInputService:GetFocusedTextBox()
		and ui.opts and type(ui.opts.controller)=="function" and ui.opts.controller()==c and type(ui.setCaptured)=="function" then
		-- Recover normal capture after OUR sell close, not while any native screen is open.
		pcall(function() ui:setCaptured(true) end)
	end
	if not screen or now>=(Seller.closeUntil or 0) then Seller.closingToken=nil Seller.closeUntil=nil end
	return false
end

function Seller.order(a,b)
	if a.id~=b.id then
		if a.id==CONFIG.Netherite.item then return true end
		if b.id==CONFIG.Netherite.item then return false end
		return a.id<b.id
	end
	if a.n~=b.n then return a.n>b.n end
	return a.slot<b.slot
end
local function handleMenu(packet)
	if not State.Sell or Seller.phase=="idle" or Seller.phase=="sync" then return end
	if packet.token==nil or type(packet.rows)~="table" then return end
	local token=packet.token
	local changed=Seller.token~=nil and Seller.token~=token
	-- DonutMenu.draw tracks successive packet tokens. SmpClient passes packet.from
	-- to answersClosed. Never accept a change without the expected box contents.
	if changed then
		if Seller.retired[token] then return end
		if packet.from~=nil and packet.from~=Seller.token then return end
		if packet.from==nil and not (ui and ui.screen and ui.screen.donut and ui.screen.packet==packet) then return end
	end
	if Seller.phase=="confirming" then
		if not changed or not (ui and ui.screen and ui.screen.packet==packet) then return end
		for _,row in packet.rows do
			if type(row)~="table" or type(row[1])~="number" or row[1]<53 then return end
		end
		Seller.token=token
		Seller.phase,Seller.sentAt="sync",os.clock()
		Seller.close()
		return
	end
	if not changed then Seller.token=token end
	local items, staged, total, candidates={}, {}, {}, {}
	local boxCount=0
	for _,row in packet.rows do
		local slot=type(row)=="table" and row[1]
		if type(slot)~="number" or slot%1~=0 or slot<0 or slot>=90 or items[slot] then return Seller.fail("Продажа: неизвестная раскладка меню") end
		items[slot]=row
		local st=row[2]
		local id=type(st)=="table" and normId(st.id)
		local n=type(st)=="table" and st.count
		if slot<53 or (slot>=54 and id and Seller.budget[id]) then
			if not id or not Seller.budget[id] or type(n)~="number" or n%1~=0 or n<1 or n>99 or not Loot.allow(st,id) then
				if slot<53 then return Seller.fail("Продажа: неожиданный предмет в ящике") end
				continue
			end
			total[id]=(total[id] or 0)+n
			if slot<53 then
				staged[id]=(staged[id] or 0)+n
				boxCount+=1
			else
				table.insert(candidates,{slot=slot,id=id,n=n})
			end
		end
	end
	for id,n in total do
		if n>(Seller.bagBefore[id] or 0) or (staged[id] or 0)>Seller.budget[id] then return Seller.fail("Продажа: превышен лимит добычи "..id) end
	end
	if Seller.phase=="opening" then
		if boxCount>0 then return Seller.fail("В ящике уже есть предметы") end
		for id,n in Seller.budget do
			if (total[id] or 0)<n then
				Seller.note="Жду предмет в меню · "..id
				return
			end
		end
	end
	local pending=Seller.pending
	if pending then
		local row=items[pending.dest]
		local st=row and row[2]
		if type(st)~="table" or normId(st.id)~=pending.id or st.count~=pending.n then return end
		if (staged[pending.id] or 0)~=pending.expected then return Seller.fail("Продажа: перенос не совпал") end
		if items[pending.source] then return end
		if changed then
			Seller.retired[Seller.token]=true
			Seller.token=token
		end
		Seller.pending=nil
	elseif changed then return end
	-- Acknowledged staging must never change except for our own move.
	for id,n in Seller.staged do
		if (staged[id] or 0)<n then return Seller.fail("Продажа: предмет исчез из ящика") end
	end
	if not pending then
		for id,n in staged do
			if n~=(Seller.staged[id] or 0) then return Seller.fail("Продажа: посторонний перенос") end
		end
	else
		for id,n in staged do
			if id~=pending.id and n~=(Seller.staged[id] or 0) then return Seller.fail("Продажа: посторонний перенос") end
		end
	end
	Seller.staged=staged
	table.sort(candidates,Seller.order)
	local free
	for slot=0,52 do if not items[slot] then free=slot break end end
	for _,p in candidates do
		if free and p.n<=Seller.budget[p.id]-(staged[p.id] or 0) then
			Seller.pending={id=p.id,n=p.n,source=p.slot,dest=free,expected=(staged[p.id] or 0)+p.n}
			Seller.phase,Seller.sentAt="moving",os.clock()
			Seller.status("Перенос "..p.id.." ×"..p.n)
			local ok=pcall(function() EventRemote:FireServer("donutClick",token,p.slot,{drop=free}) end)
			if not ok then Seller.fail("Продажа: ошибка отправки переноса") end
			return
		end
	end
	if boxCount>0 then
		if Seller.required and (staged[CONFIG.Netherite.item] or 0)<CONFIG.SellNetheriteMinimum then
			return Seller.fail("Продажа отменена · в ящике меньше четырёх обломков")
		end
		for id,n in Seller.budget do
			if staged[id]~=n then return Seller.fail("Неполный перенос · "..id) end
		end
		if not items[53] then return Seller.fail("Продажа: нет кнопки подтверждения") end
		Seller.phase,Seller.sentAt="confirming",os.clock()
		Seller.status("Подтверждение "..boxCount.." стак(ов)")
		local ok=pcall(function() EventRemote:FireServer("donutClick",token,53,{}) end)
		if not ok then Seller.fail("Продажа: ошибка подтверждения") end
		return
	end
	Seller.fail("Продажа: нет доступных стак(ов) добычи в меню")
end

local function startSell(requireDebris,planned)
	local now=os.clock()
	if not EventRemote or not (ChatRemote or (uiValid(ui) and type(ui.submitChat)=="function")) then
		Seller.nextAttempt=now+CONFIG.SellFailCooldown
		Seller.status("Нет соединения с /sell; добыча продолжается")
		return false
	end
	local counts=Loot.snapshot()
	Seller.budget,Seller.bagBefore,Seller.staged={},{},{}
	forEachStack(function(_,id,st)
		if id then
			Seller.bagBefore[id]=(Seller.bagBefore[id] or 0)+st.count
			local surplus=Loot.available(id,counts)
			if surplus>=st.count and (Seller.cooldownUntil[id] or 0)<=now and Loot.allow(st,id) then Seller.budget[id]=surplus end
		end
	end,9,44)
	if planned then
		for id,n in Seller.budget do
			local allowed=planned[id]
			Seller.budget[id]=allowed and math.min(n,allowed) or nil
		end
	end
	if not next(Seller.budget) then return false end
	Seller.required=requireDebris
	if requireDebris and (Seller.budget[CONFIG.Netherite.item] or 0)<CONFIG.SellNetheriteMinimum then
		Seller.note="Жду доступный стак обломков"
		return false
	end
	Seller.retired={}
	Seller.before=counts
	Seller.token,Seller.pending,Seller.sawScreen=nil,nil,false
	Seller.phase,Seller.startedAt="opening",now
	Seller.nextAttempt=now+CONFIG.SellMinimumGap
	Seller.lateUntil=nil
	releaseKeys()
	Nav.clear()
	digReset()
	clearPath()
	Retry.clear()
	Seller.status("Открываю "..CONFIG.SellCommand)
	local ok=pcall(function()
		if uiValid(ui) and type(ui.submitChat)=="function" then ui:submitChat(CONFIG.SellCommand)
		else ChatRemote:FireServer(CONFIG.SellCommand) end
	end)
	if not ok then Seller.fail("Продажа: не удалось открыть меню") end
	return true
end

function Seller.event(kind,packet,sender)
	Retry.message(kind,packet,sender,os.clock())
	if Seller.phase=="idle" then return end
	if kind=="donutMenu" and type(packet)=="table" and packet.selling==true then
		local ok,err=pcall(handleMenu,packet)
		if not ok then Seller.fail("Ошибка меню: "..tostring(err)) end
	elseif kind=="donutClose" and Seller.phase~="opening" then
		if Seller.phase=="confirming" then Seller.phase,Seller.sentAt="sync",os.clock()
		elseif Seller.phase~="sync" then Seller.fail("Меню закрыто до подтверждения") end
	end
end

function Seller.refreshRemotes(now)
	if now-Seller.remoteAt<1 then return end
	Seller.remoteAt=now
	local folder=MC:FindFirstChild("SmpRemotes")
	if folder then
		Remotes=folder
		ChatRemote=folder:FindFirstChild("Chat")
		EventRemote=folder:FindFirstChild("Event")
	elseif Remotes then
		Remotes,ChatRemote,EventRemote=nil,nil,nil
	end
	if Seller.bound~=EventRemote then
		if Seller.connection then Seller.connection:Disconnect() Seller.connection=nil end
		Seller.bound=EventRemote
		if EventRemote and type(EventRemote.IsA)=="function" and EventRemote:IsA("RemoteEvent") then
			Seller.connection=EventRemote.OnClientEvent:Connect(Seller.event)
		end
	end
end
Seller.refreshRemotes(os.clock())

local function sellTick()
	local now=os.clock()
	Seller.refreshRemotes(now)
	if Seller.phase=="idle" then return end
	clearPath()
	releaseKeys()
	local screen=ui and ui.screen
	local packet=screen and screen.donut and screen.packet
	if type(packet)=="table" and packet.selling==true then
		Seller.sawScreen=true
		handleMenu(packet)
	elseif Seller.phase=="confirming" and Seller.sawScreen and not screen then
		Seller.phase,Seller.sentAt="sync",now
	end
	if Seller.phase=="sync" then
		local counts=Loot.snapshot()
		local sold,valid=0,true
		for id,n in Seller.staged do
			local left=counts[id] or 0
			if Seller.before[id]-left~=n or left<(Loot.reserve[id] or 0) then valid=false break end
			sold+=n
		end
		if valid and sold>0 and not screen and not menuIsOpen() then
			sellFinish("Продажа подтверждена: "..sold.." предметов",false)
		elseif now-Seller.sentAt>CONFIG.SellStepTimeout then
			Seller.fail("Продажа: без подтверждения инвентаря")
		end
		return
	end
	if Seller.phase=="opening" and now-Seller.startedAt>CONFIG.SellMenuTimeout then
		local reason=Seller.token~=nil and ("Нет полного списка · "..Seller.note) or "Меню /sell не открылось; добыча продолжается"
		Seller.fail(reason)
	elseif (Seller.phase=="moving" or Seller.phase=="confirming") and now-Seller.sentAt>CONFIG.SellStepTimeout then
		Seller.fail(Seller.phase=="moving" and "Продажа: сервер не принял перенос; возвращаюсь к копке" or "Продажа: сервер не подтвердил сделку")
	elseif now-Seller.startedAt>90 then
		Seller.fail("Продажа: истёк общий таймер")
	end
end

local function inEnd()
	return LP:GetAttribute("MC_Dimension") == (Dims and Dims.END or "minecraft:the_end")
end

local function sellCheck(now)
	if not Loot.previous or now<Loot.nextSell or now<(Seller.nextAttempt or 0) or InventoryClient.carried then return false end
	if not State.Sell then return false end
	local counts=Loot.snapshot()
	local requireDebris=(State.Netherite and inNether()) or (Loot.mode=="Netherite" and not State.Mine and not State.Chorus)
	if requireDebris then
		local have=Loot.available(CONFIG.Netherite.item,counts)
		if have<CONFIG.SellNetheriteMinimum then
			Seller.note=("Накопление обломков %d/%d"):format(have,CONFIG.SellNetheriteMinimum)
			return false
		end
	end
	-- Use the same largest-first order as the menu. Split a remaining mixed stack
	-- before /sell, even when other items already fit the budget.
	local eligible,remaining={},{}
	local room=false
	for i=9,44 do if not InventoryClient.slots[i] then room=true break end end
	forEachStack(function(slot,id,st)
		if not id or (Seller.cooldownUntil[id] or 0)>now or not Loot.allow(st,id) then return end
		local n=Loot.available(id,counts)
		if n<=0 then return end
		remaining[id]=n
		table.insert(eligible,{id=id,slot=slot,n=st.count})
	end,9,44)
	local planned,splitSlot,splitAmount={}
	table.sort(eligible,Seller.order)
	for _,p in eligible do
		if p.n<=remaining[p.id] then
			p.chosen=true
			remaining[p.id]-=p.n
			planned[p.id]=(planned[p.id] or 0)+p.n
		end
	end
	for _,p in eligible do
		local n=remaining[p.id]
		if not p.chosen and n>0 and n<p.n and (not splitSlot or p.id==CONFIG.Netherite.item) then
			splitSlot,splitAmount=p.slot,n
		end
	end
	if next(planned) and (not splitSlot or not room) and
		(not requireDebris or (planned[CONFIG.Netherite.item] or 0)>=CONFIG.SellNetheriteMinimum) then
		return startSell(requireDebris,planned)
	end
	if splitSlot and not room then
		Seller.note="Нужен свободный слот для разделения добычи"
		Loot.nextSell=now+3
		return false
	end
	if splitSlot then
		local st=InventoryClient.slots[splitSlot]
		releaseKeys()
		Nav.clear()
		Loot.nextSell=now+1.5
		if Loot.split(splitSlot,normId(st.id),splitAmount) then return true end
		if InventoryClient.carried then State.Sell=false refreshUi() setStatus("Продажа приостановлена: освободи курсор") end
		Loot.nextSell=now+5
		Seller.nextAttempt=now+CONFIG.SellFailCooldown
		return true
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
		if destroyed or not Panel.focused or Craft.abort or not State.Craft then error("Отменено", 0) end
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
local function statusOnce(text)
	if text ~= Panel.lastStatus then
		setStatus(text)
	end
end

local Miner = { target = nil, phase = "go", blacklist = {}, planFailed={}, goal = nil, got = 0 }
local Explore = {}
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

-- Направления по X/Z. Выбираем ось по начальному взгляду и сохраняем её после добычи.
function Explore.reset()
	Depth.reset()
	Explore.heading, Explore.goal, Explore.waitUntil = nil, nil, 0
	Explore.visits, Explore.edges, Explore.trail, Explore.serial = {}, {}, {}, 0
	Explore.last,Explore.manualHeading,Explore.axis = nil,nil,nil
	Explore.lastX,Explore.lastY,Explore.lastZ=nil,nil,nil
	Explore.loadKey,Explore.loadSince=nil,nil
	Miner.nearAt=0
	Miner.nearWorld=nil
	Miner.planFailed={}
end
Explore.reset()

function Explore.visit(x,y,z)
	local key = key3(x,y,z)
	if key == Explore.last then return end
	if Depth.active() and Explore.last and Explore.lastY==y and math.abs(x-Explore.lastX)+math.abs(z-Explore.lastZ)==1 then
		local row=Explore.edges[Explore.last] or {}
		Explore.edges[Explore.last]=row
		for i,d in HEADINGS do
			if x-Explore.lastX==d[1] and z-Explore.lastZ==d[2] then row[i]=(row[i] or 0)+1 break end
		end
	end
	Explore.last,Explore.lastX,Explore.lastY,Explore.lastZ=key,x,y,z
	Explore.serial += 1
	local limit=Depth.active() and 2048 or 512
	local i = (Explore.serial-1)%limit+1
	local old = Explore.trail[i]
	if old and Explore.visits[old] == Explore.serial-limit then
		Explore.visits[old], Explore.edges[old] = nil,nil
	end
	Explore.trail[i], Explore.visits[key] = key,Explore.serial
end

function Explore.clearCell(w,x,y,z,now)
	if Depth.active() then
		if not Depth.inRange(y) then return false,"unsafe" end
		for _,d in {{0,0},{1,0},{-1,0},{0,1},{0,-1}} do
			if not world_isLoaded(w,x+d[1],z+d[2]) then return false,"loading" end
		end
		if not Depth.covered(w,x,y,z) then return false,"unsafe" end
	end
	for h=0,1 do
		local cy=y+h
		if (Nav.blocked[key3(x,cy,z)] or 0)>now then return false,"blocked" end
		local cl=clsLive(w,x,cy,z)
		if band(cl,F_UNK+F_UNB+F_AVOID+F_HAZ+F_LIQ)~=0 or dangerNearLive(w,x,cy,z) then return false,"unsafe" end
		if band(cl,F_FALL)~=0 and not (State.Netherite and inNether() and Falling.shovelBlock(w:getBlock(x,cy,z))) then return false,"unsafe" end
	end
	local floorCl=clsLive(w,x,y-1,z)
	return solidFloor(floorCl) and band(floorCl,F_FALL)==0,"unsafe"
end

-- Keep going along the chosen axis, including cleared sections that lead to
-- fresh blocks. A visited edge alone must not force a turn after an ore detour.
function Explore.run(c,x,y,z,now,id,forced)
	local d=HEADINGS[id]
	local n,fresh,reason=0,0,nil
	for i=1,CONFIG.NetherForwardLook do
		local nx,nz=x+i*d[1],z+i*d[2]
		local ok,why=Explore.clearCell(c.world,nx,y,nz,now)
		if not ok then reason=why break end
		n=i
		if not Explore.visits[key3(nx,y,nz)] then fresh+=1 end
		-- We only need one bounded segment and evidence of fresh ground.
		if n>=CONFIG.NetherTunnel and (fresh>0 or forced) then break end
	end
	if n==0 or fresh==0 and not forced then return nil,0,reason end
	return math.min(n,CONFIG.NetherTunnel),fresh,reason
end

function Explore.waitLoad(x,y,z,now)
	local k=key3(x,y,z)
	if Explore.loadKey~=k then Explore.loadKey,Explore.loadSince=k,now end
	return now-Explore.loadSince<CONFIG.NetherLoadWait
end

function Explore.straight(c,x,y,z,now,forced)
	local axis=forced or Explore.axis or ((floor(c.yaw/90+.5)+1)%4+1)
	local n,_,reason=Explore.run(c,x,y,z,now,axis,forced~=nil)
	if n then Explore.axis=axis Explore.loadKey=nil return axis,n end
	local d=HEADINGS[axis]
	if reason=="loading" and Explore.waitLoad(x+d[1],y,z+d[2],now) then return nil,nil,"loading" end
	local best,len,fresh
	for _,off in {1,3,2} do
		local id=(axis-1+off)%4+1
		local side=HEADINGS[id]
		-- Backtracking through a visited corridor is handled by the frontier
		-- search; do not reverse all the way if a nearer fresh branch exists.
		if off==2 and Explore.visits[key3(x+side[1],y,z+side[2])] then continue end
		local l,f=Explore.run(c,x,y,z,now,id,false)
		if l and (not best or f>fresh or f==fresh and l>len) then best,len,fresh=id,l,f end
		if off==3 and best then break end
	end
	if best then Explore.axis=best Explore.loadKey=nil return best,len end
	return nil
end

function Explore.choose(c,x,y,z,now)
	local forced=Explore.manualHeading
	Explore.manualHeading=nil
	if State.Netherite and inNether() then return Explore.straight(c,x,y,z,now,forced) end
	local forward=forced or Explore.heading or ((floor((c.yaw or 0)/90+0.5)+1)%4+1)
	local best,score,length
	local key=key3(x,y,z)
	local used=Explore.edges[key] or {}
	Explore.edges[key]=used
	for _,offset in {0,1,3,2} do
		local id=(forward-1+offset)%4+1
		local d=HEADINGS[id]
		local n,fresh=0,0
		for i=1,CONFIG.TunnelLook do
			local nx,nz=x+i*d[1],z+i*d[2]
			if not Explore.clearCell(c.world,nx,y,nz,now) then break end
			n=i
			if not Explore.visits[key3(nx,y,nz)] then fresh+=1 end
		end
		if n==0 then continue end
		if forced and offset==0 then return id,n end
		local seen=Explore.visits[key3(x+d[1],y,z+d[2])]
		local value=n+fresh*2-(used[id] or 0)*80
		if offset==0 then value+=n>=3 and 48 or 1 end
		if offset==2 then value-=35 end
		if seen then value-=100+math.max(0,20-(Explore.serial-seen)) end
		if not best or value>score then best,score,length=id,value,n end
	end
	if not best then return nil end
	if (used[best] or 0)>=2 then
		Explore.edges[key]={}
		return nil
	end
	return best,length
end

function Explore.escape(c,x,y,z,now)
	local queue={{x=x,z=z}}
	local visited={[key3(x,y,z)]=true}
	local head=1
	while head<=#queue and head<=CONFIG.NetherEscapeNodes do
		local cur=queue[head]
		head+=1
		for i=1,4 do
			local id=((Explore.axis or 2)-1+({0,1,3,2})[i])%4+1
			local d=HEADINGS[id]
			local nx,nz=cur.x+d[1],cur.z+d[2]
			local k=key3(nx,y,nz)
			if visited[k] then continue end
			visited[k]=true
			if not Explore.clearCell(c.world,nx,y,nz,now) then continue end
			if not Explore.visits[k] then
				local rev={{x=nx,z=nz,from=cur}}
				local n=cur
				while n.from do rev[#rev+1]=n n=n.from end
				local path={}
				for j=#rev,1,-1 do
					local v=rev[j]
					local breaks={}
					for dy=1,0,-1 do
						if not isPassable(clsLive(c.world,v.x,y+dy,v.z)) then breaks[#breaks+1]={v.x,y+dy,v.z} end
					end
					path[#path+1]={x=v.x,y=y,z=v.z,sx=v.from.x,sy=y,sz=v.from.z,kind="walk",breaks=breaks}
				end
				return id,path
			end
			if #queue<CONFIG.NetherEscapeNodes and isPassable(clsLive(c.world,nx,y,nz)) and isPassable(clsLive(c.world,nx,y+1,nz)) then
				queue[#queue+1]={x=nx,z=nz,from=cur}
			end
		end
	end
	return nil
end

function Explore.append(w,path,x,y,z,id,n)
	local d=HEADINGS[id]
	for i=1,n do
		local nx,nz=x+d[1]*i,z+d[2]*i
		local breaks={}
		for j=1,0,-1 do
			if not isPassable(clsLive(w,nx,y+j,nz)) then breaks[#breaks+1]={nx,y+j,nz} end
		end
		path[#path+1]={x=nx,y=y,z=nz,sx=nx-d[1],sy=y,sz=nz-d[2],kind="walk",breaks=breaks}
	end
end

function Explore.vertical(c,x,y,z,now)
	local goal={verticalExplore=true,tool="pickaxe",label="Новый уровень",range=8,maxNodes=CONFIG.NetherVerticalNodes}
	local visited=table.clone(Explore.visits)
	goal.test=function(a,b,d,read)
		if b==y or not Depth.inRange(b) or visited[key3(a,b,d)] then return false end
		if not Depth.stand(read or function(i,j,k) return clsLive(c.world,i,j,k) end,a,b,d) then return false end
		for _,h in HEADINGS do
			if not visited[key3(a+h[1],b,d+h[2])] and Explore.clearCell(c.world,a+h[1],b,d+h[2],os.clock()) then return true end
		end
		return false
	end
	Explore.goal=goal
	Nav.setGoal(goal)
	statusOnce("Тупик · ищу безопасный соседний уровень")
	return true
end

function Explore.next(c,now)
	local x,y,z=curCell(c)
	Explore.visit(x,y,z)
	local id,n,why=Explore.choose(c,x,y,z,now)
	local path
	local nether=State.Netherite and inNether()
	if why=="loading" then return false,why end
	if not id and nether then
		id,path=Explore.escape(c,x,y,z,now)
		if id then Explore.axis=id end
	end
	if not id then
		if nether then return Explore.vertical(c,x,y,z,now) end
		return false
	end
	if not path then
		path={}
		if nether then Explore.append(c.world,path,x,y,z,id,math.min(n,CONFIG.NetherTunnel))
		else
			local d=HEADINGS[id]
			for i=1,math.min(n,CONFIG.TunnelStep) do
				local nx,nz=x+d[1]*i,z+d[2]*i
				if i>1 and Explore.visits[key3(nx,y,nz)] then break end
				Explore.append(c.world,path,nx-d[1],y,nz-d[2],id,1)
			end
		end
	end
	local goal={tunnel=true,tool="pickaxe",axis=id,dest=path[#path]}
	goal.test=function(a,b,k) local dest=goal.dest return a==dest.x and b==dest.y and k==dest.z end
	Explore.heading,Explore.goal=id,goal
	Nav.setGoal(goal)
	Nav.path,Nav.i,Nav.stepAt=path,1,now
	local used=Explore.edges[Explore.last]
	if not nether then used[id]=(used[id] or 0)+1 end
	statusOnce((State.Netherite and Miner.hazardAt and now-Miner.hazardAt<1 and "Опасные обломки · обход  " or "Тоннель  ·  ")..({"+X","+Z","−X","−Z"})[id].."  ·  Y "..y)
	return true
end

local function dropTarget(blacklistSecs)
	if Miner.target and blacklistSecs then
		Miner.blacklist[key3(Miner.target.x, Miner.target.y, Miner.target.z)] = os.clock() + blacklistSecs
	end
	Miner.target, Miner.goal, Miner.phase, Miner.pickupAt, Miner.unloadedAt = nil, nil, "go", nil,nil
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
function Miner.nearDebris(c,now)
	local x,y,z=curCell(c)
	local key=key3(x,y,z)
	if Miner.nearWorld~=c.world or Miner.nearCell~=key or now>=(Miner.nearAt or 0) then
		Miner.nearWorld,Miner.nearCell,Miner.nearAt=c.world,key,now+CONFIG.NetherNearInterval
		local found={}
		local r=CONFIG.NetherNearRadius
		for dx=-r,r do
			for dz=-r,r do
				local ax,az=x+dx,z+dz
				if not world_isLoaded(c.world,ax,az) then continue end
				for dy=-r,r do
					local ay=y+dy
					if math.abs(dx)+math.abs(dy)+math.abs(dz)>r or not Depth.inRange(ay) then continue end
					local id=c.world:getBlock(ax,ay,az)
					if DebrisSet[id] then
						found[#found+1]={x=ax,y=ay,z=az,k="debris",id=id}
					end
				end
			end
		end
		Miner.nearFound=found
	end
	return Miner.nearFound or {}
end
function Miner.oreAllowed(c,o)
	return Depth.inRange(o.y)
end
function Miner.chooseDebris(c,now,nearOnly)
	local ex,ey,ez=c:eyePos()
	local x,y,z=curCell(c)
	local best,score
	local read=function(a,b,d) return clsLive(c.world,a,b,d) end
	local function consider(found)
		for _,o in found do
			if o.k~="debris" or not stillBlock(c,o,DebrisSet) or not Miner.oreAllowed(c,o) then continue end
			local key=key3(o.x,o.y,o.z)
			local reachable=Depth.stand(read,x,y,z) and Depth.oreReach(read,x,y,z,o.x,o.y,o.z)
			local failed=Miner.planFailed[key]
			if listed(Miner.blacklist,o,now) then
				-- A failed route does not condemn newly reachable ore when a tunnel opens nearby.
				if not (failed and reachable) then continue end
			end
			if failed and (reachable or failed<=now) then Miner.planFailed[key]=nil Miner.blacklist[key]=nil end
			if nearOnly and not reachable then continue end
			if dangerNearLive(c.world,o.x,o.y,o.z) then
				Miner.hazardAt=now
				Miner.planFailed[key]=nil
				Miner.blacklist[key]=now+1
				continue
			end
			local d=(o.x+.5-ex)^2+(o.y+.5-ey)^2+(o.z+.5-ez)^2
			if reachable then d-=CONFIG.Radius^2 end
			if not score or d<score then best,score=o,d end
		end
	end
	consider(Miner.nearDebris(c,now))
	if not nearOnly then consider(Scanner.found) end
	return best
end
local function pickTarget(c, now, kind)
	if kind=="debris" and Depth.active() then return Miner.chooseDebris(c,now,false) end
	for _, o in Scanner.found do
		if o.k == kind and not listed(Miner.blacklist, o, now) and stillBlock(c,o,targetSet(kind)) then
			if kind~="chorus" and dangerNearLive(c.world,o.x,o.y,o.z) then
				if kind=="debris" then
					Miner.hazardAt=now
					Miner.blacklist[key3(o.x,o.y,o.z)]=now+0.6
				else Miner.blacklist[key3(o.x,o.y,o.z)]=now+15 end
				continue
			end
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
		if kind=="debris" then
			Scanner.lastStart=-math.huge
			Miner.nearAt=0
			if countItem(CONFIG.Netherite.item)>(Miner.before or math.huge) then
				dropTarget(nil)
				return
			end
		end
		Miner.phase, Miner.pickupAt = "pickup", nil
		digReset()
		setAttack(false)
		local px,py,pz=curCell(c)
		local stay=kind=="debris" and not Depth.covered(c.world,t.x,t.y,t.z) and not Depth.covered(c.world,t.x,t.y-1,t.z)
		Nav.setGoal({
			test=function(x,y,z)
				if stay then return x==px and y==py and z==pz end
				return x==t.x and (y==t.y or kind=="debris" and y==t.y-1) and z==t.z
			end,
			hx=stay and px or t.x,hy=stay and py or t.y,hz=stay and pz or t.z,maxNodes=800,tool=tool,label="подбор",
		})
	end
	if kind=="debris" and Miner.target and not world_isLoaded(c.world,Miner.target.x,Miner.target.z) then
		Miner.unloadedAt=Miner.unloadedAt or now
		releaseKeys()
		if now-Miner.unloadedAt<2 then return true end
		dropTarget(CONFIG.NetherRetry)
	end
	Miner.unloadedAt=nil
	if Miner.target and not stillBlock(c, Miner.target, set) and Miner.phase ~= "pickup" then
		if kind=="chorus" and Miner.phase=="break" and world_isLoaded(c.world,Miner.target.x,Miner.target.z) then
			Chorus.begin(Miner.target,now)
			return true
		end
		if (kind=="debris" or kind=="ore") and (Miner.phase=="break" or kind=="debris" and Miner.phase=="go")
			and world_isLoaded(c.world,Miner.target.x,Miner.target.z) and isPassable(clsLive(c.world,Miner.target.x,Miner.target.y,Miner.target.z)) then
			beginPickup(Miner.target)
			return true
		end
		dropTarget(nil) -- блок уже сломан или исчез
	end
	if kind=="debris" and Miner.target and Miner.phase=="go" and not Retry.last and not Retry.waiting and not Dig.key then
		local near=Miner.chooseDebris(c,now,true)
		if near and (not Miner.goal or not Miner.goal(curCell(c))) and key3(near.x,near.y,near.z)~=key3(Miner.target.x,Miner.target.y,Miner.target.z) then
			releaseKeys() dropTarget(nil)
		end
	end
	if not Miner.target then
		local o = pickTarget(c, now, kind)
		if not o then
			return false
		end
		releaseKeys()
		digReset()
		Miner.target, Miner.phase = o, "go"
		if kind=="debris" then Miner.planFailed[key3(o.x,o.y,o.z)]=nil end
		Miner.before=kind=="debris" and countItem(CONFIG.Netherite.item) or nil
		Miner.nearest, Miner.lastCloser = math.huge, now
		if kind=="debris" then
			Miner.goal=function(x,y,z,read) return Depth.oreReach(read or function(a,b,d) return clsLive(c.world,a,b,d) end,x,y,z,o.x,o.y,o.z) end
		else Miner.goal=adjacentGoalTest(o.x,o.y,o.z) end
		Nav.setGoal({
			test = Miner.goal, hx = o.x, hy = o.y, hz = o.z, tool = tool, label = kind, walkOnly = kind=="chorus",ore=kind=="debris" and o or nil,
		})
		statusOnce(("цель: %s (%d, %d, %d)"):format(kind == "ore" and "алмазная руда" or (kind=="debris" and "древние обломки" or "хорус"), o.x, o.y, o.z))
	end
	local t = Miner.target
	if kind=="debris" and Depth.active() and Miner.phase~="pickup" and (not Depth.safe(c) or not Miner.oreAllowed(c,t)) then
		releaseKeys()
		dropTarget(CONFIG.NetherRetry)
		return true
	end
	if Miner.phase == "go" then
		if kind~="chorus" then
			local x,y,z=curCell(c)
			local d=math.abs(x-t.x)+math.abs(y-t.y)+math.abs(z-t.z)
			if d<Miner.nearest then
				Miner.nearest,Miner.lastCloser=d,now
			elseif now-Miner.lastCloser>CONFIG.IdleReroute then
				releaseKeys()
				dropTarget(kind=="debris" and CONFIG.NetherRetry or CONFIG.BlockedTtl)
				return true
			end
		end
		if Nav.goal == nil then
			Nav.setGoal({ test = Miner.goal, hx = t.x, hy = t.y, hz = t.z, tool = tool, label = kind, walkOnly = kind=="chorus",ore=kind=="debris" and t or nil })
		end
		local r = navTick(c, dt, now)
		if r == "arrived" then
			Miner.phase = "break"
			digReset()
		elseif r == "failed" then
			statusOnce("нет безопасного пути к цели, беру другую")
			if kind=="debris" then
				local key=key3(t.x,t.y,t.z)
				Miner.planFailed[key]=now+CONFIG.NetherRetry
			end
			dropTarget(kind=="debris" and CONFIG.NetherRetry or 120)
		end
		return true
	elseif Miner.phase == "break" then
		if kind=="debris" and not Depth.canDig(c,t.x,t.y,t.z) then
			releaseKeys()
			Miner.phase="go"
			Nav.setGoal({test=Miner.goal,hx=t.x,hy=t.y,hz=t.z,tool=tool,label=kind,ore=t})
			return true
		end
		if kind=="debris" and State.Path then
			if not Render.route and Nav.goal then
				local x,y,z=curCell(c)
				drawPath({},1,x,y,z,Nav.goal)
			end
			Render.drawAt=now
		end
		Dig.tool = tool
		local r = digCell(c, dt, t.x, t.y, t.z)
		if r == "done" then
			Miner.got += 1
			if kind=="chorus" then Chorus.begin(t,now) return true end
			beginPickup(t)
		elseif r == "unsafe" or r == "stalled" then
			statusOnce("не могу сломать блок (" .. r .. "), беру другую цель")
			dropTarget(kind=="debris" and CONFIG.NetherRetry or 180)
		end
		return true
	else
		-- pickup: заходим в клетку, чтобы подобрать выпавшее
		if kind=="debris" and countItem(CONFIG.Netherite.item)>(Miner.before or math.huge) then
			releaseKeys()
			dropTarget(nil)
			return true
		end
		local r = navTick(c, dt, now)
		if r=="arrived" and (kind=="debris" or kind=="ore") then
			Miner.pickupAt=Miner.pickupAt or now
			releaseKeys()
			if now-Miner.pickupAt<1.2 then return true end
		end
		if r == "arrived" or r == "failed" or r == "idle" then
			dropTarget(nil)
			if kind~="debris" then Miner.blacklist[key3(t.x, t.y, t.z)] = now + 30 end
		end
		return true
	end
end

local function exploreTick(c, dt, now)
	local x,y,z=curCell(c)
	if not world_isLoaded(c.world,x,z) then releaseKeys() clearPath() statusOnce("Текущий чанк не загружен · жду") return end
	if not Explore.goal or Nav.goal~=Explore.goal then
		if now<Explore.waitUntil then releaseKeys() return end
		local ok,why=Explore.next(c,now)
		if not ok then
			clearPath()
			releaseKeys()
			Explore.waitUntil=now+(Depth.active() and .3 or 1.5)
			statusOnce(why=="loading" and "Тоннель · жду загрузку чанка" or "Нет безопасного прохода · пауза")
			return
		end
	end
	if Explore.goal.verticalExplore then
		local result=navTick(c,dt,now)
		if result=="arrived" or result=="failed" then
			releaseKeys() digReset() Nav.clear() Explore.goal=nil
			Explore.waitUntil=now+(result=="failed" and .65 or 0)
		end
		return
	end
	local step=Nav.path and Nav.path[Nav.i]
	if step then
		local ok,why=Explore.clearCell(c.world,step.x,step.y,step.z,now)
		if not ok then
			if Depth.active() and why=="loading" and Explore.waitLoad(step.x,step.y,step.z,now) then
				releaseKeys()
				Nav.stepAt,Nav.moveAt=now,now
				if Render.route then Render.drawAt=now end
				statusOnce("Тоннель · жду загрузку чанка")
				return
			end
			Nav.blockCell(step.x,step.y,step.z)
			Nav.path=nil
		else Explore.loadKey=nil end
	end
	if step and y==step.y then Explore.visit(x,y,z) end
	local result=Nav.path and navTick(c,dt,now) or "failed"
	if result=="arrived" or result=="failed" or not Nav.path then
		if result~="arrived" and step and not (x==step.x and y==step.y and z==step.z) and Nav.invalidReason~="desync" then
			if not Depth.active() or not Nav.blocked[key3(step.x,step.y,step.z)] then Nav.blockCell(step.x,step.y,step.z) end
		end
		releaseKeys()
		digReset()
		Nav.clear()
		Explore.goal=nil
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
		clearPath()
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

-- InventoryClient.click(slot, hotbarIndex, 2): normal hotbar swap.
-- Move only to a free slot or replace a weaker pickaxe; never discard an item.
function Miner.prepareNetherPick(now)
	if not InventoryClient.ready or InventoryClient.carried or InventoryClient.mode=="spectator"
		or menuIsOpen() or (ui and (ui.screen or ui.container)) then return false,"Жду свободный инвентарь" end
	local src,tier=bestTool("pickaxe",9,35)
	if not src or tier<CONFIG.Netherite.tier then return false,nil end
	if now<(Miner.pickRetryAt or 0) then return false,"Жду подтверждение выбора кирки" end
	local dest
	for i=36,44 do if not InventoryClient.slots[i] then dest=i break end end
	if not dest then
		for i=36,44 do
			local st=InventoryClient.slots[i]
			local t=st and toolTier(normId(st.id),"pickaxe") or 0
			if t>0 and t<tier then dest=i break end
		end
	end
	if not dest then return false,"Освободи слот хотбара для алмазной/незеритовой кирки" end
	local folder=MC:FindFirstChild("Remotes")
	if not folder or not folder:FindFirstChild("InvClick") then return false,"Жду Remotes.InvClick" end
	Miner.pickRetryAt=now+2
	local expected=normId(InventoryClient.slots[src].id)
	local ok=pcall(InventoryClient.click,InventoryClient,src,dest-36,2)
	local st=InventoryClient.slots[dest]
	if not ok or not st or normId(st.id)~=expected or toolTier(expected,"pickaxe")<CONFIG.Netherite.tier then
		return false,"Перенос кирки не подтверждён"
	end
	selectSlotIndex(dest)
	return true,"Кирка перенесена в хотбар · жду следующий кадр"
end

function Depth.tick(c,dt,now)
	local x,y,z=curCell(c)
	if Depth.ready(c) then
		if Depth.goal or Depth.world then
			Depth.reset()
			Retry.clear()
			dropTarget(nil)
			Explore.goal=nil
			Scanner.lastStart=-math.huge
		end
		Depth.enrolled=c.world
		return false
	end
	local relocated=Depth.x and ((x-Depth.x)^2+(y-Depth.y)^2+(z-Depth.z)^2>64)
	if Depth.world~=c.world or relocated then
		Depth.reset()
		Depth.world=c.world
		Depth.originY=y
		Depth.originCovered=Depth.covered(c.world,x,y,z)
		Retry.clear()
		dropTarget(nil)
		Explore.goal=nil
	elseif Depth.covered(c.world,x,y,z) then
		Depth.originCovered=true
	end
	Depth.x,Depth.y,Depth.z=x,y,z
	Depth.visit(x,y,z)
	if not world_isLoaded(c.world,x,z) then
		releaseKeys()
		statusOnce("Y=0–25 · жду загрузку чанка")
		return true
	end
	if now<Depth.wait then releaseKeys() return true end
	if Nav.goal~=Depth.goal or not Depth.goal then
		releaseKeys()
		digReset()
		local cfg=CONFIG.Netherite
		local idx=math.min(Depth.attempt,#cfg.depthRanges)
		Depth.goal={depthTransfer=true,label="Y=0–25",tool="pickaxe",range=cfg.depthRanges[idx],maxNodes=cfg.depthNodes[idx],
			test=function(a,b,d,read) return Depth.inRange(b) and Depth.roof(read or function(i,j,k) return clsLive(c.world,i,j,k) end,a,b,d) end}
		Nav.setGoal(Depth.goal)
		statusOnce(("Y %d → 0–25 · ищу закрытый проход (%d бл.)"):format(y,cfg.depthRanges[idx]))
	end
	local result=navTick(c,dt,now)
	if result=="arrived" or result=="failed" or (result=="planning" and not Nav.path and not Nav.plan and Nav.i>1) then
		releaseKeys()
		Nav.clear()
		digReset()
		Depth.goal=nil
		Depth.attempt=result=="arrived" and 1 or math.min(Depth.attempt+1,#CONFIG.Netherite.depthRanges)
		Depth.wait=now+(result=="arrived" and 0 or .35)
	end
	return true
end

local function netheriteTick(c,dt,now)
	if not inNether() then
		if Miner.target and Miner.target.k=="debris" then dropTarget(nil) end
		releaseKeys()
		statusOnce("Авто-незерит: нужно быть в Незере")
		return
	end
	local slot,tier=bestTool("pickaxe")
	if tier<CONFIG.Netherite.tier then
		dropTarget(nil)
		Explore.goal=nil
		releaseKeys()
		local _,note=Miner.prepareNetherPick(now)
		if note then statusOnce("Авто-незерит: "..note) return end
		local owned=pickTierOwned()
		statusOnce(owned>=CONFIG.Netherite.tier and "Авто-незерит: перенеси кирку из второй руки в хотбар" or "Авто-незерит: нужна алмазная или незеритовая кирка")
		return
	end
	local x,_,z=curCell(c)
	if not world_isLoaded(c.world,x,z) then releaseKeys() statusOnce("Текущий чанк не загружен · жду") return end
	if Depth.needsEntry(c) or Depth.goal then
		if Depth.tick(c,dt,now) then return end
	end
	Explore.visit(curCell(c))
	-- digCell owns tool selection; selecting the pickaxe here interrupts the shovel every frame.
	if not Explore.axis then Explore.axis=((floor(c.yaw/90+.5)+1)%4+1) end
	if harvestTick(c,dt,now,"debris","pickaxe") then
		Explore.goal=nil
	else
		exploreTick(c,dt,now)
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
	Flight.actionText=Flight.wings and "Ракета ↑ (−1)" or ("Скорость ×%g"):format(Flight.speeds[Flight.index])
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
	Flight.level,Flight.vx,Flight.vz,Flight.vertical=nil,nil,nil,nil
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
-- Controller.frame: 0.05 с за шаг. +Y вверх, yaw задан в градусах, 0 смотрит в +Z.
-- Ограничения ускорения и отклик по высоте — локальные настройки LUCID.
function Flight.hover(sim,yaw,f,s,h,scale)
	local speed=CONFIG.FlyBlocksPerSecond*0.05*scale
	local angle=math.rad(yaw)
	local sn,cs=math.sin(angle),math.cos(angle)
	local unit=speed/math.max(1,math.sqrt(f*f+s*s+h*h))
	local dx,dz=(-s*cs-f*sn)*unit,(f*cs-s*sn)*unit
	local k=(f==0 and s==0) and 0.68 or 0.38
	local vx=(Flight.vx or 0)*(1-k)+dx*k
	local vz=(Flight.vz or 0)*(1-k)+dz*k
	if math.abs(vx)<0.001 then vx=0 end
	if math.abs(vz)<0.001 then vz=0 end
	Flight.vx,Flight.vz=vx,vz
	-- При отпускании вертикали держим достигнутую высоту, без накопления
	-- смещения от упора в потолок или внешнего переноса.
	local y=sim.y
	if h~=0 or Flight.vertical or not Flight.level or math.abs(y-Flight.level)>0.75 then Flight.level=y end
	Flight.vertical=h~=0
	local vy=h~=0 and h*unit or math.clamp((Flight.level-y)*0.45,-speed,speed)
	return vx,vy,vz
end

function Flight.input(c,input)
	Gaze.guard(c,input)
	if Panel.digAim then
		local ok,why=pcall(Dig.sync,c,input)
		if not ok then setAttack(false) Panel.guard("Netherite ray",function() error(why) end) end
	end
	if not State.Fly or c~=ctl or c.sim~=Flight.sim then return end
	if not Panel.focused and not Flight.localMode then return end
	if Flight.wings then return Flight.wingInput(c,input) end
	if Flight.localMode then
		if c.frozen or c.vehicle or c.sleepYaw or c.sim.swimming or c.sim.mayfly then return end
		local blocked=not Panel.focused or c.uiBlocked or menuIsOpen() or (ui and ui.screen) or UserInputService:GetFocusedTextBox()~=nil
		local f=not blocked and input.forward or 0
		local s=not blocked and input.strafe or 0
		local up=not blocked and input.jump and not c.autoJumped
		local down=not blocked and input.sneak
		if blocked then Flight.vx,Flight.vz=0,0 end
		c.sim.vx,c.sim.vy,c.sim.vz=Flight.hover(c.sim,c.yaw,f,s,(up and 1 or 0)-(down and 1 or 0),Flight.speeds[Flight.index])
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

function Retry.confirm(c,dt,now)
	local p=Retry.last
	if not p or Retry.waiting or not Farm.active or p.world~=c.world or not State[p.mode] then return false end
	if not isPassable(clsLive(c.world,p.x,p.y,p.z)) then
		if p.empty and p.mode=="Netherite" and (p.falling or band(clsLive(c.world,p.x,p.y,p.z),F_FALL)~=0) then
			-- A new gravel block can land in exactly the same voxel; start digging it normally.
			Retry.last=nil
			digReset()
			return false
		end
		if p.empty and world_isLoaded(c.world,p.x,p.z) and c.world:getBlock(p.x,p.y,p.z)==p.id then
			if p.mode=="Netherite" and not Depth.canDig(c,p.x,p.y,p.z) then Retry.last=nil return false end
			p.empty=nil
			Retry.wait(p,now,0,"block")
			return true
		end
		if now-p.at>2.5 then Retry.last=nil end
		return false
	end
	p.empty=(p.empty or 0)+dt
	if p.empty<(p.mode=="Netherite" and p.falling and CONFIG.GravelSettleSec or (p.mode=="Netherite" and not DebrisSet[p.id] and 0.12 or 0.20)) then
		releaseKeys()
		if p.mode=="Netherite" and Render.route then Render.drawAt=now else clearPath() end
		Nav.stepAt,Nav.moveAt=now,now
		return true
	end
	Retry.last=nil
	return false
end

function Retry.tick(c,dt,now)
	local p=Retry.waiting
	if not p then return false end
	if p.world~=c.world or not State[p.mode] or State.Fly or (p.mode=="Netherite" and not inNether()) then
		Retry.clear()
		return false
	end
	Nav.stepAt,Nav.moveAt,Miner.lastCloser=now,now,now
	if p.mode=="Netherite" and Render.route then Render.drawAt=now else clearPath() end
	if c.frozen or c.uiBlocked or menuIsOpen() or (ui and ui.screen) or UserInputService:GetFocusedTextBox()
		or Seller.phase~="idle" or Craft.running then
		releaseKeys()
		statusOnce("Копка приостановлена: игра или меню блокирует ввод")
		return true
	end
	if now<Retry.untilAt then
		releaseKeys()
		statusOnce((Retry.reason=="loading" and "Загрузка участка" or "Блок не сломан · повтор").."  ·  "..math.ceil(Retry.untilAt-now).." с")
		return true
	end
	local function reroute()
		Nav.blockCell(p.x,p.y,p.z)
		Retry.clear()
		releaseKeys()
		dropTarget(p.mode=="Netherite" and CONFIG.NetherRetry or 30)
		Explore.goal=nil
		setStatus("Участок не отвечает · выбираю другой проход")
		return true
	end
	local maxRounds=p.mode=="Netherite" and Retry.reason=="block" and 2 or Retry.maxRounds
	if (Retry.rounds or 0)>maxRounds then return reroute() end
	if not world_isLoaded(c.world,p.x,p.z) then
		if Retry.rounds>=Retry.maxRounds then return reroute() end
		Retry.wait(p,now)
		return true
	end
	local cl=clsLive(c.world,p.x,p.y,p.z)
	if p.mode=="Netherite" and (not Depth.canDig(c,p.x,p.y,p.z) or c.world:getBlock(p.x,p.y,p.z)~=p.id and Falling.shovelBlock(c.world:getBlock(p.x,p.y,p.z))) then
		Retry.clear() digReset() releaseKeys() return false
	end
	local _,tier=bestTool("pickaxe")
	if isPassable(cl) then
		releaseKeys()
		digReset()
		Retry.clear()
		setStatus("Проход свободен")
		return false
	end
	if tier<(p.mode=="Mine" and CONFIG.NeedPickTier or CONFIG.Netherite.tier)
		or (p.mode=="Netherite" and not Depth.canDig(c,p.x,p.y,p.z))
		or c.world:getBlock(p.x,p.y,p.z)~=p.id or dangerNearLive(c.world,p.x,p.y,p.z)
		or (c.sim.x-p.x-.5)^2+(c.sim.y-p.y)^2+(c.sim.z-p.z-.5)^2>25 then return reroute() end
	if Retry.countdown~=0 then
		setStatus("Повторная копка  ·  "..Retry.rounds.."/"..Retry.maxRounds)
		Retry.countdown=0
	end
	releaseMove()
	Dig.tool="pickaxe"
	local result=digCell(c,dt,p.x,p.y,p.z)
	if Retry.last and Retry.last~=p then return reroute() end
	if result=="digging" and Dig.attempt>0 then
		if Retry.rounds>=maxRounds then return reroute() end
		if Retry.reason=="loading" then Retry.wait(p,now) else Retry.wait(p,now,p.mode=="Netherite" and CONFIG.NetherBlockRetry or 1,"block") end
	elseif result=="stalled" or result=="unsafe" then return reroute() end
	return true
end

local Eat={nextAt=0}
function Eat.stop()
	if not Eat.active then return end
	key("key.use",false)
	if Eat.oldSlot and ctl and ctl.world==Eat.world and selectedHotbarSlot()==Eat.slot then selectSlotIndex(Eat.oldSlot) end
	Eat.active,Eat.world,Eat.slot,Eat.oldSlot=nil,nil,nil,nil
	Eat.nextAt=os.clock()+0.5
end
function Eat.food(s)
	if not s or not FoodRules or type(FoodRules.food)~="function" then return nil end
	local ok,f=pcall(FoodRules.food,s)
	if not ok or type(f)~="table" or type(f.n)~="number" or f.n<=0 or f.teleport or f.potion or f.hook or f.always or f.effects and next(f.effects) then return nil end
	return f
end
function Eat.tick(c,now,urgent)
	local blocked=not (State.Eat or urgent) or not Panel.focused or State.Fly or c.frozen or c.uiBlocked or not interValid(inter) or inter.enabled==false or menuIsOpen() or (ui and (ui.screen or ui.container or ui.chat and ui.chat.isOpen)) or UserInputService:GetFocusedTextBox() or InventoryClient.carried or Craft.running or Seller.phase~="idle" or (not urgent and #Threats.list>0) or LP:GetAttribute("MC_Dead")==true
	local ok,hp=pcall(function() return OwnData and OwnData.get("MC_Food") end)
	if blocked or not ok or type(hp)~="number" or hp<0 or hp>20 then Eat.stop() return false end
	if Eat.active then
		if hp>=20 or now>=Eat.deadline or Eat.world~=c.world or selectedHotbarSlot()~=Eat.slot or not Eat.food(InventoryClient.slots[Eat.slot]) then Eat.stop() return false end
		if hp>Eat.lastFood then Eat.deadline=now+7 Eat.lastFood=hp end
		releaseKeys()
		Nav.stepAt,Nav.moveAt,Miner.lastCloser=now,now,now
		key("key.use",true)
		return true
	end
	if hp>=20 or (not urgent and hp>10) or now<Eat.nextAt or not InventoryClient.ready then return false end
	local best,quality
	for i=9,44 do
		local f=Eat.food(InventoryClient.slots[i])
		if f then
			local score=f.n+(i>=36 and 20 or 0)
			if not best or score>quality then best,quality=i,score end
		end
	end
	if not best then Eat.nextAt=now+3 statusOnce("Auto Eat: нет подходящей еды") return false end
	local old=selectedHotbarSlot()
	if not old or inter.rightHeld then return false end
	releaseKeys()
	if best<36 then
		local bar=old
		for i=36,44 do if not InventoryClient.slots[i] then bar=i break end end
		local id=normId(InventoryClient.slots[best].id)
		InventoryClient:click(best,bar-36,2)
		if not Eat.food(InventoryClient.slots[bar]) or normId(InventoryClient.slots[bar].id)~=id then Eat.nextAt=now+3 return false end
		best=bar
	end
	selectSlotIndex(best)
	if selectedHotbarSlot()~=best then Eat.nextAt=now+2 return false end
	Eat.active,Eat.world,Eat.slot,Eat.oldSlot=true,c.world,best,old
	Eat.lastFood,Eat.deadline=hp,now+7
	setStatus("Auto Eat · голод "..hp.."/20")
	key("key.use",true)
	return true
end

if InventoryClient.changed then
	track(InventoryClient.changed:Connect(function()
		Loot.observe(Farm.active~=nil and not Eat.active and not Craft.running and Panel.focused or State.Chorus and not Craft.running and Panel.focused and ctl~=nil and inEnd() and not Eat.active)
	end))
end
-- Dump_121052588875852: PlayerPhysics.isInLava(), Survival.Inventory.click, InventoryClient.click.
local Rescue={nextSwap=0}
function Rescue.reset()
	if Rescue.active then releaseKeys() end
	Rescue.active,Rescue.dir,Rescue.cell,Rescue.progress=nil,nil,nil,nil
end
function Rescue.inLava(c)
	if type(c.sim.isInLava)=="function" then
		local ok,wet=pcall(c.sim.isInLava,c.sim)
		if ok and wet then return true end
	end
	local x,y,z=curCell(c)
	return band(clsLive(c.world,x,y,z),F_LAVA)~=0 or band(clsLive(c.world,x,y+1,z),F_LAVA)~=0
end
function Rescue.canAct(c)
	return not destroyed and Panel.focused and c==ctl and not State.Fly
		and not (c.frozen or c.uiBlocked or c.vehicle or c.sleepYaw or menuIsOpen() or InventoryClient.carried)
		and not (ui and (ui.screen or ui.container or ui.chat and ui.chat.isOpen))
		and not UserInputService:GetFocusedTextBox() and interValid(inter) and inter.enabled~=false
		and LP:GetAttribute("MC_Dead")~=true and InventoryClient.mode~="spectator"
		and InventoryClient.ready and type(InventoryClient.slots)=="table"
		and not Craft.running and Seller.phase=="idle"
end
function Rescue.ready(c)
	return State.AntiDie and Rescue.canAct(c)
end
function Rescue.restock(c,now)
	if now<Rescue.nextSwap or not InventoryClient.ready then return false end
	local cfg,slots=CONFIG.Rescue,InventoryClient.slots
	if type(slots)~="table" then return false end
	local function isTotem(s)
		return type(s)=="table" and normId(s.id)==cfg.totem and type(s.count)=="number" and s.count>0
	end
	local hand=slots[cfg.offhand]
	if hand and (type(hand)~="table" or hand.count~=0) then return false end
	for i=9,44 do
		if not isTotem(slots[i]) then continue end
		if not (State.AntiDie or State.AutoTotem) or not Rescue.canAct(c) then return false end
		Rescue.nextSwap=now+.45
		local ok=pcall(InventoryClient.click,InventoryClient,i,cfg.swapButton,cfg.swapType)
		if ok and type(InventoryClient.slots)=="table" and isTotem(InventoryClient.slots[cfg.offhand]) then
			setStatus("Auto Totem · тотем в левой руке")
		else
			Rescue.nextSwap=now+1.5
			setStatus("Auto Totem · замена не подтверждена")
		end
		return true
	end
	Rescue.nextSwap=now+.2
	return false
end

-- Горизонтальный коридор. Проверяем только две клетки впереди на уровне ног и головы.
function Rescue.exit(c,x,y,z,id)
	local d=HEADINGS[id]
	local nx,nz=x+d[1],z+d[2]
	if Depth.active() and Depth.covered(c.world,x,y,z) and not Depth.covered(c.world,nx,y,nz) then return end
	local base=clsLive(c.world,nx,y-1,nz)
	if not solidFloor(base) and band(base,F_LAVA)==0 then return end
	local target,wet=nil,false
	for j=1,0,-1 do
		local cl=clsLive(c.world,nx,y+j,nz)
		if band(cl,F_UNK+F_UNB+F_FALL+F_AVOID+F_HAZ)~=0 then return end
		if band(cl,F_LAVA)~=0 then wet=true
		elseif not isPassable(cl) then
			if band(cl,F_LIQ)~=0 then return end
			target=target or y+j
		end
	end
	local ceiling=clsLive(c.world,nx,y+2,nz)
	if band(ceiling,F_FALL+F_LAVA+F_UNK)~=0 then return end
	return {id=id,x=nx,z=nz,y=target,score=(wet and 0 or 4)+(target and 0 or 1)+(Depth.active() and Depth.covered(c.world,nx,y,nz) and 2 or 0)}
end
function Rescue.escape(c,dt,now,netherEmergency)
	if not Rescue.active then
		Eat.stop()
		releaseKeys()
		Retry.clear()
		dropTarget(nil)
		Explore.goal=nil
		Rescue.active=true
		Rescue.since=now
		setStatus("Anti Die · выход из лавы")
	end
	local x,y,z=curCell(c)
	local cell=key3(x,y,z)
	if Rescue.cell~=cell then Rescue.cell,Rescue.since,Rescue.progress=cell,now,nil end
	local prev=Rescue.dir
	local path=prev and Rescue.exit(c,x,y,z,prev)
	if not path or now-Rescue.since>=CONFIG.Rescue.turnAfter then
		local first=math.random(1,4)
		local best
		for i=0,3 do
			local id=(first+i-1)%4+1
			local p=Rescue.exit(c,x,y,z,id)
			if p and id~=prev and (not best or p.score>best.score) then best=p end
		end
		path=best or path
		Rescue.dir=path and path.id
		Rescue.since,Rescue.progress=now,nil
		setAttack(false)
	end
	key("key.jump",false)
	key("key.sprint",false)
	if not path then releaseKeys() statusOnce("Anti Die · нет горизонтального выхода") return end
	if not path.y then
		setAttack(false)
		local _,err,_,diverted=aimAt(c,path.x+.5,select(2,c:eyePos()),path.z+.5,dt)
		key("key.forward",not diverted and math.abs(err)<18)
		return
	end
	key("key.forward",false)
	local slot=bestTool("pickaxe")
	if slot then selectSlotIndex(slot) end
	local aimed,_,_,diverted=aimAt(c,path.x+.5,path.y+.5,path.z+.5,dt)
	local t=inter.target
	local hit=aimed and not diverted and type(t)=="table" and t.x==path.x and t.y==path.y and t.z==path.z
		and not (Entities and type(Entities.targeted)=="function" and Entities.targeted())
	if not hit or not (Rescue.ready(c) or (netherEmergency and Depth.active() and Rescue.canAct(c))) then setAttack(false) return end
	local sv=inter.survival
	local p=sv.destroyPos
	if sv.isDestroying and type(p)=="table" and p[1]==path.x and p[2]==path.y and p[3]==path.z
		and type(sv.destroyProgress)=="number" and sv.destroyProgress>(Rescue.progress or 0) then
		Rescue.progress,Rescue.since=sv.destroyProgress,now
	end
	setAttack(true)
end

-- PlayerPhysics.POSES defines width .6. Check the actual eye height, not only floor(sim.y).
local Buried={world=nil}
function Buried.target(c)
	local ex,ey,ez=c:eyePos()
	local x,y,z=c.sim.x,c.sim.y,c.sim.z
	-- Controller.eye is the current pose eye offset; eyePos interpolates the
	-- rendered position and can lag a falling player by a physics tick.
	local eye=c.eye
	if type(eye)~="number" or not (eye>0 and eye<=2) then eye=ey-y end
	if not (eye>0 and eye<=2) then return nil end
	ex,ey,ez=x,y+eye,z
	local function test(bx,by,bz)
		if by>=MIN_Y and by<=MAX_Y and world_isLoaded(c.world,bx,bz) and Falling.shovelBlock(c.world:getBlock(bx,by,bz)) then
			return {x=bx,y=by,z=bz}
		end
	end
	-- Clear the eye cell first, then other blocks actually overlapping the player.
	local eye=test(floor(ex),floor(ey),floor(ez))
	if eye then return eye end
	local best,bestD
	for by=floor(ey+.12),floor(y+.02),-1 do
		for bx=floor(x-.28),floor(x+.28) do
			for bz=floor(z-.28),floor(z+.28) do
				local target=test(bx,by,bz)
				if target then
					local d=(bx+.5-ex)^2+(by+.5-ey)^2+(bz+.5-ez)^2
					if not bestD or d<bestD then best,bestD=target,d end
				end
			end
		end
	end
	return best
end
function Buried.reset()
	if Buried.world then setAttack(false) digReset() end
	Buried.world,Buried.cell=nil,nil
end
function Buried.tick(c,dt,now)
	if not (State.Netherite and inNether()) or not Rescue.canAct(c) then
		Buried.reset()
		return false
	end
	local target=Buried.target(c)
	if not target then
		if Buried.world then
			Buried.reset()
			releaseKeys()
			Nav.stepAt,Nav.moveAt,Miner.lastCloser=now,now,now
			Miner.nearAt=0
			Scanner.lastStart=-math.huge
			statusOnce("Гравий расчищен · продолжаю добычу")
		end
		return false
	end
	if Buried.world~=c.world then
		Eat.stop()
		releaseKeys()
		Retry.clear()
		digReset()
		Buried.world=c.world
		Buried.cell=nil
	end
	local cell=key3(target.x,target.y,target.z)
	if Buried.cell~=cell then digReset() Buried.cell=cell end
	releaseMove()
	statusOnce("Гравий засыпал игрока · освобождаюсь")
	Dig.tool="pickaxe"
	-- Break only the intersecting gravity block, using the shovel when available.
	-- The normal game target is still required, including a ray starting inside a block.
	local result=digCell(c,dt,target.x,target.y,target.z,true)
	if result=="stalled" or result=="unsafe" or result=="done" then
		setAttack(false)
		digReset()
	end
	return true
end

-- Dump_121052588875852: Main.PlayerPoses, Shared.Runtime.PlayerPose,
-- Ext.HudLink.attackMeter, Shared.Survival.PlayerAttributeList, Title.SmpClient swingLook.
local PlayerTools={markers={},count=0,note="Выключена",lastSwing=-math.huge,nextSwing=0,lastAckSwing=-math.huge,sent=0,acks=0}
do
	local P=PlayerTools
	local Pose=req(Shared,"Runtime","PlayerPose")
	local Names=req(Client,"NameTags")
	local Model=req(Client,"PlayerModel")
	local Attributes=req(Shared,"Survival","PlayerAttributeList")
	local Bus=req(Client,"Ext","Bus")
	local function validNumber(v) return type(v)=="number" and v==v and math.abs(v)<math.huge end
	function P.available()
		return type(Pose)=="table" and type(Pose.box)=="function"
	end
	function P.remote()
		local folder=MC:FindFirstChild("SmpRemotes")
		local remote=folder and folder:FindFirstChild("Pvp")
		return remote and remote:IsA("RemoteEvent") and remote or nil
	end
	function P.meter()
		local meter=type(Bus)=="table" and type(Bus.get)=="function" and Bus.get("attackMeter")
		if type(meter)~="table" or type(meter.strength)~="function" or type(meter.delay)~="function" then return end
		local charge,delay=meter.strength(),meter.delay()
		if not validNumber(charge) or not validNumber(delay) or delay<=0 or charge<0 or charge>1 then return end
		return charge,delay/20
	end
	function P.minCharge()
		return State.AuraFast and CONFIG.Aura.fastCharge or 1
	end
	function P.ready(charge,delay,now)
		local required=P.minCharge()
		return charge~=nil and delay~=nil and charge+1e-8>=required and now+1e-8>=math.max(P.nextSwing,P.lastSwing+delay*required)
	end
	function P.record(c,id,r,now,age)
		if type(id)~="number" or id==LP.UserId or type(r)~="table" or not r.rig or not r.rig.Parent or not P.available() then return end
		if not (validNumber(r.x) and validNumber(r.y) and validNumber(r.z) and validNumber(r.seen) and validNumber(r.flags))
			or now-r.seen>age or r.seen>now then return end
		if math.abs(r.x-c.sim.x)>CONFIG.PlayerESP.radius+6 or math.abs(r.y-c.sim.y)>CONFIG.PlayerESP.radius+6 or math.abs(r.z-c.sim.z)>CONFIG.PlayerESP.radius+6 then return end
		if not world_isLoaded(c.world,floor(r.x),floor(r.z)) then return end
		local identity=Players:GetPlayerByUserId(id)
		if not identity then
			local ghosts=MC:FindFirstChild("GoliathGhosts")
			identity=ghosts and ghosts:FindFirstChild("u"..id)
		end
		if identity then
			local hp=identity:GetAttribute("MC_Health")
			if identity:GetAttribute("MC_Dead")==true or (validNumber(hp) and hp<=0) then return end
			local dim=identity:GetAttribute("MC_Dimension")
			if dim and dim~=LP:GetAttribute("MC_Dimension") then return end
		end
		return Pose.box(r.x,r.y,r.z,r.flags),identity
	end
	function P.name(id,identity)
		local n=type(Names)=="table" and type(Names.nameOf)=="function" and Names.nameOf(id)
		if type(n)~="string" or n=="" then
			n=identity and (identity:GetAttribute("Name") or (identity:IsA("Player") and identity.Name))
		end
		return type(n)=="string" and n~="" and n or "ID "..tostring(id)
	end
	-- Slab intersection in local block coordinates; the direction must be a unit vector.
	function P.rayBox(b,x,y,z,dx,dy,dz,maxDistance)
		local lo,hi=0,maxDistance
		local origins,dirs={x,y,z},{dx,dy,dz}
		for i=1,3 do
			local o,d=origins[i],dirs[i]
			if math.abs(d)<1e-8 then
				if o<b[i] or o>b[i+3] then return end
			else
				local a,e=(b[i]-o)/d,(b[i+3]-o)/d
				lo,hi=math.max(lo,math.min(a,e)),math.min(hi,math.max(a,e))
				if lo>hi then return end
			end
		end
		return lo
	end
	function P.visible(c,x,y,z,dx,dy,dz,distance)
		if not BlockRaycast or type(BlockRaycast.cast)~="function" then return false end
		for i=0,math.ceil(distance*2) do
			local t=math.min(i/2,distance)
			if not world_isLoaded(c.world,floor(x+dx*t),floor(z+dz*t)) then return false end
		end
		local hit=BlockRaycast.cast(c.world,x,y,z,dx,dy,dz,distance,nil,false)
		return not hit or (validNumber(hit.dist) and hit.dist>=distance+0.001)
	end
	function P.candidate(c,b,ex,ey,ez,reach)
		local px,pz=(b[1]+b[4])/2,(b[3]+b[6])/2
		for _,height in {.58,.83,.3} do
			local py=b[2]+(b[5]-b[2])*height
			local dx,dy,dz=px-ex,py-ey,pz-ez
			local d=math.sqrt(dx*dx+dy*dy+dz*dz)
			if d<1e-6 then continue end
			dx,dy,dz=dx/d,dy/d,dz/d
			local t=P.rayBox(b,ex,ey,ez,dx,dy,dz,reach)
			if t and P.visible(c,ex,ey,ez,dx,dy,dz,t) then return t,px,py,pz end
		end
	end
	function P.eye(c)
		local s=c.sim
		local height=type(s.getEyeHeight)=="function" and s:getEyeHeight() or c.eye
		if not (validNumber(s.x) and validNumber(s.y) and validNumber(s.z) and validNumber(height) and height>0 and height<3) then return end
		return s.x,s.y+height,s.z
	end
	function P.attackBox(c,id,r,now)
		local b,identity=P.record(c,id,r,now,CONFIG.Aura.freshness)
		if not b then return end
		-- Main.PlayerPoses stores the latest received position in tx/ty/tz;
		-- the visible rig uses interpolated x/y/z. The attack uses the newer sample.
		if validNumber(r.tx) and validNumber(r.ty) and validNumber(r.tz) then
			if not world_isLoaded(c.world,floor(r.tx),floor(r.tz)) then return end
			b=Pose.box(r.tx,r.ty,r.tz,r.flags)
		end
		return b,identity
	end
	function P.weapon()
		local stack=InventoryClient:getSelectedStack()
		local weapon=stack and normId(stack.id)
		if weapon and (weapon:match("_sword$") or weapon:match("_axe$") or weapon=="mace" or weapon=="trident") then return weapon end
	end
	function P.reach(c)
		if type(Attributes)~="table" or type(Attributes.value)~="function" or type(Attributes.of)~="function" then return end
		local reach=Attributes.value(Attributes.of(LP),"entity_interaction_range",c.creative and 5 or 3)
		if validNumber(reach) and reach>0 then return math.min(reach,CONFIG.Aura.maxReach) end
	end
	function P.canAct(c)
		return c and Rescue.canAct(c) and not c.holding and not Eat.active and not Flight.wings
			and not inter.rightHeld and not (inter.leftHeld and Panel.attackOwner~=inter)
			and LP:GetAttribute("MC_Using")==nil and LP:GetAttribute("MC_Drawing")~=true and LP:GetAttribute("MC_UseItem")==nil and not c.sim.usingItem
			and not (validNumber(LP:GetAttribute("MC_Health")) and LP:GetAttribute("MC_Health")<=0)
			and type(inter.survival.swing)=="function"
	end
	function P.phase(c)
		local s=c.sim
		if s.flying or s.gliding or s.swimming or s.pose=="fall_flying" or s.pose=="swimming" or s.pose=="spin_attack" or c.vehicle
			or type(s.isInLiquid)~="function" or type(s.onClimbable)~="function" or s:isInLiquid() or s:onClimbable() then return nil,"Нужна земля или падение" end
		if s.onGround==true then return s.sprinting and "groundSprint" or "ground" end
		if s.onGround==false and validNumber(s.vy) and s.vy<0 and validNumber(s.fallDistance) and s.fallDistance>0 and not s.sprinting and not s.blind then return "critical" end
		return nil,"Жду падения / земли"
	end
	function P.detach()
		local owner,wrapper,original=P.owner,P.wrapper,P.original
		P.owner,P.wrapper,P.original=nil,nil,nil
		P.plan,P.sync=nil,nil
		if owner and owner.onTick==wrapper then owner.onTick=original end
	end
	function P.reset()
		P.detach()
		P.engaged=false
		P.target=nil
		P.note=State.KillAura and "Ожидание" or "Выключена"
		-- Preserve cooldown across toggles and world changes.
	end
	function P.listen()
		local folder=MC:FindFirstChild("Remotes")
		local fx=folder and folder:FindFirstChild("ExtFx")
		if fx and fx==P.fx then return end
		if P.fxConnection then P.fxConnection:Disconnect() P.fxConnection=nil end
		P.fx=nil
		if not fx or not fx:IsA("RemoteEvent") then return end
		P.fx=fx
		P.fxConnection=track(fx.OnClientEvent:Connect(function(kind,payload)
			-- Ext.MeleeClient.onSelf: attacked==true resets the game's charge.
			-- This is server feedback, not proof of damage to a specific player.
			if not destroyed and State.KillAura and kind=="meleeSelf" and type(payload)=="table" and payload.attacked==true
				and P.lastSwing>P.lastAckSwing and os.clock()-P.lastSwing<=CONFIG.Aura.replyWindow then
				P.lastAckSwing=P.lastSwing
				P.acks+=1
			end
		end))
	end
	function P.prepare(c,now)
		local plan=P.plan
		if destroyed or not State.KillAura or not P.canAct(c) or not plan or plan.world~=c.world or now-plan.at>CONFIG.Aura.planFreshness then return end
		if type(ControllerClass.others)~="table" then return end
		local r=ControllerClass.others[plan.id]
		if r~=plan.record or not P.weapon() then return end
		local box=P.attackBox(c,plan.id,r,now)
		local reach=P.reach(c)
		local ex,ey,ez=P.eye(c)
		if not (box and reach and ex) then return end
		local t,x,y,z=P.candidate(c,box,ex,ey,ez,reach)
		if not t then return end
		local dx,dy,dz=x-ex,y-ey,z-ez
		local length=math.sqrt(dx*dx+dy*dy+dz*dz)
		if length<1e-6 then return end
		dx,dy,dz=dx/length,dy/length,dz/length
		local yaw=math.deg(math.atan2(-dx,dz))
		local pitch=math.deg(-math.atan2(dy,math.max(1e-5,math.sqrt(dx*dx+dz*dz))))
		if Gaze.risky(dx,dy,dz) then return end
		return {id=plan.id,record=r,dir=Vector3.new(dx,dy,dz),yaw=yaw,pitch=pitch}
	end
	function P.trySwing(c,prepared,now)
		if not State.KillAura or not P.canAct(c) or not prepared or not P.plan or prepared.id~=P.plan.id then return end
		local charge,delay=P.meter()
		local weapon=P.weapon()
		local remote=P.remote()
		if not (charge and delay and weapon and remote) then P.note="Жду боевые модули игры" return end
		local phase,note=P.phase(c)
		if not phase then P.note=note return end
		if not P.ready(charge,delay,now) then
			P.note=("КД · %d%%"):format(math.round(charge*100))
			return
		end
		-- Revalidate immediately before using the single normal Pvp swing.
		if ControllerClass.others[prepared.id]~=prepared.record or not P.attackBox(c,prepared.id,prepared.record,now) then return end
		P.lastSwing,P.nextSwing=now,now+delay*P.minCharge()
		-- SurvivalClient.swing supplies the normal visible swing/animation.
		-- SmpClient sends PvP("swing", direction); HUD observes "attack".
		inter.survival:swing()
		remote:FireServer("swing",prepared.dir)
		P.sent+=1
		if type(Bus.emit)=="function" then Bus.emit("attack",nil) end
		P.note=phase=="critical" and "Удар в падении · отправлен" or (phase=="ground" and weapon:match("_sword$") and "Отправлен удар мечом" or "Отправлен удар")
		return true
	end
	-- State packets remain at the original 10 Hz. An earlier swing is allowed
	-- only when the last sent combat orientation and current phase still match.
	-- No extra PlayerState packets or altered physics/cooldown attributes.
	function P.rememberSync(c,prepared,now)
		local phase=P.phase(c)
		P.sync={owner=c,world=c.world,record=prepared.record,id=prepared.id,dir=prepared.dir,at=now,tick=c.ticks,
			phase=phase,x=c.sim.x,y=c.sim.y,z=c.sim.z}
	end
	function P.trySynced(c,now)
		if not State.AuraFast or not P.canAct(c) or not P.plan then return false end
		local sync=P.sync
		if not sync or sync.owner~=c or sync.world~=c.world or sync.id~=P.plan.id or sync.record~=P.plan.record
			or not validNumber(c.ticks) or c.ticks<sync.tick or c.ticks-sync.tick>1
			or now<sync.at or now-sync.at>CONFIG.Aura.syncFreshness then return false end
		local charge,delay=P.meter()
		if not P.ready(charge,delay,now) then return false end
		local phase=P.phase(c)
		if not phase or phase~=sync.phase then return false end
		local s=c.sim
		if (s.x-sync.x)^2+(s.y-sync.y)^2+(s.z-sync.z)^2>CONFIG.Aura.syncMove^2 then return false end
		local prepared=P.prepare(c,now)
		if not prepared then return false end
		local a,b=sync.dir,prepared.dir
		local dot=a.X*b.X+a.Y*b.Y+a.Z*b.Z
		if dot<math.cos(math.rad(CONFIG.Aura.syncAngle)) then return false end
		return P.trySwing(c,prepared,now)==true
	end
	function P.bind(c)
		if P.owner==c and c.onTick==P.wrapper then return true end
		P.detach()
		local original=c.onTick
		if type(original)~="function" then return false end
		local wrapper
		wrapper=function(owner,...)
			-- Main.onTick transmits PlayerState on even physics ticks (20 Hz).
			-- Keep the existing packet and orientation behavior on those ticks.
			local active=P.owner==owner and P.wrapper==wrapper and validNumber(owner.ticks)
			if not active then return original(owner,...) end
			if owner.ticks%2~=0 then
				local result=table.pack(original(owner,...))
				local ok,err=pcall(P.trySynced,owner,os.clock())
				if not ok then P.note="Ошибка отправки" say("Kill Aura:",tostring(err)) end
				return table.unpack(result,1,result.n)
			end
			P.sync=nil
			local prepared
			local ready,result=pcall(P.prepare,owner,os.clock())
			if ready then prepared=result else P.note="Ошибка подготовки боя" end
			if not prepared then return original(owner,...) end
			local oldYaw,oldPitch=owner.yaw,owner.pitch
			owner.yaw,owner.pitch=prepared.yaw,prepared.pitch
			local ok,err=pcall(original,owner,...)
			-- No yield in the verified Main.onTick callback; restore before
			-- Controller.frame updates its camera. Do not change body or input.
			if State.SilentAim or not ok then owner.yaw,owner.pitch=oldYaw,oldPitch end
			if not ok then error(err,0) end
			local sent,reason=pcall(function()
				local now=os.clock()
				if P.owner~=owner or not P.canAct(owner) then return end
				P.rememberSync(owner,prepared,now)
				P.trySwing(owner,prepared,now)
			end)
			if not sent then P.note="Ошибка отправки" say("Kill Aura:",tostring(reason)) end
		end
		P.owner,P.original,P.wrapper=c,original,wrapper
		c.onTick=wrapper
		return true
	end
	function P.tick(c,dt,now)
		if not State.KillAura then P.reset() return false end
		local function idle(note) P.reset() P.note=note return false end
		if not P.canAct(c) then return idle("Ввод занят") end
		local charge,delay=P.meter()
		local remote=P.remote()
		if not (P.available() and remote and charge and type(ControllerClass.others)=="table") then return idle("Жду боевые модули игры") end
		if not P.weapon() then return idle("Выбери меч или оружие") end
		local reach=P.reach(c)
		if not reach then return idle("Дальность недоступна") end
		local ex,ey,ez=P.eye(c)
		if not ex then return idle("Жду позицию") end
		local best,distance
		for id,r in ControllerClass.others do
			if type(r)~="table" or not validNumber(r.x) or not validNumber(r.y) or not validNumber(r.z) then continue end
			local x,y,z=r.tx or r.x,r.ty or r.y,r.tz or r.z
			if not (validNumber(x) and validNumber(y) and validNumber(z)) or math.abs(x-ex)>reach+1 or math.abs(z-ez)>reach+1 or math.abs(y-ey)>reach+2 then continue end
			local b,identity=P.attackBox(c,id,r,now)
			if not b then continue end
			local t=P.candidate(c,b,ex,ey,ez,reach)
			if t and (not distance or t<distance or (t==distance and id<best.id)) then
				best,distance={id=id,record=r,identity=identity},t
			end
		end
		if not best then return idle("Нет доступной цели") end
		if not P.engaged and (State.Mine or State.Netherite or State.Chorus) then
			releaseKeys()
			Retry.clear()
			dropTarget(nil)
			Explore.goal=nil
			Farm.pause()
		end
		if not P.bind(c) then return idle("Жду PlayerState") end
		P.listen()
		P.engaged,P.target=true,best.id
		P.plan={world=c.world,record=best.record,id=best.id,at=now}
		if P.trySynced(c,now) then return true end
		if now-P.lastSwing>CONFIG.Aura.replyWindow and P.lastAckSwing<P.lastSwing then
			P.note="Нет ответа сервера · "..P.sent
		elseif not P.ready(charge,delay,now) then
			P.note=("КД · %d%%"):format(math.round(charge*100))
		elseif now-P.lastSwing>.15 then
			P.note="Цель · "..P.name(best.id,best.identity)
		end
		return true
	end
	-- 2D screen-space boxes made from the same world-space player bounds as the game.
	function P.project(cam,b)
		local w,h=cam.ViewportSize.X,cam.ViewportSize.Y
		local near,pts,depth=.08,{},{}
		if w<2 or h<2 then return end
		for i=0,7 do
			local p=Vector3.new(b[i%2==0 and 1 or 4],b[floor(i/2)%2==0 and 2 or 5],b[floor(i/4)==0 and 3 or 6])*STUDS
			pts[i],depth[i]=p,-cam.CFrame:PointToObjectSpace(p).Z
		end
		local l,t,r,d=math.huge,math.huge,-math.huge,-math.huge
		local function add(p)
			local q=cam:WorldToViewportPoint(p)
			if validNumber(q.X) and validNumber(q.Y) then l,t,r,d=math.min(l,q.X),math.min(t,q.Y),math.max(r,q.X),math.max(d,q.Y) end
		end
		for i=0,7 do
			if depth[i]>=near then add(pts[i]) end
			for _,bit in {1,2,4} do
				if band(i,bit)==0 then
					local j=i+bit
					if (depth[i]>=near)~=(depth[j]>=near) then add(pts[i]:Lerp(pts[j],(near-depth[i])/(depth[j]-depth[i]))) end
				end
			end
		end
		if r<0 or d<0 or l>w or t>h then return end
		l,t,r,d=math.clamp(l,0,w),math.clamp(t,0,h),math.clamp(r,0,w),math.clamp(d,0,h)
		if r-l<2 or d-t<2 then return end
		return l,t,r,d
	end
	function P.clear()
		for id,m in P.markers do m.root:Destroy() P.markers[id]=nil end
		P.count=0
	end
	function P.anchor(r,b)
		local tag=type(Model)=="table" and type(Model.tagOf)=="function" and Model.tagOf(r.rig)
		if typeof(tag)=="Vector3" or (tag and validNumber(tag.X) and validNumber(tag.Y) and validNumber(tag.Z)) then
			-- PlayerModel.tagOf returns the displayed rig's tagAt in studs:
			-- x/z at body center and y at pose height + 0.5.
			local h=b[5]-b[2]
			local x,y,z=tag.X/STUDS,tag.Y/STUDS-h-.5,tag.Z/STUDS
			local dx,dy,dz=x-(b[1]+b[4])*.5,y-b[2],z-(b[3]+b[6])*.5
			if validNumber(dx) and validNumber(dy) and validNumber(dz) and math.abs(dx)<=2 and math.abs(dy)<=2 and math.abs(dz)<=2 then
				return {b[1]+dx,b[2]+dy,b[3]+dz,b[4]+dx,b[5]+dy,b[6]+dz},tag
			end
		end
		return b,Vector3.new((b[1]+b[4])*.5,b[5]+.5,(b[3]+b[6])*.5)*STUDS
	end
	function P.create(id)
		local root=Instance.new("Frame")
		root.Name="Player_"..id
		root.BackgroundTransparency=1
		root.Active=false
		root.Parent=P.overlay
		local border=Instance.new("UIStroke")
		border.Color=CONFIG.PlayerESP.color
		border.Thickness=1.5
		border.Parent=root
		local name=Instance.new("TextLabel")
		name.Name="NameTag"
		name.AnchorPoint=Vector2.new(.5,0)
		name.Size=UDim2.fromOffset(168,18)
		name.BackgroundColor3=Color3.fromRGB(18,18,20)
		name.BackgroundTransparency=.22
		name.BorderSizePixel=0
		name.Font=Enum.Font.GothamMedium
		name.TextSize=12
		name.TextColor3=CONFIG.PlayerESP.color
		name.TextTruncate=Enum.TextTruncate.AtEnd
		name.TextStrokeTransparency=.7
		name.Parent=root
		local m={root=root,border=border,name=name}
		P.markers[id]=m
		return m
	end
	function P.paint()
		if destroyed or not State.PlayerESP or not (State.PlayerBoxes or State.PlayerNames) or not P.overlay or not ctlValid(ctl) or ctl.frozen or not P.available() or type(ControllerClass.others)~="table" then P.clear() return end
		local cam=workspace.CurrentCamera
		if not cam or cam.ViewportSize.X<2 or cam.ViewportSize.Y<2 then P.clear() return end
		local c,now=ctl,os.clock()
		local dim=LP:GetAttribute("MC_Dimension")
		if P.world~=c.world or P.dimension~=dim then P.clear() P.world,P.dimension=c.world,dim end
		local list={}
		for id,r in ControllerClass.others do
			local b,identity=P.record(c,id,r,now,CONFIG.PlayerESP.freshness)
			if not b then continue end
			local dist=(r.x-c.sim.x)^2+(r.y-c.sim.y)^2+(r.z-c.sim.z)^2
			if dist<=CONFIG.PlayerESP.radius^2 then
				local box,anchor=P.anchor(r,b)
				table.insert(list,{id=id,box=box,anchor=anchor,dist=dist,identity=identity})
			end
		end
		table.sort(list,function(a,b) return a.dist<b.dist end)
		local keep,count={},0
		for _,p in list do
			if count>=CONFIG.PlayerESP.maxMarkers then break end
			local l,t,r,d=P.project(cam,p.box)
			if not l then continue end
			local m=P.markers[p.id] or P.create(p.id)
			keep[p.id],count=true,count+1
			m.root.Position=UDim2.fromOffset(l,t)
			m.root.Size=UDim2.fromOffset(r-l,d-t)
			m.border.Enabled=State.PlayerBoxes
			local tag=cam:WorldToViewportPoint(p.anchor)
			m.name.Visible=State.PlayerNames and tag.Z>.08 and tag.X>=0 and tag.X<=cam.ViewportSize.X and tag.Y>=0 and tag.Y<=cam.ViewportSize.Y
			if m.name.Visible then
				m.name.Text=P.name(p.id,p.identity).."  ·  "..math.round(math.sqrt(p.dist)).."m"
				m.name.Position=UDim2.fromOffset(tag.X-l,tag.Y-t-18)
			end
		end
		for id,m in P.markers do if not keep[id] then m.root:Destroy() P.markers[id]=nil end end
		P.count=count
	end
end

-- Dump_121052588875852 / Client.Look, Sky and SkySprites.
-- Dump_121052588875852: Interaction.useClick/predictPlace, Entities.all/raycast,
-- Main.BlockUpdate, ChunkWire.opened, InventoryClient.InvSet, Dims.info.anchorWorks.
-- No numeric block IDs or server timings are assumed. All timings below are local limits.
local ExplosiveAura={note="Выключены",nextAt=0,charges=2,confirmed=0}
;(function()
	local A=ExplosiveAura
	local cfg=CONFIG.Explosives
	local Wire=req(Shared,"Runtime","ChunkWire")
	local Codec=req(Shared,"Runtime","ChunkCodec")
	local Safezone=req(Shared,"Runtime","Safezone")
	local Border=req(Shared,"Runtime","Border")
	local ids={obsidian=BlockRegistry.tryId("obsidian"),bedrock=BlockRegistry.tryId("bedrock"),respawn_anchor=BlockRegistry.tryId("respawn_anchor")}
	local function finite(n) return type(n)=="number" and n==n and math.abs(n)<math.huge end
	local function remote(name)
		local remotes=MC:FindFirstChild("Remotes")
		local r=remotes and remotes:FindFirstChild(name)
		return r and r:IsA("RemoteEvent") and r or nil
	end
	local function stackName(s) return type(s)=="table" and finite(s.count) and s.count>0 and normId(s.id) or nil end
	local function slotName(i) return stackName(InventoryClient.slots[i]) end
	local function amount(name)
		local total=0
		for i=9,44 do local s=InventoryClient.slots[i] if stackName(s)==name then total+=s.count end end
		return total
	end
	local function block(w,x,y,z)
		if y<MIN_Y or y>MAX_Y or not world_isLoaded(w,x,z) then return nil end
		return w:getBlock(x,y,z)
	end
	local function chargeOf(state)
		local n=type(state)=="table" and tonumber(state.charges) or 0
		return finite(n) and n>=0 and n<=4 and n%1==0 and n or nil
	end
	local function same(a,x,y,z) return a and a.x==x and a.y==y and a.z==z end
	local function cellKey(x,y,z) return x..":"..y..":"..z end
	local function quarantine(c,now)
		local dim=LP:GetAttribute("MC_Dimension")
		if A.uncertainWorld~=c.world or A.uncertainDim~=dim then
			A.uncertainWorld,A.uncertainDim,A.uncertain=c.world,dim,{}
		end
		for k,untilAt in A.uncertain do if untilAt<=now then A.uncertain[k]=nil end end
		return A.uncertain
	end
	local function allowed(x,z)
		return not Safezone.clientContains(x,z) and Border.blockOk(Border.get(Border.clientDim()),x,z)
	end
	function A.available(mode)
		return PlayerTools.available() and type(ControllerClass.others)=="table" and type(BlockRaycast)=="table" and type(BlockRaycast.cast)=="function"
			and type(BlockRaycast.FACE_NORMALS)=="table" and type(BlockRules)=="table" and type(BlockRules.placement)=="function"
			and type(Entities)=="table" and type(Entities.all)=="function" and type(Entities.raycast)=="function" and type(Entities.targeted)=="function"
			and type(Wire)=="table" and type(Wire.opened)=="function" and type(Codec)=="table" and type(Codec.decodeProps)=="function"
			and type(Safezone)=="table" and type(Safezone.clientContains)=="function" and type(Border)=="table" and type(Border.blockOk)=="function" and type(Border.get)=="function" and type(Border.clientDim)=="function"
			and remote("BlockUpdate")~=nil and remote("InvSet")~=nil
			and (mode=="CrystalAura" and ids.obsidian~=nil and remote("EntityInteract")~=nil or mode=="AnchorAura" and ids.respawn_anchor~=nil and type(Dims)=="table" and type(Dims.info)=="table")
	end
	function A.canAct(c)
		local hp=LP:GetAttribute("MC_Health")
		return c and PlayerTools.canAct(c) and not c.sim.crouching and LP:GetAttribute("MC_Blocking")~=true
			and (not finite(hp) or hp>CONFIG.Rescue.lowHp) and not Rescue.inLava(c)
			and type(inter.pick)=="function" and type(inter.placeTarget)=="function" and type(inter.reach)=="function"
			and allowed(c.sim.x,c.sim.z)
	end
	function A.dimensionOK(mode)
		if mode~="AnchorAura" then return true end
		local info=Dims and Dims.info and Dims.info[LP:GetAttribute("MC_Dimension")]
		return info~=nil and info.anchorWorks==false
	end
	function A.reset(note,now,restore)
		local t=A.job
		A.job=nil
		if t then
			if t.blockConn then t.blockConn:Disconnect() end
			if t.invConn then t.invConn:Disconnect() end
			if restore~=false and t.owner==ctl and ctl and t.world==ctl.world and t.dim==LP:GetAttribute("MC_Dimension")
				and t.selected and selectedHotbarSlot()==t.selected and Rescue.canAct(ctl) and not Eat.active then
				selectSlotIndex(t.originalSlot)
			end
		end
		A.note=note or ((State.CrystalAura or State.AnchorAura) and "Ожидание" or "Выключены")
		if t then A.nextAt=(now or os.clock())+cfg.cooldown end
	end
	function A.listen(t)
		local b,i=remote("BlockUpdate"),remote("InvSet")
		if not b or not i then return false end
		t.blockConn=b.OnClientEvent:Connect(function(payload)
			if A.job~=t or not t.waitBlock or not ctl or t.world~=ctl.world or t.dim~=LP:GetAttribute("MC_Dimension") then return end
			local ok,rows=pcall(Wire.opened,payload)
			if not ok or type(rows)~="table" or #rows%5~=0 then return end
			for j=1,#rows,5 do
				if same(t,rows[j],rows[j+1],rows[j+2]) and finite(rows[j+3]) and type(rows[j+4])=="string" then
					local decoded,props=pcall(Codec.decodeProps,rows[j+4])
					if decoded then t.blockAck={id=rows[j+3],charges=chargeOf(props)} end
				end
			end
		end)
		t.invConn=i.OnClientEvent:Connect(function(_,rows)
			if A.job~=t or not t.swap or type(rows)~="table" then return end
			for _,v in rows do
				if type(v)=="table" and v[1]==t.swap.dst and stackName(v[2])==t.swap.name and v[2].count==t.swap.count then t.swap.ack=true end
			end
		end)
		return true
	end
	local function overlaps(b,x,y,z,w,h)
		return b[1]<x+w and b[4]>x and b[2]<y+h and b[5]>y and b[3]<z+w and b[6]>z
	end
	local function occupied(c,x,y,z,w,h,now)
		local s=c.sim
		if overlaps({s.x-.3,s.y,s.z-.3,s.x+.3,s.y+1.8,s.z+.3},x,y,z,w,h) then return true end
		for id,r in ControllerClass.others do
			local b=PlayerTools.attackBox(c,id,r,now)
			if b and overlaps(b,x,y,z,w,h) then return true end
		end
		for _,e in Entities.all() do
			if type(e)=="table" and not e.dead and not e.removed and e.def and e.def.pickable~=false and finite(e.x) and finite(e.y) and finite(e.z) then
				local ew,eh=e.def.width,e.def.height
				if finite(ew) and finite(eh) and ew>0 and eh>0 and overlaps({e.x-ew/2,e.y,e.z-ew/2,e.x+ew/2,e.y+eh,e.z+ew/2},x,y,z,w,h) then return true end
			end
		end
		return false
	end
	local function direction(c,px,py,pz)
		local ex,ey,ez=c:eyePos()
		if not (finite(ex) and finite(ey) and finite(ez)) then return end
		local dx,dy,dz=px-ex,py-ey,pz-ez
		local d=math.sqrt(dx*dx+dy*dy+dz*dz)
		if d<.001 then return end
		return Vector3.new(dx/d,dy/d,dz/d),ex,ey,ez,d
	end
	local function angles(u) return math.deg(math.atan2(-u.X,u.Z)),-math.deg(math.asin(math.clamp(u.Y,-1,1))) end
	local function cast(c,px,py,pz)
		local u,ex,ey,ez,d=direction(c,px,py,pz)
		local reach=inter:reach()
		if not u or not finite(reach) or reach<=0 or d>math.min(reach,cfg.maxReach)+.05 or Gaze.risky(u.X,u.Y,u.Z) then return end
		local hit=BlockRaycast.cast(c.world,ex,ey,ez,u.X,u.Y,u.Z,math.min(reach,cfg.maxReach),nil,false)
		if not hit or not finite(hit.dist) or not allowed(hit.x,hit.z) then return end
		for i=0,math.ceil(hit.dist*2) do
			local d=math.min(i/2,hit.dist)
			if not world_isLoaded(c.world,floor(ex+u.X*d),floor(ez+u.Z*d)) then return end
		end
		local entityReach=PlayerTools.reach(c)
		if not finite(entityReach) or entityReach<=0 then return end
		local entity=Entities.raycast(ex,ey,ez,u.X,u.Y,u.Z,math.min(hit.dist,entityReach))
		if entity then return end
		local yaw,pitch=angles(u)
		hit.yaw,hit.pitch,hit.ex,hit.ey,hit.ez,hit.sneaking=yaw,pitch,ex,ey,ez,false
		hit.fx=math.clamp(ex+u.X*hit.dist-hit.x,0,1)
		hit.fy=math.clamp(ey+u.Y*hit.dist-hit.y,0,1)
		hit.fz=math.clamp(ez+u.Z*hit.dist-hit.z,0,1)
		return hit,u
	end
	local function support(id)
		if not id or id==0 or classify(id)~=0 then return false end
		local n=normId(BlockRegistry.name(id)) or ""
		-- Only inert building/terrain blocks; do not interact with containers or switches.
		return n=="stone" or n=="dirt" or n=="grass_block" or n=="netherrack" or n=="end_stone" or n=="deepslate"
			or n=="obsidian" or n=="bedrock" or n=="cobblestone" or n=="blackstone" or n=="basalt" or n=="sandstone"
			or n=="smooth_stone" or n=="crying_obsidian" or n=="tuff" or n=="calcite" or n=="granite" or n=="andesite" or n=="diorite" or n=="red_sandstone"
			or n:match("^polished_")~=nil or n:match("_planks$")~=nil
			or n:match("_ore$")~=nil or n:match("_concrete$")~=nil or n:match("_wool$")~=nil or n:match("_bricks$")~=nil
	end
	-- Face order and normals come from BlockRaycast.FACE_NORMALS. The point is slightly inside the face.
	local function findFace(c,t,action,item)
		local faces=BlockRaycast.FACE_NORMALS
		if type(faces)~="table" then return end
		for face,n in faces do
			if action=="crystal" and face~=2 then continue end
			local x,y,z=t.x,t.y,t.z
			if action=="place" then x,y,z=x-n[1],y-n[2],z-n[3] end
			if action=="place" and not support(block(c.world,x,y,z)) then continue end
			local px,py,pz=x+.5+n[1]*.48,y+.5+n[2]*.48,z+.5+n[3]*.48
			local hit=cast(c,px,py,pz)
			if not same(hit,x,y,z) or hit.face~=face then continue end
			if action=="place" then
				local bx,by,bz,bid=BlockRules.placement(c.world,item,hit)
				if bx~=t.x or by~=t.y or bz~=t.z or bid~=ids[item] then continue end
				if type(inter.survival.blockRestricted)=="function" and inter.survival:blockRestricted("place",hit.id) then continue end
			end
			return {px=px,py=py,pz=pz,x=x,y=y,z=z,face=face,id=hit.id,action=action,item=item}
		end
	end
	function A.target(c,now)
		local best,score
		for id,r in ControllerClass.others do
			if type(r)~="table" or not finite(r.x) or not finite(r.y) or not finite(r.z) or math.abs(r.x-c.sim.x)>cfg.targetRange+1 or math.abs(r.z-c.sim.z)>cfg.targetRange+1 or math.abs(r.y-c.sim.y)>cfg.targetRange+1 then continue end
			local b=PlayerTools.attackBox(c,id,r,now)
			if not b then continue end
			local x,y,z=(b[1]+b[4])*.5,b[2],(b[3]+b[6])*.5
			local d=(x-c.sim.x)^2+(y-c.sim.y)^2+(z-c.sim.z)^2
			if d<=cfg.targetRange^2 and allowed(x,z) and (not score or d<score) then best,score={id=id,record=r,box=b,x=x,y=y,z=z},d end
		end
		return best
	end
	local function targetNear(c,t,now)
		local r=ControllerClass.others[t.id]
		if r~=t.record then return false end
		local b=PlayerTools.attackBox(c,t.id,r,now)
		if not b then return false end
		local x,y,z=(b[1]+b[4])*.5,b[2],(b[3]+b[6])*.5
		local dist=(x-t.x-.5)^2+(y-t.y-(t.mode=="CrystalAura" and 1 or .5))^2+(z-t.z-.5)^2
		return dist<=cfg.targetFollow^2 and allowed(x,z)
	end
	local function baseOK(id) return id==ids.obsidian or (ids.bedrock~=nil and id==ids.bedrock) end
	local function clearCrystal(c,t,now)
		return block(c.world,t.x,t.y+1,t.z)==0 and block(c.world,t.x,t.y+2,t.z)==0
			and not occupied(c,t.x,t.y+1,t.z,1,2,now)
	end
	local function distanceOK(c,t)
		local y=t.y+(t.mode=="CrystalAura" and 1 or .5)
		return (c.sim.x-t.x-.5)^2+(c.sim.y-y)^2+(c.sim.z-t.z-.5)^2>=cfg.selfDistance^2
	end
	function A.plan(c,mode,target,now)
		local crystal=mode=="CrystalAura"
		local item=crystal and "obsidian" or "respawn_anchor"
		if crystal and amount("end_crystal")<1 then return nil,"Нет кристаллов" end
		if not crystal and (amount(item)<1 or amount("glowstone")<A.charges) then return nil,"Нет якоря / светокамня" end
		local hasBase=amount(item)>0
		local uncertain=quarantine(c,now)
		local candidates={}
		for y=floor(target.y)-1,floor(target.y)+1 do
			for dx=-2,2 do for dz=-2,2 do
				local x,z=floor(target.x)+dx,floor(target.z)+dz
				if uncertain[cellKey(x,y,z)] then continue end
				local id=block(c.world,x,y,z)
				local base=crystal and baseOK(id)
				if not base and (id~=0 or not hasBase) then continue end
				local t={x=x,y=y,z=z,mode=mode,base=base,id=target.id,record=target.record}
				local blastY=y+(crystal and 1 or .5)
				local dist=(target.x-x-.5)^2+(target.y-blastY)^2+(target.z-z-.5)^2
				if dist>cfg.targetFollow^2 or not distanceOK(c,t) or not allowed(x,z) then continue end
				if crystal and (block(c.world,x,y+1,z)~=0 or block(c.world,x,y+2,z)~=0) then continue end
				t.score=dist+(base and -.5 or .0)
				table.insert(candidates,t)
			end end
		end
		table.sort(candidates,function(a,b) return a.score<b.score end)
		for i=1,math.min(#candidates,cfg.maxCandidates) do
			local t=candidates[i]
			if not t.base and occupied(c,t.x,t.y,t.z,1,1,now) then continue end
			if crystal and not clearCrystal(c,t,now) then continue end
			if findFace(c,t,t.base and "crystal" or "place",item) then return t end
		end
		return nil,"Нет доступной клетки"
	end
	local function step(t,phase,now)
		t.phase,t.deadline,t.waitBlock,t.blockAck=phase,now+cfg.timeout,false,nil
	end
	local function selectFor(t,name,now)
		if t.swap then
			if not t.swap.ack then return false,"Жду инвентарь" end
			if slotName(t.swap.dst)~=t.swap.name then return nil,"Инвентарь изменился" end
			t.swap=nil
		end
		local current=selectedHotbarSlot()
		if current~=t.selected then return nil,"Слот изменён вручную" end
		local function match(i)
			local n=slotName(i)
			-- Anchor use requires a non-glowstone main hand, and never an offhand glowstone.
			return name=="@detonate" and n~="glowstone" or name~="@detonate" and n==name
		end
		if name=="@detonate" and slotName(45)=="glowstone" then return nil,"Убери светокамень из второй руки" end
		if match(current) then return now>=(t.selectAt or 0),"Жду смену слота" end
		local dst
		for i=36,44 do if match(i) then dst=i break end end
		if not dst and name~="@detonate" then
			local src
			for i=9,35 do if match(i) then src=i break end end
			if not src then return nil,"Нет предмета: "..name end
			-- Prefer empty hotbar slots; otherwise a normal game SWAP preserves the old stack.
			for i=36,44 do if not slotName(i) and i~=t.originalSlot then dst=i break end end
			if not dst then for i=36,44 do if i~=t.originalSlot then dst=i break end end end
			if not dst or not InventoryClient.ClickType or InventoryClient.ClickType.SWAP==nil then return nil,"Нет слота для обмена" end
			t.swap={dst=dst,name=name,count=InventoryClient.slots[src].count,ack=false}
			InventoryClient:click(src,dst-36,InventoryClient.ClickType.SWAP)
			return false,"Жду инвентарь"
		end
		if not dst then return nil,"Нет слота без светокамня" end
		selectSlotIndex(dst)
		if selectedHotbarSlot()~=dst then return nil,"Слот недоступен" end
		t.selected,t.selectAt=dst,now+cfg.slotDelay
		return false,"Жду смену слота"
	end
	local function use(c,t,action,item)
		local aim=findFace(c,t,action,item)
		if not aim then return false,"Грань недоступна" end
		local u=direction(c,aim.px,aim.py,aim.pz)
		if not u or not A.canAct(c) then return false,"Ввод занят" end
		local oldAim,oldYaw,oldPitch,oldTarget=c.aim,c.yaw,c.pitch,inter.target
		local ok,result,why=pcall(function()
			c.aim=u
			c.yaw,c.pitch=angles(u)
			local hit=inter:pick()
			if not same(hit,aim.x,aim.y,aim.z) or hit.face~=aim.face or hit.id~=aim.id then return false,"Луч изменился" end
			inter.target=hit
			if Entities.targeted() then return false,"Мешает сущность" end
			inter:placeTarget()
			return true
		end)
		c.aim,c.yaw,c.pitch,inter.target=oldAim,oldYaw,oldPitch,oldTarget
		if not ok then error(result,0) end
		return result,why
	end
	local function findCrystal(t)
		for id,e in Entities.all() do
			if not t.before[id] and type(e)=="table" and e.type=="minecraft:end_crystal" and not e.dead and not e.removed
				and finite(e.x) and finite(e.y) and finite(e.z) and math.abs(e.x-t.x-.5)<=.6 and math.abs(e.y-t.y-1)<=.6 and math.abs(e.z-t.z-.5)<=.6 then return id,e end
		end
	end
	local function crystalAim(c,e)
		local reach=PlayerTools.reach(c)
		if not reach then return end
		for _,h in {.7,.3,1.3} do
			local u,ex,ey,ez=direction(c,e.x,e.y+h,e.z)
			if not u or Gaze.risky(u.X,u.Y,u.Z) then continue end
			local hit,d=Entities.raycast(ex,ey,ez,u.X,u.Y,u.Z,reach)
			if hit==e and finite(d) and PlayerTools.visible(c,ex,ey,ez,u.X,u.Y,u.Z,d) then return u end
		end
	end
	function A.tick(c,now)
		local t=A.job
		local function fail(note) A.reset(note,now) return false end
		local mode=State.CrystalAura and "CrystalAura" or State.AnchorAura and "AnchorAura"
		if not mode then if t then A.reset(nil,now) end return false end
		if not A.available(mode) then return fail("Модули ауры недоступны") end
		if not A.dimensionOK(mode) then return fail("Якорь взрывается вне Незера") end
		if not A.canAct(c) then return fail("Ввод занят / защита") end
		if not t then
			if now<A.nextAt then return false end
			A.nextAt=now+cfg.scanInterval
			local target=A.target(c,now)
			if not target then A.note="Нет цели рядом" return false end
			local reason
			t,reason=A.plan(c,mode,target,now)
			if not t then A.note=reason return false end
			PlayerTools.reset()
			if State.Mine or State.Netherite or State.Chorus then releaseKeys() Retry.clear() dropTarget(nil) Explore.goal=nil Farm.pause() end
			t.owner,t.world,t.dim,t.originalSlot,t.selected,t.started=c,c.world,LP:GetAttribute("MC_Dimension"),selectedHotbarSlot(),selectedHotbarSlot(),now
			if not t.selected then return fail("Инвентарь недоступен") end
			t.chargeGoal=A.charges
			A.job=t
			step(t,t.base and "crystal" or "place",now)
			if not A.listen(t) then return fail("Нет подтверждений сервера") end
		end
		t.lastTick=now
		if t.owner~=c or t.world~=c.world or t.dim~=LP:GetAttribute("MC_Dimension") or t.mode~=mode or now>t.deadline or now-t.started>cfg.cycleTimeout then return fail("Цикл отменён / нет ответа: "..t.phase) end
		if t.selected~=selectedHotbarSlot() then return fail("Слот изменён вручную") end
		local id=block(c.world,t.x,t.y,t.z)
		-- Completion is still observable when the target dies or leaves after activation.
		if t.phase=="broken" then
			local e=Entities.all()[t.entityId]
			if not e or e.dead or e.removed then A.confirmed+=1 return fail("Кристалл исчез после удара") end
			return true
		elseif t.phase=="detonated" then
			if t.blockAck and t.blockAck.id~=ids.respawn_anchor and id==t.blockAck.id then A.confirmed+=1 return fail("Якорь исчез после активации") end
			return true
		end
		if not distanceOK(c,t) or not targetNear(c,t,now) or not allowed(t.x,t.z) or id==nil then return fail("Цель ушла / слишком близко") end
		local crystal=mode=="CrystalAura"
		local function equip(name)
			local ready,msg=selectFor(t,name,now)
			if ready==nil then fail(msg) return nil end
			if not ready then A.note=msg end
			return ready
		end
		if t.phase=="place" then
			local item=crystal and "obsidian" or "respawn_anchor"
			if id~=0 or occupied(c,t.x,t.y,t.z,1,1,now) or crystal and not clearCrystal(c,t,now) then return fail("Клетка занята") end
			local ready=equip(item) if ready~=true then return ready==false end
			step(t,"placed",now) t.waitBlock=true
			-- A locally predicted block without a server acknowledgement must not
			-- immediately become an apparently pre-existing, reliable base.
			quarantine(c,now)[cellKey(t.x,t.y,t.z)]=now+cfg.unconfirmedTtl
			local ok,msg=use(c,t,"place",item) if not ok then return fail(msg) end
			A.note="Жду установку · "..item
		elseif t.phase=="placed" then
			local expected=crystal and ids.obsidian or ids.respawn_anchor
			if t.blockAck and t.blockAck.id==expected and id==expected then
				quarantine(c,now)[cellKey(t.x,t.y,t.z)]=nil
				step(t,crystal and "crystal" or "charge",now)
			end
		elseif t.phase=="crystal" then
			if not baseOK(id) or not clearCrystal(c,t,now) then return fail("Нет места для кристалла") end
			local ready=equip("end_crystal") if ready~=true then return ready==false end
			t.before={} for eid in Entities.all() do t.before[eid]=true end
			step(t,"spawn",now)
			local ok,msg=use(c,t,"crystal","end_crystal") if not ok then return fail(msg) end
			A.note="Жду появления кристалла"
		elseif t.phase=="spawn" then
			local eid,e=findCrystal(t)
			if eid then t.entityId,t.entity=eid,e step(t,"break",now) end
		elseif t.phase=="break" then
			local e=Entities.all()[t.entityId]
			if e~=t.entity or e.id~=t.entityId or e.dead or e.removed then return fail("Кристалл исчез") end
			local u=crystalAim(c,e)
			if not u then return fail("Кристалл вне досягаемости") end
			local yaw,pitch=angles(u)
			-- The real EntityInteract attack has only id/action. Let the normal
			-- PlayerState tick carry the aim before striking; don't change Kill Aura.
			if not finite(c.ticks) then return fail("Нет счётчика PlayerState") end
			c.yaw,c.pitch=yaw,pitch
			if not t.aimTick or math.abs((yaw-t.aimYaw+180)%360-180)>5 or math.abs(pitch-t.aimPitch)>5 then
				t.aimTick,t.aimYaw,t.aimPitch=c.ticks,yaw,pitch
				return true
			end
			if c.ticks-t.aimTick<2 then return true end
			local r=remote("EntityInteract") if not r then return fail("Нет EntityInteract") end
			step(t,"broken",now)
			r:FireServer(e.id,1)
			inter.survival:swing()
			A.note="Жду исчезновение кристалла"
		elseif t.phase=="charge" then
			if id~=ids.respawn_anchor then return fail("Якорь исчез") end
			local n=chargeOf(c.world:getState(t.x,t.y,t.z))
			if n==nil then return fail("Неизвестный заряд") end
			if n>=t.chargeGoal then step(t,"detonate",now) return true end
			local ready=equip("glowstone") if ready~=true then return ready==false end
			step(t,"charged",now) t.waitBlock=true t.previousCharge=n
			local ok,msg=use(c,t,"anchor","glowstone") if not ok then return fail(msg) end
			A.note=("Заряд %d/%d · жду сервер"):format(n,t.chargeGoal)
		elseif t.phase=="charged" then
			if id~=ids.respawn_anchor then return fail("Якорь исчез") end
			local n=chargeOf(c.world:getState(t.x,t.y,t.z))
			if t.blockAck and t.blockAck.id==id and t.blockAck.charges and t.blockAck.charges>t.previousCharge and n==t.blockAck.charges then step(t,"charge",now) end
		elseif t.phase=="detonate" then
			if id~=ids.respawn_anchor or (chargeOf(c.world:getState(t.x,t.y,t.z)) or 0)<t.chargeGoal then return fail("Заряд не подтверждён") end
			local ready=equip("@detonate") if ready~=true then return ready==false end
			step(t,"detonated",now) t.waitBlock=true
			local ok,msg=use(c,t,"anchor","@detonate") if not ok then return fail(msg) end
			A.note="Жду исчезновение якоря"
		end
		return true
	end
	function A.guard(c,now)
		local t=A.job
		if t and (not State[t.mode] or not c or t.owner~=c or t.world~=c.world or t.dim~=LP:GetAttribute("MC_Dimension") or not A.canAct(c) or t.lastTick and now-t.lastTick>.5) then
			A.reset("Цикл прерван",now)
		end
	end
end)()

local Visuals={theme=1,nativeSky=false,light=UserInputService.TouchEnabled==true,live={},keys={"ShaderSky","RiverMist","WorldFX"}}
function Visuals.init()
	local V=Visuals
	local rgb,v3=Color3.fromRGB,Vector3.new
	local lighting=game:GetService("Lighting")
	local cfg=CONFIG.Scene
	local skyRadius=952
	local skyFields={"SkyboxFrontContent","SkyboxRightContent","SkyboxBackContent","SkyboxLeftContent","SkyboxUpContent","SkyboxDownContent"}
	local fog={changed={}}
	V.themes={
		{name="Сакура",brush="petal",detail="Лепестки сакуры",dust=rgb(255,181,212),mist=rgb(226,215,238),tint=rgb(255,249,250)},
		{name="Затмение",brush="wing",detail="Лунные бабочки",dust=rgb(141,229,255),mist=rgb(141,169,211),tint=rgb(235,246,255)},
		{name="Янтарь",brush="leaf",detail="Золотые листья",dust=rgb(255,205,127),mist=rgb(243,193,160),tint=rgb(255,243,229)}
	}
	local function make(kind,parent,props)
		local obj=Instance.new(kind)
		for k,value in props do obj[k]=value end
		obj.Parent=parent
		return obj
	end
	local function plane(parent,name,size)
		return make("Part",parent,{Name=name,Anchored=true,CanCollide=false,CanTouch=false,CanQuery=false,
			CastShadow=false,Transparency=1,Size=size})
	end
	-- Keep the latest value supplied by the game. A later external write always wins at teardown.
	local function set(s,o,key,value)
		local row=s.changed[o]
		if not row then row={} s.changed[o]=row end
		local item=row[key]
		local before=o[key]
		if not item then item={old=before} row[key]=item
		elseif before~=item.last then item.old=before end
		if before~=value then o[key]=value end
		item.last=o[key]
	end
	local function revert(o,key,item)
		if o[key]==item.last then o[key]=item.old end
	end
	local function restore(s)
		for o,row in s.changed do
			for key,item in row do pcall(revert,o,key,item) end
		end
		table.clear(s.changed)
	end
	local function hideNative(s,now)
		local cam=s.cam
		local dome=cam:FindFirstChild(cfg.dome)
		if dome and (dome~=s.dome or now>=(s.nextHide or 0)) then
			s.dome=dome s.nextHide=now+.10
			for _,obj in dome:GetDescendants() do
				if obj:IsA("BasePart") then set(s,obj,"LocalTransparencyModifier",1)
				elseif obj:IsA("SurfaceGui") or obj:IsA("BillboardGui") then set(s,obj,"Enabled",false)
				elseif obj:IsA("Decal") or obj:IsA("Texture") then set(s,obj,"Transparency",1) end
			end
		end
		local bodies=cam:FindFirstChild(cfg.bodies)
		if bodies and bodies:IsA("Folder") then set(s,bodies,"Parent",nil) end
	end
	local function nativeValue(key)
		local row=fog.changed[lighting] and fog.changed[lighting][key]
		return row and lighting[key]==row.last and row.old or lighting[key]
	end
	local function applyFog(c)
		local sky,mist=V.live.ShaderSky,V.live.RiverMist
		local far=nativeValue("FogEnd")
		if sky and sky.resolution and not sky.native then
			if not sky.cam then restore(fog) return end
			local pos=sky.cam.CFrame.Position
			local cl=c and clsLive(c.world,math.floor(pos.X/STUDS),math.floor(pos.Y/STUDS),math.floor(pos.Z/STUDS)) or F_UNK
			if band(cl,F_LIQ+F_UNK)==0 then
				-- The panorama corners are sqrt(3)*radius from the camera.
				local near=skyRadius*math.sqrt(3)+48
				set(fog,lighting,"FogEnd",math.max(far,near+128))
				set(fog,lighting,"FogStart",math.max(nativeValue("FogStart"),near))
				local row=fog.changed[lighting] and fog.changed[lighting].FogColor
				if row then pcall(revert,lighting,"FogColor",row) fog.changed[lighting].FogColor=nil end
				return
			end
		end
		if mist and mist.ready and far>STUDS*10 then
			set(fog,lighting,"FogColor",V.themes[V.theme].mist)
			set(fog,lighting,"FogStart",math.min(far*.18,STUDS*7))
			set(fog,lighting,"FogEnd",math.min(far,STUDS*56))
		else restore(fog) end
	end
	function V.drop(k)
		local s=V.live[k]
		if not s then return end
		V.live[k]=nil
		s.job=nil
		if s.ownedSky then pcall(s.ownedSky.Destroy,s.ownedSky) end
		s.native=nil s.ownedSky=nil
		restore(s)
		if s.root then pcall(s.root.Destroy,s.root) end
		for _,obj in s.effects do pcall(obj.Destroy,obj) end
		for img in s.images do pcall(img.Destroy,img) end
		if k=="ShaderSky" or k=="RiverMist" then restore(fog) end
	end
	function V.reset()
		for _,k in V.keys do V.drop(k) end
	end
	local function root(s,k)
		s.root=Instance.new("Folder")
		s.root.Name="LUCID_"..k
		s.root.Parent=s.cam
		return s.root
	end
	-- LUCID v22. All textures below are computed locally in RGBA, no image IDs.
	local abs,sqrt,sin,cos,exp,max,min,clamp,noise=math.abs,math.sqrt,math.sin,math.cos,math.exp,math.max,math.min,math.clamp,math.noise
	local function smooth(x)
		x=clamp(x,0,1)
		return x*x*(3-2*x)
	end
	local function byte(x)
		return clamp(x+.5,0,255)
	end
	local function pixel(buf,at,r,g,b,a)
		buffer.writeu8(buf,at,byte(r))
		buffer.writeu8(buf,at+1,byte(g))
		buffer.writeu8(buf,at+2,byte(b))
		buffer.writeu8(buf,at+3,byte(a))
	end
	local function mix(a,b,t)
		return a[1]+(b[1]-a[1])*t,a[2]+(b[2]-a[2])*t,a[3]+(b[3]-a[3])*t
	end
	-- Each face is sampled along a unit direction, including the shared edges and poles.
	local function direction(i,u,v)
		local f=1/sqrt(1+u*u+v*v)
		if i==1 then return u*f,v*f,-f end
		if i==2 then return f,v*f,u*f end
		if i==3 then return -u*f,v*f,f end
		if i==4 then return -f,v*f,-u*f end
		if i==5 then return u*f,f,v*f end
		return u*f,-f,-v*f
	end
	local skies={
		-- zenith, upper sky, low sky, horizon, cloud shadows, sunlit edge, sun XYZ and radius
		{{23,56,131},{64,139,220},{255,169,196},{255,222,193},{148,117,185},{255,233,224},.345,.297,-.89,.062},
		{{5,6,27},{25,23,78},{66,68,146},{148,165,215},{31,31,79},{123,199,251},.305,.429,-.85,.108},
		{{26,14,55},{104,40,104},{242,82,72},{255,183,84},{91,35,74},{255,186,87},.37,.247,-.9,.097}
	}
	local function radiance(i,x,y,z)
		local p=skies[i]
		local h=max(0,y)
		local r,g,b
		if h<.12 then r,g,b=mix(p[4],p[3],smooth(h/.12))
		elseif h<.56 then r,g,b=mix(p[3],p[2],smooth((h-.12)/.44))
		else r,g,b=mix(p[2],p[1],smooth((h-.56)/.44)) end
		if y<0 then
			local f=1-.58*smooth(-y)
			return r*f,g*f,b*f
		end
		local dx,dy,dz=x-p[7],y-p[8],z-p[9]
		local d=sqrt(dx*dx+dy*dy+dz*dz)
		local sun=d-p[10]
		local edge=abs(sun)
		local night=i==2
		local light=exp(-d*2.7)
		local glare=exp(-edge*24)
		local n=noise(x*3+13,y*3,z*3-5)
		local m=noise(x*7-4,y*7+4,z*7)
		if night then
			-- A wispy galactic band and a folded, back-lit aurora.
			local milky=exp(-abs(y-.58-.37*x+.19*z+n*.11)*6)
			local density=max(0,.52+n+m*.5+noise(x*28,y*28,z*28)*.18)*milky
			local ridge=y-.35-.17*sin(5*x+3*z)-.08*sin(x*11-z*7)-.081*n
			local beam=.56+.29*sin(34*x+23*z+6*m)+.12*sin(78*z-52*x)
			local glow=exp(-abs(ridge)*(ridge>0 and 5 or 52))*beam*smooth(h*6)
			r+=density*74+glow*4
			g+=density*49+glow*163
			b+=density*105+glow*110
			local silver=glare*103+exp(-edge*116)*139
			r+=silver*.73 g+=silver*.91 b+=silver
			local ring=abs(dy+.21*dx)
			local arc=exp(-ring*155)*exp(-d*2.6)
			r+=arc*51 g+=arc*101 b+=arc*130
			if sun<0 then
				local rim=exp(sun*240)
				r=8+rim*180 g=9+rim*209 b=31+rim*220
			end
		else
			local a=light*94+glare*61
			r+=a g+=a*.72 b+=a*.36
			if sun<0 then
				r=255 g=251 b=i==1 and 245 or 185
			end
		end
		-- Perspective cloud field. Broad silhouettes, broken edges and small turbulent filaments.
		local q=1/(.21+h)
		local u,v=x*q*1.52,z*q*1.52
		local warp=noise(u*.62+6.8,v*.62,-1.7)
		local w=u+warp*.45
		local k=v+warp*.23
		local f=noise(w,k,8.7)+.54*noise(w*2.13,k*2.13,-2.3)+.26*noise(w*4.4,k*4.4,1.3)
			+.135*noise(w*9.1,k*9.1,3.8)+.066*noise(w*18.6,k*18.6,6.6)
		local field=f+.18*sin(4*y+3*x-4*z)+.10-h*.52
		if night then field-=.19 end
		field-=.52*exp(-d*4)
		local wisps=smooth((noise(x*5,y*19+.65*n,z*5)+.46*m-.04)*1.6)*.32
		local cloud=smooth((field+.12)*3.2)
		local opacity=(cloud+(1-cloud)*wisps)*smooth(y*12)*(night and .81 or .95)
		local shade=clamp(.65-field*.82+m*.21+light*.57+n*.3,0,1)
		local cr,cg,cb=mix(p[5],p[6],shade)
		local lining=exp(-abs(field-.015)*10)*(.16+light)*110
		r+=(cr+lining-r)*opacity
		g+=(cg+lining*.71-g)*opacity
		b+=(cb+lining*.42-b)*opacity
		-- Directional star field never changes when the camera rotates.
		if h>.16 and (night or i==3) and sun>0 then
			local scatter=noise(x*167+17,y*167,z*167)
			if scatter>.52 then
				local star=(scatter-.52)*1060*(1-opacity)*smooth((h-.16)*3)*(night and 1 or .42)
				r+=star g+=star b+=star
			end
		end
		local horizon=smooth(y*15)
		return p[4][1]+(r-p[4][1])*horizon,p[4][2]+(g-p[4][2])*horizon,p[4][3]+(b-p[4][3])*horizon
	end
	local function faceRow(buf,i,face,size,j)
		local v=1-2*j/(size-1)
		for a=0,size-1 do
			local r,g,b=radiance(i,direction(face,a*2/(size-1)-1,v))
			pixel(buf,(j*size+a)*4,r,g,b,255)
		end
	end
	local function sprite(kind,x,y)
		local t=x*x+y*y
		if kind=="mist" then
			local ridge=noise(2.2*x,1.8*y,3.18)
			local wav=y+.42*ridge+.085*sin(7*x)
			local fog=noise(4*x,3*wav,2.4)+.44*noise(10*x,6*wav,-3.3)+.25*noise(18*x,12*y,2.08)
			local veil=exp(-wav*wav*6)*smooth(1-x*x)*smooth(1-y*y)
			return 255,255,255,255*veil*clamp(.55+fog*.64,.04,1)
		elseif kind=="petal" then
			y=y*1.14-.045
			local u=x-.21*y*y+.045
			local a=abs(u)
			local cut=smooth((.85-y*y-2.67*u*u-.26*y-.37*exp(-a*16)*max(0,-y))*18)
			local fold=exp(-abs(u+.022*sin(6*y))*23)
			local shade=clamp(.39+.47*u-.31*y+.19*sin(6*u-2*y),0,1)
			return 255,112+127*shade+fold*36,166+79*shade+fold*22,255*cut
		elseif kind=="wing" then
			local u=abs(x)
			local top=((u-.45)/.385)^2+((y+.28+.54*(u-.42))/.34)^2
			local tip=((u-.34)/.31)^2+((y-.28-.28*(u-.34))/.25)^2
			local outline=min(top,tip)
			local mask=smooth((1-outline)*11)*smooth(u*19)
			local line=abs(sin(math.atan2(y,u)*9+u*1.9))
			local ink=smooth((line-.04)*5)*smooth((1-outline)*3.9)
			local spot=exp(-((u-.59)^2+(y+.36)^2)*81)
			local body=exp(-x*x*1280-y*y*14)
			local halo=exp(-4.5*t)*.46
			return 55+ink*62+spot*149+body*179,94+ink*119+spot*74+body*182,253,255*min(1,body+mask+halo)
		elseif kind=="leaf" then
			local u=x+.19*sin(3*y)
			local a=abs(u)
			local inside=smooth((.34*(1-y*y*1.39)-a)*24)
			local line=exp(-a*29)
			local vein=exp(-abs(sin(14*y+9*a))*6)
			return 255,107+83*(u+.3)+line*60+32*vein,40+58*line+32*vein,255*inside
		else
			local cross=exp(-abs(x*y)*108-4.1*t)
			local core=exp(-t*142)
			local glow=exp(-t*8)
			return 255,255,255,min(255,255*core+110*glow+cross*181)
		end
	end
	local function spriteRow(buf,kind,w,h,j)
		for col=0,w-1 do
			local r,g,b,a=sprite(kind,col*2/(w-1)-1,j*2/(h-1)-1)
			pixel(buf,4*(j*w+col),r,g,b,a)
		end
	end
	-- Dump_121052588875852, Client.UI.Gfx and Client.CombatEffects26 use this pixel upload path.
	local function upload(s,buf,w,h)
		local size=Vector2.new(w,h)
		local image=game:GetService("AssetService"):CreateEditableImage({Size=size})
		if not image then return nil end
		s.images[image]=true
		image:WritePixelsBuffer(Vector2.new(0,0),size,buf)
		return {source=image,content=Content.fromObject(image)}
	end
	local function free(s,img)
		if img then
			s.images[img.source]=nil
			img.source:Destroy()
		end
	end
	local function spriteTexture(s,kind,w,h)
		local buf=buffer.create(w*h*4)
		for j=0,h-1 do
			spriteRow(buf,kind,w,h,j)
			if j%4==3 then coroutine.yield() end
		end
		local data=upload(s,buf,w,h)
		assert(data,"Нет памяти для текстуры "..kind)
		return data.content
	end
	local function skyFaces(s,p)
		local radius=skyRadius
		local faces={}
		for i=1,6 do
			local normal=v3(direction(i,0,0))
			local up=i<=4 and v3(0,1,0) or v3(0,0,i==5 and 1 or -1)
			local part=plane(s.root,"Atmosphere"..i,v3(radius*2+.15,radius*2+.15,.05))
			local surface=make("SurfaceGui",part,{Face=Enum.NormalId.Front,LightInfluence=0,AlwaysOnTop=false,
				SizingMode=Enum.SurfaceGuiSizingMode.FixedSize,CanvasSize=Vector2.new(896,896),MaxDistance=5000})
			local image=make("ImageLabel",surface,{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,BorderSizePixel=0})
			faces[i]={image=image,part=part,cf=CFrame.lookAt(normal*radius,v3(0,0,0),up)}
		end
		s.faces=faces
	end
	local function lightingFX(s,p)
		if s.effects[1] then return end
		s.effects[1]=make("ColorCorrectionEffect",s.cam,{Name="LucidLight",TintColor=p.tint,Contrast=.035,Saturation=.06})
		s.effects[2]=make("BloomEffect",s.cam,{Name="LucidBloom",Intensity=.115,Size=18,Threshold=1.16})
	end
	local function clearNative(s)
		if s.ownedSky then pcall(s.ownedSky.Destroy,s.ownedSky) end
		for _,obj in s.nativeTargets or {} do
			local row=s.changed[obj]
			if row then
				for key,item in row do pcall(revert,obj,key,item) end
				s.changed[obj]=nil
			end
		end
		s.native=nil s.ownedSky=nil s.nativeTargets=nil
	end
	local function installNative(s,staged)
		local sky=lighting:FindFirstChildOfClass("Sky")
		local ok,err=pcall(function()
			if not sky then
				sky=Instance.new("Sky")
				s.ownedSky=sky
				sky.Name="LucidCustomSky"
			end
			s.nativeTargets=s.nativeTargets or {}
			if not table.find(s.nativeTargets,sky) then table.insert(s.nativeTargets,sky) end
			for i,key in skyFields do
				set(s,sky,key,staged[i].content)
				assert(sky[key]==staged[i].content,"Sky content rejected")
			end
			set(s,sky,"CelestialBodiesShown",false)
			set(s,sky,"StarCount",0)
			if not sky.Parent then sky.Parent=lighting end
		end)
		if not ok then
			clearNative(s)
			s.nativeFailure=tostring(err)
			return false
		end
		s.native=sky
		return true
	end
	local function skyBake(s,p)
		root(s,"Panorama")
		local theme=V.theme
		local final=V.light and 224 or 448
		for _,size in {64,final} do
			local buf=buffer.create(size*size*4)
			local staged={}
			for i=1,6 do
				for y=0,size-1 do
					faceRow(buf,theme,i,size,y)
					if y%2==1 then
						s.progress=size==64 and 0 or math.floor(((i-1)*size+y+1)*100/(6*size))
						coroutine.yield()
					end
				end
				staged[i]=upload(s,buf,size,size)
				if not staged[i] then
					for _,img in staged do free(s,img) end
					if not s.resolution then error("Недостаточно памяти для неба") end
					s.progress=nil s.lowMemory=true
					return
				end
				coroutine.yield()
			end
			local native=V.nativeSky and not s.nativeFailure and installNative(s,staged)
			if not native then
				if s.native then clearNative(s) end
				if not s.faces then skyFaces(s,p) end
				for i,q in s.faces do q.image.ImageContent=staged[i].content end
			end
			for _,img in s.textures or {} do free(s,img) end
			s.textures=staged
			if s.faces then
				for i,q in s.faces do q.data=staged[i] end
			end
			lightingFX(s,p)
			s.resolution=size
			coroutine.yield()
		end
		s.progress=nil
	end
	-- Limit work per frame. A dropped scene owns the coroutine and all of its staged images.
	local function bake(s,p,fn)
		if s.ready then return end
		if not s.job then s.job=coroutine.create(function() fn(s,p) end) end
		local deadline=os.clock()+(V.light and .0016 or .0027)
		for _=1,32 do
			local ok,err=coroutine.resume(s.job)
			if not ok then error(err) end
			if coroutine.status(s.job)=="dead" then s.job=nil s.ready=true break end
			if os.clock()>=deadline then break end
		end
	end
	function V.ShaderSky(s,c,now,p)
		bake(s,p,skyBake)
		if not s.resolution then return end
		s.start=s.start or now
		if s.native and s.native.Parent~=lighting then
			if not installNative(s,s.textures) then
				skyFaces(s,p)
				for i,q in s.faces do q.image.ImageContent=s.textures[i].content q.data=s.textures[i] end
			end
		end
		if s.faces then
			local yaw=CFrame.Angles(0,(now-s.start)*.004,0)
			local pos=s.cam.CFrame.Position
			for _,f in s.faces do f.part.CFrame=yaw*f.cf+pos end
		end
		hideNative(s,now)
	end
	-- An attachment in world space holds a hand-drawn sprite. Scale units are studs.
	local function spriteInstance(s,content,kind,w,h,color)
		local anchor=make("Attachment",s.field,{Name=kind})
		local board=make("BillboardGui",anchor,{Name="Brush",Adornee=anchor,AlwaysOnTop=false,
			Size=UDim2.fromScale(w,h),LightInfluence=0,MaxDistance=130})
		local image=make("ImageLabel",board,{AnchorPoint=Vector2.new(.5,.5),Position=UDim2.fromScale(.5,.5),
			Size=UDim2.fromScale(1,1),BackgroundTransparency=1,ImageContent=content,ImageColor3=color,ImageTransparency=1})
		return {anchor=anchor,board=board,image=image,kind=kind}
	end
	local function spawn(s,q,base,now,first)
		local rng=s.rng
		local fog=q.kind=="mist"
		local a=rng:NextNumber(0,math.pi*2)
		local r=rng:NextNumber(fog and 9 or 3,fog and 43 or 25)
		local h=fog and rng:NextNumber(.18,1.3) or rng:NextNumber(1.7,10)
		q.origin=base+v3(r*cos(a),h,r*sin(a))
		q.phase=a q.speed=rng:NextNumber(.74,1.3)
		q.life=fog and rng:NextNumber(11,19) or rng:NextNumber(5,10)
		q.born=first and now-q.life*rng:NextNumber(0,.94) or now
	end
	local function brushBake(s,p)
		local fog=s.kind=="RiverMist"
		s.rng=Random.new(fog and 12771 or 4177)
		local kind=fog and "mist" or p.brush
		local texture=spriteTexture(s,kind,fog and 192 or 80,fog and 64 or 80)
		local star=not fog and spriteTexture(s,"star",56,56)
		s.field=plane(root(s,fog and "Veil" or "Petals"),"Origin",v3(1,1,1))
		s.motes={}
		local count=fog and (V.light and 9 or 17) or (V.light and 31 or 68)
		for j=1,count do
			local light=not fog and j%3==0
			local w=fog and s.rng:NextNumber(19,38) or s.rng:NextNumber(.22,.55)
			if kind=="wing" and not light then w*=1.6 end
			local hue=fog and p.mist or light and p.dust or rgb(255,255,255)
			s.motes[j]=spriteInstance(s,light and star or texture,light and "star" or kind,w,fog and w*.18 or w,hue)
			if j%10==0 then coroutine.yield() end
		end
	end
	local function drift(s,c,now,p)
		bake(s,p,brushBake)
		if not s.ready or now<(s.next or 0) then return end
		s.next=now+(V.light and 1/30 or 1/60)
		local base=v3(c.sim.x,c.sim.y,c.sim.z)*STUDS
		local cam=s.cam.CFrame.Position
		s.field.Position=base
		for _,q in s.motes do
			if not q.born or now>=q.born+q.life or (q.origin-base).Magnitude>58 then
				spawn(s,q,base,now,not q.born)
			end
			local age=now-q.born
			local t=age/q.life
			local a=q.phase
			local f=age*q.speed+a
			local delta,roll,alpha
			local fade=smooth(min(t,1-t)*5)
			if q.kind=="mist" then
				delta=v3(age*.56,.09*sin(f*.52),1.6*sin(f*.26))
				roll=1.8*sin(f*.24)
				alpha=.35*fade
			elseif q.kind=="wing" then
				delta=v3(2.6*sin(f*1.25),.57*cos(f*1.9)+.24*sin(f*4),1.85*cos(f*.85))
				q.image.Size=UDim2.fromScale(.22+.78*abs(cos(f*8)),1)
				roll=sin(f*1.9)*24
				alpha=.98*fade
			elseif q.kind=="star" then
				delta=v3(.72*sin(f),age*.36,.8*cos(f*.64))
				roll=f*31
				alpha=fade*(.54+.43*sin(f*2.7))
			else
				delta=v3(age*.52+1.6*sin(f*1.3),2.7-age*.79+.37*sin(2*f),1.45*cos(f*.82))
				q.image.Size=UDim2.fromScale(.25+.75*abs(cos(f*1.63)),1)
				roll=67*sin(f)+age*32
				alpha=.96*fade
			end
			local world=q.origin+delta
			local distance=(world-cam).Magnitude
			local near=q.kind=="mist" and 7 or 2
			q.anchor.Position=world-base
			q.image.Rotation=roll
			q.image.ImageTransparency=1-alpha*smooth((distance-near)/near)
		end
	end
	V.WorldFX=drift
	V.RiverMist=drift
	local function finite(x)
		return type(x)=="number" and x==x and math.abs(x)<1e8
	end
	local function update(s,c,now,p,k)
		if k=="RiverMist" then
			local pos=s.cam.CFrame.Position
			local cl=clsLive(c.world,math.floor(pos.X/STUDS),math.floor(pos.Y/STUDS),math.floor(pos.Z/STUDS))
			if band(cl,F_LIQ+F_UNK)~=0 then V.drop(k) return end
		end
		V[k](s,c,now,p)
	end
	function V.step(now)
		if not (State.ShaderSky or State.RiverMist or State.WorldFX) then restore(fog) return end
		local cam,c=workspace.CurrentCamera,ctl
		if not cam or not ctlValid(c) or LP:GetAttribute("MC_Dead")==true or not (finite(c.sim.x) and finite(c.sim.y) and finite(c.sim.z)) then
			V.reset() return
		end
		local dim=LP:GetAttribute("MC_Dimension")
		for _,k in V.keys do
			local s=V.live[k]
			if s and (not State[k] or s.cam~=cam or s.world~=c.world or s.dim~=dim) then V.drop(k) s=nil end
			if not State[k] then continue end
			if not s then
				s={cam=cam,world=c.world,dim=dim,changed={},effects={},images={},kind=k}
				V.live[k]=s
			end
			if not Panel.guard(k,update,s,c,now,V.themes[V.theme],k) then
				V.drop(k) State[k]=false
				Panel.guard("visual switches",Panel.paint)
				setStatus(k.." · ошибка, отключено")
			end
		end
		applyFog(c)
	end
end

Visuals.init()
Visuals.init=nil

-- Auto Base: the same native digCell/Interaction.pick pipeline as Netherite.
-- Excavation is bounded to a rectangular footprint and measured interaction reach.
Panel.base={width=10,height=6,length=15,note="Готов к запуску",cleared=0,total=900}
;(function()
	local B=Panel.base
	local cfg=CONFIG.Base
	local Safezone=req(Shared,"Runtime","Safezone")
	local Border=req(Shared,"Runtime","Border")
	local function finite(n) return type(n)=="number" and n==n and math.abs(n)<math.huge end
	local function allowed(x,z)
		return type(Safezone)=="table" and type(Safezone.clientContains)=="function" and not Safezone.clientContains(x,z)
			and type(Border)=="table" and type(Border.get)=="function" and type(Border.clientDim)=="function" and type(Border.blockOk)=="function"
			and Border.blockOk(Border.get(Border.clientDim()),x,z)
	end
	function B.setSize(axis,value)
		if B.job or axis~="width" and axis~="height" and axis~="length" then return false end
		local n=tonumber(value)
		local lo,hi=axis=="height" and 2 or 1,axis=="height" and cfg.maxHeight or cfg.maxSide
		if not finite(n) or n%1~=0 or n<lo or n>hi then return false end
		local w,h,l=B.width,B.height,B.length
		if axis=="width" then w=n elseif axis=="height" then h=n else l=n end
		if w*h*l>cfg.maxVolume then return false end
		B[axis]=n B.total=w*h*l B.cleared=0
		return true
	end
	function B.geometry(x,y,z,yaw,w,h,l)
		local heading=((floor(yaw/90+.5)+1)%4+1)
		local d=HEADINGS[heading]
		local job={x=x,y=y,z=z,fx=d[1],fz=d[2],rx=d[2],rz=-d[1],w=w,h=h,l=l,
			lo=-floor((w-1)/2),hi=w-1-floor((w-1)/2),path={},i=1,seen={},cleared=0,total=w*h*l,pass=1}
		local function append(u,v)
			local cx,cz=x+job.rx*u+job.fx*v,z+job.rz*u+job.fz*v
			table.insert(job.path,{x=cx,y=y,z=cz,u=u,v=v,key=key3(cx,y,cz)})
		end
		-- Enter in the middle of row 0. Go to one edge, back along that cleared
		-- row, then snake through successive rows without non-adjacent jumps.
		for u=0,job.hi do append(u,0) end
		for u=job.hi-1,job.lo,-1 do append(u,0) end
		for v=1,l-1 do
			if v%2==1 then for u=job.lo,job.hi do append(u,v) end
			else for u=job.hi,job.lo,-1 do append(u,v) end end
		end
		return job
	end
	function B.inside(j,x,y,z)
		local dx,dz=x-j.x,z-j.z
		local u=dx*j.rx+dz*j.rz
		local v=dx*j.fx+dz*j.fz
		return u>=j.lo and u<=j.hi and v>=0 and v<j.l and y>=j.y and y<j.y+j.h
	end
	function B.canDig(c,x,y,z)
		local j=B.job
		local t=j and j.target
		return j~=nil and t~=nil and c==j.owner and c.world==j.world and B.inside(j,x,y,z)
			and t.x==x and t.y==y and t.z==z and allowed(x,z)
	end
	local function floorOK(w,x,y,z)
		local cl=clsLive(w,x,y-1,z)
		return solidFloor(cl) and band(cl,F_FALL)==0
	end
	local function loaded(w,x,z) return world_isLoaded(w,x,z) end
	local function cellOK(c,x,y,z)
		if not loaded(c.world,x,z) then return false,"Чанк не загружен" end
		local cl=clsLive(c.world,x,y,z)
		if band(cl,F_UNK+F_LIQ+F_HAZ)~=0 or dangerNearLive(c.world,x,y,z) then return false,"Лава, жидкость или опасный блок" end
		if not allowed(x,z) then return false,"Защищённая зона / граница мира" end
		if not isPassable(cl) then
			if band(cl,F_UNB+F_AVOID)~=0 then return false,"Неподходящий или защищённый блок" end
			-- Do not remove the last support under an out-of-volume gravity block.
			local j=B.job
			if j and y==j.y+j.h-1 and band(clsLive(c.world,x,y+1,z),F_FALL)~=0 then return false,"Сыпучий потолок за границей базы" end
		end
		return true,cl
	end
	function B.prepare(c)
		if not c or not Rescue.canAct(c) or not interValid(inter) then return nil,"Дождись свободного ввода" end
		if not bestTool("pickaxe") then return nil,"Нужна кирка в хотбаре" end
		if type(inter.reach)~="function" or type(inter.pick)~="function" or not BlockRaycast then return nil,"Нет API взаимодействия" end
		local x,y,z=curCell(c)
		if not finite(c.yaw) or not loaded(c.world,x,z) or c.sim.onGround~=true or math.abs(c.sim.y-y)>.15 or not floorOK(c.world,x,y,z) then return nil,"Встань на ровный твёрдый пол" end
		local w,h,l=B.width,B.height,B.length
		if w<1 or l<1 or h<2 or w>cfg.maxSide or l>cfg.maxSide or h>cfg.maxHeight or w*h*l>cfg.maxVolume then return nil,"Размер вне допустимого диапазона" end
		local _,ey=c:eyePos()
		local reach=inter:reach()
		if not finite(ey) or not finite(reach) or reach<=0 then return nil,"Неизвестна дальность копки" end
		local maxH=math.min(cfg.maxHeight,math.floor(ey-y+reach-.25)+1)
		if h>maxH then return nil,("С пола достижимо до %d блоков в высоту"):format(math.max(0,maxH)) end
		if y<MIN_Y or y+h>MAX_Y then return nil,"Высота выходит за границы мира" end
		if not allowed(x,z) then return nil,"Старт в защищённой зоне" end
		local j=B.geometry(x,y,z,c.yaw,w,h,l)
		j.owner,j.world,j.dim=c,c.world,LP:GetAttribute("MC_Dimension")
		return j
	end
	function B.start(j)
		PlayerTools.reset()
		ExplosiveAura.reset()
		Retry.clear()
		Explore.reset()
		Farm.pause()
		Chorus.reset()
		Buried.reset()
		Eat.stop()
		releaseKeys()
		dropTarget(nil)
		Brain.fleeing=false
		State.Mine,State.Netherite,State.Chorus,State.AutoBase=false,false,false,true
		B.job,B.cleared,B.total=j,0,j.total
		B.note="Копаю область"
		B.nextAt=0
		refreshUi()
		setStatus(("Auto Base · %d × %d × %d"):format(j.w,j.h,j.l))
	end
	function B.stop(note)
		if B.job or State.AutoBase then
			State.AutoBase=false
			B.job=nil
			releaseKeys()
			digReset()
			clearPath()
			B.note=note or "Остановлена"
			refreshUi()
			setStatus("Auto Base · "..B.note)
		end
	end
	local function pause(j,note,now,delay)
		j.target,j.moveSince,j.moveBest,j.clearSince=nil,nil,nil,nil
		releaseKeys() digReset()
		B.note=note
		B.nextAt=now+(delay or .25)
		statusOnce("Auto Base · "..note)
	end
	local function cellStatus(p,y)
		return ("%d, %d, %d"):format(p.x,y,p.z)
	end
	local function render(j,now)
		if not State.Path then return end
		local t=j.target
		local tag=j.i..":"..(t and key3(t.x,t.y,t.z) or "move")
		if j.renderTag~=tag or not Render.route then
			local path={}
			for i=j.i,math.min(#j.path,j.i+15) do
				local p=j.path[i]
				local breaks={}
				if i==j.i then
					for h=0,j.h-1 do
						if not isPassable(clsLive(j.world,p.x,j.y+h,p.z)) then table.insert(breaks,{p.x,j.y+h,p.z}) end
					end
				end
				path[#path+1]={x=p.x,y=j.y,z=p.z,breaks=breaks}
			end
			local x,y,z=curCell(j.owner)
			drawPath(path,1,x,y,z)
			j.renderTag=tag
		end
		Render.drawAt=now
	end
	local function dig(j,c,p,y,dt,now)
		local ok,cl=cellOK(c,p.x,y,p.z)
		if not ok then pause(j,cl.." · "..cellStatus(p,y),now,1) return false end
		if isPassable(cl) then
			local t=j.target
			if t and t.x==p.x and t.y==y and t.z==p.z then j.target=nil setAttack(false) digReset() end
			return true
		end
		j.clearSince=nil
		local id=c.world:getBlock(p.x,y,p.z)
		local name=normId(BlockRegistry.name(id)) or ""
		if type(inter.survival.blockRestricted)=="function" and inter.survival:blockRestricted("break",id) then pause(j,"Игра запрещает ломать этот блок",now,1) return false end
		if not j.target or j.target.x~=p.x or j.target.y~=y or j.target.z~=p.z then
			digReset()
			j.target={x=p.x,y=y,z=p.z}
		end
		-- Prefer the actual tools owned by the player; never require a shovel
		-- for dirt or gravel when only a pickaxe is available.
		local soil=Falling.shovelBlock(id) or name:find("dirt",1,true) or name=="grass_block" or name=="soul_sand" or name=="soul_soil" or name=="clay"
		local wood=name:match("_log$") or name:match("_wood$") or name:match("_planks$")
		Dig.tool=soil and bestTool("shovel") and "shovel" or wood and bestTool("axe") and "axe" or "pickaxe"
		releaseMove()
		local result=digCell(c,dt,p.x,y,p.z,false)
		B.note="Копаю · "..cellStatus(p,y)
		if result=="stalled" or result=="unsafe" then pause(j,"Блок не отвечает · "..cellStatus(p,y),now,2) end
		return false
	end
	local function verify(j,c,now)
		releaseKeys()
		j.target=nil
		B.note="Проверяю всю область"
		-- All columns, not just ones that were previously marked complete.
		j.verify=j.verify or {u=j.lo,v=0,h=0,count=0,remaining=0}
		local v=j.verify
		for _=1,cfg.verifyBudget do
			local x,z=j.x+j.rx*v.u+j.fx*v.v,j.z+j.rz*v.u+j.fz*v.v
			if not loaded(c.world,x,z) then B.note="Проверка · жду загрузку чанка" return end
			if isPassable(clsLive(c.world,x,j.y+v.h,z)) then v.count+=1 else v.remaining+=1 end
			v.h+=1
			if v.h>=j.h then v.h=0 v.u+=1 end
			if v.u>j.hi then v.u=j.lo v.v+=1 end
			if v.v>=j.l then
				B.cleared=v.count
				if v.remaining==0 then B.stop("Готово · "..j.total.." клеток") return end
				if j.pass<cfg.maxPasses then
					local rev={}
					for i=#j.path,1,-1 do rev[#rev+1]=j.path[i] end
					j.path,j.i,j.verify,j.seen,j.cleared,j.pass=rev,1,nil,{},0,j.pass+1
					j.renderTag=nil B.cleared=0 B.note="Повторная расчистка"
				else
					B.stop("Остались блоки: "..v.remaining)
				end
				return
			end
		end
	end
	function B.tick(c,dt,now)
		local j=B.job
		if not j then B.stop("Нет области") return end
		if j.owner~=c or j.world~=c.world or j.dim~=LP:GetAttribute("MC_Dimension") then B.stop("Мир сменился") return end
		if not Rescue.canAct(c) or Eat.active or LP:GetAttribute("MC_Dead")==true then pause(j,"Ожидаю свободный ввод",now,.1) return end
		local hp=LP:GetAttribute("MC_Health")
		if finite(hp) and hp<=CONFIG.Rescue.lowHp then pause(j,"Низкое здоровье",now,1) return end
		if #Threats.list>0 or Rescue.inLava(c) then pause(j,"Угроза рядом · остановка",now,1) return end
		if not bestTool("pickaxe") then pause(j,"Нет кирки в хотбаре",now,1) return end
		if now<(B.nextAt or 0) then releaseKeys() return end
		local x,y,z=curCell(c)
		if y~=j.y or not B.inside(j,x,y,z) then B.stop("Игрок вышел за пределы области") return end
		local buried=Buried.target(c)
		if buried then
			if not B.inside(j,buried.x,buried.y,buried.z) then pause(j,"Гравий за пределами области",now,1) return end
			dig(j,c,buried,buried.y,dt,now)
			return
		end
		if j.i>#j.path then clearPath() verify(j,c,now) return end
		local p=j.path[j.i]
		local distance=math.abs(x-p.x)+math.abs(z-p.z)
		if distance>1 then B.stop("Игрок ушёл с маршрута · запусти заново") return end
		if not loaded(c.world,p.x,p.z) then pause(j,"Чанк не загружен",now,.5) return end
		if not floorOK(c.world,p.x,j.y,p.z) then pause(j,"Нет безопасного пола · "..cellStatus(p,j.y-1),now,1) return end
		-- Always clear feet/head before advancing. An unexpected fallen block
		-- is dug again instead of walking into it. Never dig below the room.
		for _,h in {1,0} do
			if not dig(j,c,p,j.y+h,dt,now) then render(j,now) return end
		end
		local dx,dz=c.sim.x-p.x-.5,c.sim.z-p.z-.5
		local d2=dx*dx+dz*dz
		if distance~=0 or d2>cfg.centerTolerance^2 then
			j.target=nil j.clearSince=nil setAttack(false) digReset()
			if Falling.inColumn(p.x,j.y,p.z) then pause(j,"Жду падение гравия",now,CONFIG.GravelSettleSec) return end
			if not j.moveBest or d2<j.moveBest-.02 then j.moveBest,j.moveSince=d2,now end
			if now-(j.moveSince or now)>cfg.moveTimeout then pause(j,"Проход не выполняется · повтор",now,1) return end
			walkToward(c,dt,p.x+.5,p.z+.5,false,false)
			B.note="Перехожу в соседнюю колонку"
			render(j,now) return
		end
		releaseMove()
		j.moveSince,j.moveBest=nil,nil
		for h=2,j.h-1 do
			if not dig(j,c,p,j.y+h,dt,now) then render(j,now) return end
		end
		-- Let falling entities settle before considering the column cleared.
		if Falling.inColumn(p.x,j.y,p.z) then j.clearSince=nil pause(j,"Жду оседание блоков",now,CONFIG.GravelSettleSec) return end
		if not j.clearSince then j.clearSince=now return end
		if now-j.clearSince<cfg.confirmSec then return end
		j.clearSince,j.target=nil,nil
		setAttack(false) digReset()
		if not j.seen[p.key] then j.seen[p.key]=true j.cleared+=j.h B.cleared=j.cleared end
		j.i+=1 j.renderTag=nil
	end
end)()

local function setFlag(k, on)
	if destroyed then
		return
	end
	if k=="AutoBase" then
		if not on then Panel.base.stop("Остановлена") return end
		local c=ensureController()
		local ok,j,why=pcall(Panel.base.prepare,c)
		if not ok then
			Panel.base.note="Ошибка проверки области"
			Panel.guard("Auto Base prepare",function() error(j) end)
			setStatus("Auto Base · "..Panel.base.note)
			return
		end
		if not j then Panel.base.note=why setStatus("Auto Base · "..why) return end
		Panel.base.start(j)
		return
	end
	if on and (k == "Xray" or k == "Mine" or k == "Chorus" or k == "Craft" or k == "Fly" or k == "Netherite") then
		local c, err = ensureController()
		if not c then
			setStatus("нужно быть в мире" .. (err and (" (" .. err .. ")") or ""))
			return
		end
	end
	if on and (k=="CrystalAura" or k=="AnchorAura") and not ExplosiveAura.available(k) then return setStatus("Аура: игровые модули недоступны") end
	if k=="CrystalAura" or k=="AnchorAura" then
		ExplosiveAura.reset()
		if on then State[k=="CrystalAura" and "AnchorAura" or "CrystalAura"]=false end
	end
	if on and (k=="KillAura" or k=="PlayerESP") and not PlayerTools.available() then return setStatus("PlayerPose недоступен") end
	if on and k=="PlayerESP" and not PlayerTools.overlay then return setStatus("Player ESP: экран недоступен") end
	if on and StorageCount[k]==0 then return setStatus("ESP: тип блока не найден в этой сборке") end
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
	if on and (k=="Mine" or k=="Netherite" or k=="Chorus") and not (State.Mine or State.Netherite or State.Chorus) then
		if not Loot.begin() then return setStatus("Дождись загрузки инвентаря и освободи курсор") end
		Loot.mode=k
	end
	if k=="Sell" and not on and Seller.phase~="idle" then sellFinish("Продажа остановлена",true) end
	if k=="Eat" and on and (not OwnData or type(OwnData.get)~="function" or not FoodRules or type(FoodRules.food)~="function") then return setStatus("Auto Eat: API еды недоступен") end
	if (k=="Eat" and not on) or k=="Fly" or (k=="AntiDie" and not on) then Eat.stop() end
	if k=="AntiDie" or k=="Fly" then Rescue.reset() Rescue.nextSwap=0 end
	if k=="AutoTotem" and not State.AntiDie then Rescue.nextSwap=0 end
	if on and State.AutoBase and (k=="Mine" or k=="Netherite" or k=="Chorus" or k=="Craft" or k=="Fly") then Panel.base.stop("Выбран другой режим") end
	State[k] = on
	if not on and Visuals.live[k] then Visuals.drop(k) end
	if k=="KillAura" or k=="SilentAim" then PlayerTools.reset() end
	if k=="PlayerESP" or k=="PlayerNames" or k=="PlayerBoxes" then PlayerTools.clear() end
	if k=="Mine" or k=="Netherite" or k=="Chorus" or k=="Fly" then
		Buried.reset()
		Retry.clear()
		Farm.pause()
		Explore.reset()
		if k=="Fly" and on then releaseKeys() dropTarget(nil) end
	end
	if k=="StorageESP" or StorageCount[k]~=nil or k=="ESPTracers" then
		if not StorageESP.active() then StorageESP.clear()
		elseif ctl and StorageESP.world==ctl.world then StorageESP.refresh(ctl) end
		if not State.ESPTracers then StorageESP.hideLines() end
	elseif k == "Xray" then
		if on then
			Scanner.lastStart = -1e9
			applyMarkers(Scanner.found)
		else
			clearMarkers()
		end
	elseif k == "Mine" or k == "Chorus" or k == "Netherite" then
		Miner.pickRetryAt=0
		Falling.nextSwap,Falling.step,Falling.quietUntil=0,nil,nil
		Scanner.waitUntil=State.Netherite and (os.clock()+CONFIG.FirstScanWait) or nil
		releaseKeys()
		if k=="Mine" or k=="Netherite" then
			Scanner.running,Scanner.ready,Scanner.found=nil,false,{}
			clearMarkers()
		end
		if k=="Chorus" then
			Chorus.reset()
			Scanner.running,Scanner.ready=nil,false
		end
		Miner.blacklist = {}
		dropTarget(nil)
		Explore.goal = nil
		Nav.blocked = {}
		Scanner.lastStart = -1e9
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
		setStatus("Horizon · прыжок вверх, приседание вниз")
	else
		setStatus(k .. (on and ": ВКЛ" or ": ВЫКЛ"))
	end
end

local function stopAll()
	Panel.base.stop("Остановлена")
	Visuals.reset()
	Buried.reset()
	Rescue.reset()
	Eat.stop()
	if Seller.phase~="idle" then sellFinish("Продажа остановлена",true) end
	Retry.clear()
	Explore.reset()
	Farm.pause()
	Scanner.running,Scanner.ready,Scanner.found,Scanner.lastStart=nil,false,{},-math.huge
	Chorus.reset()
	Flight.reset()
	Craft.status("")
	for k in State do
		if StorageCount[k]==nil and k~="ESPTracers" and k~="PlayerNames" and k~="PlayerBoxes" and k~="SilentAim" and k~="AuraFast" then State[k] = false end
	end
	Craft.abort = true
	ExplosiveAura.reset("Выключены")
	PlayerTools.reset()
	PlayerTools.clear()
	StorageESP.clear()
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
local Progress={last=0}
function Progress.reset(c,now)
	Progress.world=c and c.world
	Progress.x,Progress.y,Progress.z=c and c.sim.x,c and c.sim.y,c and c.sim.z
	Progress.dug,Progress.last=Farm.confirmed,now
	Progress.best={}
end
function Progress.recover(c,now,reason)
	local step=Nav.path and Nav.path[Nav.i]
	local nether=Depth.active()
	if step then
		Nav.blockCell(step.x,step.y,step.z)
		Nav.blockCell(step.x,step.y+1,step.z)
		if nether then
			Nav.blocked[key3(step.x,step.y,step.z)]=now+CONFIG.NetherRecoverTtl
			Nav.blocked[key3(step.x,step.y+1,step.z)]=now+CONFIG.NetherRecoverTtl
		end
	end
	if nether then
		local pending=Retry.waiting or Retry.last or Panel.digAim
		if pending and pending.world==c.world then Nav.blocked[key3(pending.x,pending.y,pending.z)]=now+CONFIG.NetherRecoverTtl end
		Falling.step,Falling.since,Falling.quietUntil=nil,nil,nil
		Explore.loadKey,Explore.loadSince=nil,nil
		Depth.goal=nil
		Miner.nearAt=0
		Scanner.lastStart=-math.huge
	end
	Retry.clear()
	releaseKeys()
	dropTarget(nether and CONFIG.NetherRecoverTtl or 30)
	Explore.goal,Explore.waitUntil=nil,0
	Progress.reset(c,now)
	setStatus(reason or "Нет прогресса · перестраиваю маршрут")
end
function Progress.tick(c,now)
	if Progress.world~=c.world or Progress.dug~=Farm.confirmed or Progress.x==nil then
		Progress.reset(c,now)
		return
	end
	local dx,dy,dz=c.sim.x-Progress.x,c.sim.y-Progress.y,c.sim.z-Progress.z
	if dx*dx+dy*dy+dz*dz>=0.25 then Progress.reset(c,now) return end
	local nether=Depth.active()
	if nether then
		-- Only NEW progress on a particular block extends the timer. Re-starting
		-- the same failed block from zero must not keep the watchdog alive forever.
		if Dig.key and Dig.id and Dig.progressAt and Dig.progressAt>Progress.last and type(Dig.progress)=="number" then
			local key=Dig.key..":"..tostring(Dig.id)
			if Dig.progress>(Progress.best[key] or 0)+1e-6 then
				Progress.best[key]=Dig.progress
				Progress.last=Dig.progressAt
			end
		end
		if now>=(Progress.nextSweep or 0) then
			Progress.nextSweep=now+CONFIG.NetherCacheSweep
			for _,map in {Nav.blocked,Miner.blacklist,Miner.planFailed} do
				for k,untilAt in map do if untilAt<=now then map[k]=nil end end
			end
		end
	end
	if now-Progress.last>=(nether and CONFIG.NetherProgressTimeout or CONFIG.ProgressTimeout) then Progress.recover(c,now) return true end
end
function Progress.pause(c,now)
	clearPath()
	Progress.reset(c,now)
end

local function farmFrame(dt)
	if destroyed then
		return
	end
	PlayerTools.plan=nil
	local c = ensureController()
	local now=os.clock()
	if ExplosiveAura.job then
		if not Panel.guard("Explosive guard",ExplosiveAura.guard,c,now) then ExplosiveAura.reset("Ошибка контроля",now,false) end
	end
	Flight.check(c)
	local dimension=LP:GetAttribute("MC_Dimension")
	updateHeightBounds()
	if lastWorld and (not c or lastWorld ~= c.world or lastDimension~=dimension) then
		Panel.base.stop("Мир сменился")
		PlayerTools.reset()
		PlayerTools.clear()
		Buried.reset()
		Rescue.reset() Rescue.nextSwap=0
		Eat.stop()
		if Seller.phase~="idle" then Seller.fail("Мир сменился; сделка отменена") end
		Progress.reset(c,now)
		Retry.clear()
		Explore.reset()
		Farm.pause()
		Nav.blocked,Miner.blacklist={},{}
		Threats.list,Threats.updatedAt,Threats.lastSeen={},-math.huge,-math.huge
		Brain.fleeing=false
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
	Panel.guard("storage ESP",StorageESP.tick,c,now,dimension)
	sellTick()
	if not c then
		Eat.stop()
		releaseKeys()
		Progress.pause(nil,now)
		if State.Mine or State.Netherite then statusOnce("Жду живой Controller") end
		return
	end
	if Seller.recover(now,c) then Progress.pause(c,now) return end
	local world = c.world
	local mode
	if Panel.focused and not State.Fly and not c.frozen and not c.uiBlocked and not menuIsOpen() and not Craft.running and Seller.phase=="idle"
		and not (ui and ui.screen) and not (State.Chorus and inEnd()) then
		if State.Netherite and inNether() then
			local _,tier=bestTool("pickaxe")
			if tier>=CONFIG.Netherite.tier then mode="Netherite" end
		elseif State.Mine and bestTool("pickaxe") then mode="Mine" end
	end
	Farm.update(c,mode,now,dt)
	Loot.observe(Panel.focused and (mode~=nil or State.Chorus and inEnd() and not c.uiBlocked and not Craft.running and not menuIsOpen()) and not Eat.active)
	if not Panel.focused then Buried.reset() Rescue.reset() Eat.stop() Progress.pause(c,now) return end
	Gaze.guard(c)
	updateThreats(c, now)

	local currentHealth=LP:GetAttribute("MC_Health")
	local emergency=State.AntiDie and type(currentHealth)=="number" and currentHealth>0 and currentHealth<=CONFIG.Rescue.lowHp
	if State.AntiDie then
		if LP:GetAttribute("MC_Dead")==true or (type(currentHealth)=="number" and currentHealth<=0) then
			stopAll()
			return
		end
		if Rescue.ready(c) then
			local swapped=Rescue.restock(c,now)
			if not Rescue.ready(c) then Rescue.reset() Eat.stop() return end
			if Rescue.inLava(c) then
				Buried.reset()
				Rescue.escape(c,dt,now)
				Progress.pause(c,now)
				return
			end
			Rescue.reset()
			if swapped then releaseKeys() Progress.reset(c,now) return end
		else Rescue.reset() end
	elseif State.AutoTotem and now>=Rescue.nextSwap and not Eat.active
		and (type(currentHealth)~="number" or currentHealth>0) and Rescue.canAct(c) then
		if Rescue.restock(c,now) then return end
	end

	-- Suffocation takes precedence over route, retries, eating and low-HP pause,
	-- even when no shovel or pickaxe is owned. Do not act after death.
	if State.Netherite and inNether() and (LP:GetAttribute("MC_Dead")==true or (type(currentHealth)=="number" and currentHealth<=0)) then stopAll() return end
	if Buried.tick(c,dt,now) then Progress.pause(c,now) return end

	-- сканер (X-ray, майн, хорус)
	if State.Xray or State.Mine or State.Chorus or (State.Netherite and inNether()) then
		if Scanner.running == nil and now - Scanner.lastStart >= (State.Netherite and inNether() and CONFIG.NetherScanInterval or CONFIG.ScanInterval) then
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

	Retry.poll(now)
	if emergency and Rescue.ready(c) and Eat.tick(c,now,true) then Progress.pause(c,now) return end
	if CONFIG.StopAtHealth and type(currentHealth)=="number" and currentHealth<=CONFIG.StopAtHealth then
		if State.AntiDie then
			Eat.stop()
			releaseKeys()
			Progress.pause(c,now)
			statusOnce("Anti Die · жду восстановления HP")
			return
		elseif State.Eat or State.Mine or State.Netherite or State.Chorus or State.AutoBase then stopAll() return end
	end
	if Seller.phase~="idle" then Eat.stop() Progress.pause(c,now) return end
	if not emergency and Eat.tick(c,now) then Progress.pause(c,now) return end
	if emergency and Eat.active then Eat.stop() end
	-- Excavation owns movement and block attack while enabled. Existing
	-- sell/craft/combat toggles are left intact but do not compete for input.
	if State.AutoBase then
		local ok,why=pcall(Panel.base.tick,c,dt,now)
		if not ok then Panel.base.stop("Ошибка задачи") Panel.guard("Auto Base",function() error(why) end) end
		return
	end
	if State.CrystalAura or State.AnchorAura then
		local ok,engaged=pcall(ExplosiveAura.tick,c,now)
		if not ok then
			ExplosiveAura.reset("Ошибка ауры",now)
			Panel.guard("Explosive Aura",function() error(engaged) end)
		elseif engaged then Progress.pause(c,now) return end
	end
	if State.KillAura then
		local ok,engaged=pcall(PlayerTools.tick,c,dt,now)
		if not ok then PlayerTools.reset() PlayerTools.note="Ошибка боя" Panel.guard("Kill Aura",function() error(engaged) end)
		elseif engaged then Progress.pause(c,now) return end
	end
	if Chorus.phase~="idle" then
		Chorus.rtp(c,now)
		return
	end
	if #Threats.list==0 and not Brain.fleeing and Retry.confirm(c,dt,now) then
		if Depth.active() and Rescue.canAct(c) and world_isLoaded(c.world,floor(c.sim.x),floor(c.sim.z)) then Progress.tick(c,now) end
		return
	end
	if #Threats.list==0 and not Brain.fleeing and not Retry.waiting and not Retry.last and Miner.phase~="break" and Miner.phase~="pickup" and not State.Fly and not Flight.wings and State.Sell and Seller.phase == "idle" and not Craft.running and not menuIsOpen()
		and not c.frozen and not c.uiBlocked and not (ui and (ui.screen or ui.container)) and now - lastSellCheck >= 0.4 then
		lastSellCheck = now
		if sellCheck(now) then Progress.pause(c,now) return end
	end

	if State.Fly then return end
	local active = State.Mine or State.Chorus or (State.Netherite and inNether())
	if State.Netherite and not inNether() and not State.Mine and not State.Chorus then statusOnce("Авто-незерит: нужно быть в Незере") end
	if not active and not State.Craft then
		Progress.pause(c,now)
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

	if Retry.waiting then
		if #Threats.list>0 or Brain.fleeing then Retry.clear() releaseKeys()
		else
			local wasBlock=Retry.reason=="block"
			if Retry.tick(c,dt,now) then
				if Depth.active() and Retry.reason~="loading" and (wasBlock or Retry.reason=="block") and Rescue.canAct(c) and world_isLoaded(c.world,floor(c.sim.x),floor(c.sim.z)) then
					Progress.tick(c,now)
				else Progress.pause(c,now) end
				return
			end
		end
	end
	if not (State.Netherite and inNether()) then craftCheck(now) end
	if active and (c.frozen or c.uiBlocked or menuIsOpen() or UserInputService:GetFocusedTextBox() or (ui and (ui.screen or ui.container or ui.chat and ui.chat.isOpen)) or not interValid(inter) or inter.enabled==false) and not Craft.running then
		releaseKeys()
		Progress.pause(c,now)
		statusOnce(c.frozen and "Игра заморозила ввод · жду загрузку" or (not interValid(inter) and "Жду Interaction" or "Копка приостановлена: игра или меню блокирует ввод"))
		return
	end
	if active and InventoryClient.carried then releaseKeys() Progress.pause(c,now) statusOnce("Освободи курсор инвентаря") return end
	if not active or Craft.running or Seller.phase~="idle" or menuIsOpen() or c.frozen then
		Progress.pause(c,now)
		return
	end
	-- A streamed-out current chunk is a pause, not a bad mining direction.
	if Depth.active() and not world_isLoaded(c.world,floor(c.sim.x),floor(c.sim.z)) then
		releaseKeys()
		Progress.pause(c,now)
		statusOnce("Текущий чанк не загружен · жду")
		return
	end
	-- Exploration can start while ore scanning is still running.
	if State.Mine or (State.Netherite and inNether()) then
		if Progress.tick(c,now) then return end
	end

	-- мы в жидкости: всплываем, дальше разберётся планировщик
	local fx, fy, fz = curCell(c)
	if Depth.active() and Rescue.inLava(c) then
		releaseKeys()
		if Rescue.canAct(c) then Rescue.escape(c,dt,now,true) end
		Progress.pause(c,now)
		return
	end
	if Depth.active() and Rescue.active and not State.AntiDie then Rescue.reset() end
	if Depth.active() and Depth.needsEntry(c) then
		if Brain.fleeing then Brain.fleeing=false Nav.clear() end
		netheriteTick(c,dt,now)
		return
	end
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
		Progress.recover(c,now,"Ошибка задачи · перестраиваю: "..tostring(e))
		Progress.errorUntil=now+1
	end
end
local frameBusy=false
track(RunService.Heartbeat:Connect(function(dt)
	if destroyed or frameBusy or os.clock()<(Progress.errorUntil or 0) then return end
	frameBusy=true
	local ok,err=pcall(farmFrame,dt)
	frameBusy=false
	if not ok then
		Progress.errorUntil=os.clock()+1
		pcall(Rescue.reset)
		pcall(Eat.stop)
		pcall(releaseKeys)
		pcall(clearPath)
		pcall(function() if Seller.phase~="idle" then Seller.fail("Ошибка продажи: "..tostring(err)) end end)
		pcall(function() Retry.clear() dropTarget(nil) Explore.goal=nil Progress.reset(ctl,os.clock()) end)
		setStatus("Ошибка цикла · восстановление: "..tostring(err))
	end
end))

track(UserInputService.InputBegan:Connect(function(input, processed)
	if processed or input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	local kc = input.KeyCode
	local hk = CONFIG.Hotkeys
	if kc == hk.Menu and Panel.toggle then
		Panel.guard("menu",Panel.toggle)
	elseif kc == hk.StopAll then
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
-- Ordinary per-player UI only. CoreGui/gethui can produce capability-denied Instances
-- in normal Heartbeat callbacks (reported by the user in Delta).
local function attachGui(g)
	local ok,parent=pcall(function()
		return LP:FindFirstChild("PlayerGui") or LP:WaitForChild("PlayerGui",10)
	end)
	if not ok or not parent then return false end
	local attached=pcall(function() g.Parent=parent assert(g.Parent==parent) end)
	return attached
end

-- LUCID • общие стили, отдельные окна меню и карты.
local function buildGui()
	local g=Instance.new("ScreenGui")
	Panel.buildRoot=g
	g.Name="LUCID"
	g.ResetOnSpawn=false
	g.DisplayOrder=999
	g.ZIndexBehavior=Enum.ZIndexBehavior.Sibling
	local rgb=Color3.fromRGB
	local base,card,sub,edge=rgb(29,29,31),rgb(25,25,27),rgb(64,64,67),rgb(113,111,108)
	local bright,muted,accent,ice,peach=rgb(247,246,244),rgb(180,179,177),rgb(255,215,128),rgb(151,205,234),rgb(255,161,116)
	local rose,rule=rgb(255,116,111),rgb(69,68,67)
	local Tween=game:GetService("TweenService")
	local function animate(obj,seconds,props)
		local ok=pcall(function() Tween:Create(obj,TweenInfo.new(seconds),props):Play() end)
		if not ok then
			for key,value in props do obj[key]=value end
		end
	end
	local medium,bold=Enum.Font.GothamMedium,Enum.Font.GothamBold
	local function make(class,parent,x,y,w,h,color,rad)
		local v=Instance.new(class)
		v.Position=UDim2.fromOffset(x,y)
		v.Size=UDim2.fromOffset(w,h)
		v.BorderSizePixel=0
		if color then v.BackgroundColor3=color else v.BackgroundTransparency=1 end
		if rad then
			local u=Instance.new("UICorner")
			u.CornerRadius=UDim.new(0,rad)
			u.Parent=v
		end
		v.Parent=parent
		return v
	end
	local function box(parent,x,y,w,h,bg,r)
		return make("Frame",parent,x,y,w,h,bg,r)
	end
	local function stroke(parent,color)
		local st=Instance.new("UIStroke")
		st.Color=color
		st.ApplyStrokeMode=Enum.ApplyStrokeMode.Border
		st.Parent=parent
	end
	local function gradient(v,a,b,angle)
		local gr=Instance.new("UIGradient")
		gr.Color=ColorSequence.new(a,b)
		gr.Rotation=angle or 0
		gr.Parent=v
	end
	local function text(v,str,size,color,center,weight)
		v.Text=str
		v.TextColor3=color or bright
		v.TextSize=size
		v.Font=weight or medium
		v.TextXAlignment=center and Enum.TextXAlignment.Center or Enum.TextXAlignment.Left
		v.TextTruncate=Enum.TextTruncate.AtEnd
		return v
	end
	local function label(parent,x,y,w,h,str,size,color,center,weight)
		return text(make("TextLabel",parent,x,y,w,h),str,size,color,center,weight)
	end
	local function button(parent,x,y,w,h,str,bg,fg,callback)
		local v=text(make("TextButton",parent,x,y,w,h,bg,10),str,13,fg,true,bold)
		track(v.Activated:Connect(function() if not destroyed then Panel.guard("button",callback) end end))
		return v
	end
	-- All artwork uses local shapes. No image downloads or render-step drawing.
	local function line(p,x,y,w,h,a,c)
		local v=box(p,x-w/2,y-h/2,w,h,c,a==45 and w==h and 1 or math.min(w,h)/2)
		v.Rotation=a
		return v
	end
	-- Все значки строятся из локальных примитивов. Цвета активной вкладки меняются без перерисовки.
	local function logo(p,x,y)
		local m=box(p,x,y,40,32)
		for i=0,2 do
			local w=39-9*i
			local bar=box(m,20-w/2,5+i*8,w,5,accent,1)
			bar.Rotation=-19
			gradient(bar,rgb(215,178,116),rgb(255,255,255),0)
		end
	end
	local function icon(p,x,y,kind,c)
		local m=box(p,x,y,24,24)
		local parts={}
		local function segment(a,b,d,e)
			local dx,dy=d-a,e-b
			local v=line(m,(a+d)/2,(b+e)/2,math.sqrt(dx*dx+dy*dy)+1,1.8,math.deg(math.atan2(dy,dx)),c)
			parts[#parts+1]=v
		end
		local function path(t)
			for i=1,#t-3,2 do segment(t[i],t[i+1],t[i+2],t[i+3]) end
		end
		local function oval(rx,ry,lo,hi)
			local a=math.rad(lo)
			for i=1,16 do
				local b=math.rad(lo+(hi-lo)*i/16)
				segment(12+rx*math.cos(a),12+ry*math.sin(a),12+rx*math.cos(b),12+ry*math.sin(b))
				a=b
			end
		end
		if kind=="Farm" then
			path({2,21,16,7,18,5}) path({5,3,11,4,16,7,20,12,22,18})
		elseif kind=="Protection" then
			path({12,2,21,5,20,13,17,18,12,22,7,18,4,13,3,5,12,2})
		elseif kind=="Visuals" then
			path({10,2,12,9,19,12,12,14,10,22,8,14,1,12,8,9,10,2})
			segment(18,2,18,8) segment(15,5,21,5)
		elseif kind=="World" then
			oval(10,10,0,360) oval(4.5,10,0,360) segment(2,12,22,12)
		elseif kind=="Settings" then
			for i,x0 in {8,16,9} do
				local y0=i*7-2
				segment(2,y0,x0-3,y0) segment(x0+3,y0,22,y0)
				path({x0-2.5,y0,x0,y0-2.5,x0+2.5,y0,x0,y0+2.5,x0-2.5,y0})
			end
		elseif kind=="Power" then
			oval(9,9, -54,234) segment(12,1,12,11)
		elseif kind=="Map" then
			path({2,5,9,2,15,5,22,2,22,19,15,22,9,19,2,22,2,5})
			segment(9,2,9,19) segment(15,5,15,22)
		elseif kind=="ESP" then
			path({1,12,5,7,12,4,19,7,23,12,19,17,12,20,5,17,1,12})
			oval(3,3,0,360)
		elseif kind=="Combat" then
			oval(8,8,0,360) segment(12,1,12,7) segment(12,17,12,23) segment(1,12,7,12) segment(17,12,23,12)
		elseif kind=="Cube" then
			path({2,7,12,2,22,7,22,17,12,22,2,17,2,7,12,12,22,7}) segment(12,12,12,22)
		end
		return function(tint)
			for _,v in parts do v.BackgroundColor3=tint end
		end
	end
	local function movable(root,v,w,h,pos,handle,category)
		local scale=Instance.new("UIScale")
		scale.Parent=v
		local saved,drag,start,from,moved
		local function fit(x,y)
			local s=root.AbsoluteSize
			if s.X<10 or s.Y<10 then return end
			local wide=s.X>s.Y*1.35
			local limit=1
			if category=="main" and wide then limit=math.min(s.X*.455/w,s.Y*.773/h)
			elseif category=="badge" then limit=math.clamp(s.X/1050,.76,1) end
			local z=math.min(1,limit,(s.X-10)/w,(s.Y-10)/h)
			scale.Scale=z
			local right,bottom=math.max(5,s.X-w*z-5),math.max(5,s.Y-h*z-5)
			if not x then
				if saved then
					x,y=5+saved[1]*(right-5),5+saved[2]*(bottom-5)
				else
					x,y=pos.X.Scale*s.X+pos.X.Offset,pos.Y.Scale*s.Y+pos.Y.Offset
					if category=="main" then y=(s.Y-h*z)*.55 end
					if category=="badge" and not wide then x=(s.X-w*z)/2 end
					if category=="map" then x,y=right-6,(s.Y-h*z)/2 end
				end
			end
			v.Position=UDim2.fromOffset(math.round(math.clamp(x,5,right)),math.round(math.clamp(y,5,bottom)))
		end
		local function reset() saved=nil fit() end
		track(root:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() Panel.guard("layout",fit) end))
		task.defer(function() if not destroyed and root.Parent then Panel.guard("layout",fit) end end)
		track(handle.InputBegan:Connect(function(i)
			if i.UserInputType==Enum.UserInputType.MouseButton1 or i.UserInputType==Enum.UserInputType.Touch then
				drag,start,from,moved=i,i.Position,v.Position,false
			end
		end))
		track(UserInputService.InputChanged:Connect(function(i)
			if not drag or not (drag==i or (drag.UserInputType==Enum.UserInputType.MouseButton1 and i.UserInputType==Enum.UserInputType.MouseMovement)) then return end
			local dx,dy=i.Position.X-start.X,i.Position.Y-start.Y
			if not moved and dx*dx+dy*dy<36 then return end
			moved=true
			fit(from.X.Offset+dx,from.Y.Offset+dy)
			local s=root.AbsoluteSize
			saved={math.clamp((v.Position.X.Offset-5)/math.max(1,s.X-w*scale.Scale-10),0,1),
				math.clamp((v.Position.Y.Offset-5)/math.max(1,s.Y-h*scale.Scale-10),0,1)}
		end))
		track(UserInputService.InputEnded:Connect(function(i) if drag==i then drag=nil end end))
		track(UserInputService.WindowFocusReleased:Connect(function() drag=nil end))
		return fit,reset,function() return moved end
	end
	local function window(root,w,h,pos)
		local frame=box(root,0,0,w,h,base,22)
		frame.Active=true
		gradient(frame,rgb(255,255,255),rgb(165,165,170),72)
		stroke(frame,edge)
		local grip=box(frame,0,0,w-56,55)
		grip.Name="Drag"
		grip.ZIndex=6
		grip.Active=true
		local fit,reset=movable(root,frame,w,h,pos,grip,root==g and "main" or "map")
		return frame,fit,reset
	end
	local function clock(seconds)
		return ("%02d:%02d:%02d"):format(floor(seconds/3600),floor(seconds/60)%60,floor(seconds)%60)
	end
	local main,fitMain,resetMain=window(g,520,380,CONFIG.Gui.Position)
	main.Name="Menu"
	main.ZIndex=2
	local dragged
	local badge=button(g,0,0,218,40,"",rgb(24,24,25),bright,function()
		if not dragged() then Panel.toggle() end
	end)
	badge.Name="Watermark"
	badge.ZIndex=8
	badge.AutoButtonColor=false
	local cap=badge:FindFirstChildOfClass("UICorner")
	if cap then cap.CornerRadius=UDim.new(0,20) end
	stroke(badge,edge)
	gradient(badge,rgb(255,255,255),rgb(159,159,165),95)
	logo(badge,10,4)
	label(badge,56,0,73,40,"LUCID",19,bright,false,bold)
	box(badge,127,10,1,20,rule)
	for i=1,3 do box(badge,134+5*i,30-5*i,3,5*i,accent,1) end
	local fps=label(badge,155,0,56,40,"— FPS",13,bright,true,bold)
	fps.Name="FPS"
	local fitBadge,resetBadge,wasDragged=movable(g,badge,218,40,UDim2.new(.60,0,0,8),badge,"badge")
	dragged=wasDragged
	local mapRoot=Instance.new("ScreenGui")
	mapRoot.Name="LUCID_Map"
	mapRoot.ResetOnSpawn=false
	mapRoot.DisplayOrder=1000
	mapRoot.ZIndexBehavior=Enum.ZIndexBehavior.Sibling
	mapRoot.Enabled=false
	Panel.mapGui=mapRoot
	local map,fitMap,resetMap=window(mapRoot,366,414,UDim2.fromOffset(0,0))
	map.Name="FarmMap"
	local mapMode,zoom,oldUsed="Mine",1,0
	local shownBefore=false
	local function closeMap()
		mapRoot.Enabled=false
		if shownBefore then main.Visible=true fitMain() end
		shownBefore=false
	end
	function Panel.toggle()
		if mapRoot.Enabled then closeMap() return end
		main.Visible=not main.Visible
		if main.Visible then fitMain() end
	end
	local mini=button(main,464,6,50,46,"",nil,bright,Panel.toggle)
	mini.Name="Minimize"
	box(mini,15,22,21,2,bright,1)
	logo(main,23,15)
	label(main,77,5,108,52,"LUCID",26,bright,false,bold)
	box(main,189,12,1,356,rule)
	local pages,tabs,page={},{},nil
	local titles={AutoTotem="Auto Totem",Visuals="Визуалы",WorldFX="Частицы мира",RiverMist="Утренний туман",ShaderSky="Shader Sky",Farm="Добыча",Base="Auto Base",AutoBase="Auto Base",Protection="Защита",World="Мир",ESP="Блок ESP",Combat="PvP",Explosives="Взрывные ауры",ESPColor="Цвет подсветки",Settings="Настройки",Maps="Карты",Unload="Выход",
		Mine="Авто-майн",Netherite="Авто-незерит",Chorus="Хорус",Craft="Автокрафт",Sell="Автопродажа",Fly="Horizon",Path="Маршрут",Xray="X-Ray",Eat="Автоеда",AntiDie="Anti Die",StorageESP="Подсветка блоков",ESPTracers="Трассеры",ESPChest="Сундуки",ESPBarrel="Бочки",ESPEnderChest="Эндер-сундуки",KillAura="Kill Aura",CrystalAura="Crystal Aura",AnchorAura="Anchor Aura",SilentAim="Silent Aim",AuraFast="Быстрый КД",PlayerESP="Player ESP",PlayerNames="Неймтеги",PlayerBoxes="Боксы"}
	local heading=label(main,211,4,246,52,"Добыча",25,bright,false,bold)
	local function selectPage(name)
		if page==name then return end
		page=name
		heading.Text=titles[name]
		for k,p in pages do p.Visible=k==page end
		for k,t in tabs do
			local on=k==page or (k=="Farm" and (page=="Maps" or page=="Base")) or (k=="ESP" and page=="ESPColor") or (k=="Combat" and page=="Explosives")
			t.bg.BackgroundTransparency=on and 0 or 1
			t.strip.Visible=on
			t.tint(on and accent or bright)
			t.caption.TextColor3=on and rgb(255,239,204) or bright
		end
		local p=pages[name]
		p.Position=UDim2.fromOffset(217,60)
		animate(p,.14,{Position=UDim2.fromOffset(211,60)})
	end
	for _,name in {"Farm","Base","Protection","World","ESP","Combat","Explosives","Visuals","Settings","Maps","ESPColor","Unload"} do
		local p=box(main,211,60,288,254)
		p.Name="Page_"..name
		p.Visible=false
		pages[name]=p
	end
	for i,k in {"Farm","Protection","World","ESP","Combat","Visuals","Settings","Unload"} do
		local y=i==8 and 322 or 57+(i-1)*30
		local bg=button(main,10,y,170,i==8 and 38 or 30,"",rgb(67,57,40),bright,function() selectPage(k) end)
		bg.Name="Tab_"..k
		bg.AutoButtonColor=false
		local strip=box(bg,1,5,3,i==8 and 28 or 20,accent,2)
		local tint=icon(bg,16,i==8 and 7 or 3,k=="Unload" and "Power" or k,bright)
		local caption=label(bg,52,0,117,i==8 and 38 or 30,titles[k],16,bright,false,i==8 and bold or medium)
		tabs[k]={bg=bg,caption=caption,strip=strip,tint=tint}
	end
	box(main,16,318,157,1,rule)
	local session=label(main,25,269,145,20,"00:00:00",12,muted)
	local status=button(main,17,287,156,29,"",nil,bright,function() selectPage("Settings") end)
	statusLabel=label(status,8,0,147,26,"Ожидание",12,accent)
	local function toggle(p,k,y,h,detail,colorBtn)
		local row=button(p,0,y,288,h,"",nil,bright,function() setFlag(k,not State[k]) Panel.paint() end)
		row.Name="Toggle_"..k
		row.AutoButtonColor=false
		local name=label(row,2,0,colorBtn and 172 or 215,detail and 34 or h,titles[k],17,bright)
		local desc
		if detail then desc=label(row,2,30,219,h-33,detail,12,muted) end
		local bar=box(row,232,(h-27)/2,54,27,sub,14)
		local dot=box(bar,3,3,21,21,rgb(212,212,214),11)
		box(row,0,h-1,288,1,rule)
		buttons[k]={sw=row,track=bar,dot=dot,label=name}
		return desc
	end
	function Panel.paint()
		for k,obj in buttons do
			local on=State[k]==true
			if obj.last==on then continue end
			local thumb={Position=UDim2.fromOffset(on and 30 or 3,3),BackgroundColor3=on and bright or rgb(205,205,208)}
			local fill=on and rgb(206,171,101) or sub
			if obj.last==nil then
				obj.dot.Position=thumb.Position
				obj.dot.BackgroundColor3=thumb.BackgroundColor3
				obj.track.BackgroundColor3=fill
			else
				animate(obj.dot,.15,thumb)
				animate(obj.track,.15,{BackgroundColor3=fill})
			end
			obj.last=on
		end
		Panel.dirty=false
	end
	local farm=pages.Farm
	local meter=button(farm,0,4,288,40,"",card,bright,function() selectPage("Maps") end)
	meter.Name="Progress"
	stroke(meter,rule)
	icon(meter,11,8,"Cube",accent)
	local resource=label(meter,44,0,130,40,"Обломки",17,bright)
	local amount=label(meter,174,0,100,40,"0 / 4",17,accent,false,bold)
	amount.Name="Amount"
	amount.TextXAlignment=Enum.TextXAlignment.Right
	local bars={}
	for i=1,4 do bars[i]=box(farm,6+(i-1)*71,54,63,6,sub,3) end
	box(farm,0,75,288,1,rule)
	for i,k in {"Mine","Netherite","Chorus","Sell"} do toggle(farm,k,76+34*(i-1),34) end
	button(farm,0,216,288,38,"Auto Base  ›",sub,bright,function() selectPage("Base") end).Name="OpenAutoBase"
	local baseStatus,baseCount
	do
		local p=pages.Base
		local B=Panel.base
		for i,entry in {{"width","Ширина"},{"height","Высота"},{"length","Длина"}} do
			local axis,caption=entry[1],entry[2]
			local x=(i-1)*96
			label(p,x,0,90,25,caption,13,muted,true)
			local field=make("TextBox",p,x,26,90,39,sub,8)
			field.Name="Base_"..axis
			text(field,tostring(B[axis]),20,bright,true,bold)
			field.ClearTextOnFocus=false
			track(field.FocusLost:Connect(function()
				if not B.setSize(axis,field.Text) then B.note=B.job and "Останови базу для изменения размеров" or "Размер вне диапазона (объём ≤ 4096)" end
				field.Text=tostring(B[axis])
			end))
		end
		toggle(p,"AutoBase",75,47)
		baseCount=label(p,2,126,284,25,"0 / 900 клеток",15,accent)
		baseStatus=label(p,2,152,284,60,"Готов к запуску",13,muted)
		baseStatus.TextWrapped=true
		button(p,0,220,288,34,"‹  Добыча",sub,bright,function() selectPage("Farm") end).Name="BaseBack"
	end
	toggle(pages.Protection,"AntiDie",0,61,"Лава, еда и запасной тотем")
	toggle(pages.Protection,"Eat",62,61,"При голоде 10/20 и ниже")
	toggle(pages.Protection,"AutoTotem",124,58,"Только в свободную левую руку")
	local vitals=label(pages.Protection,2,185,284,32,"",15,accent)
	local hand=label(pages.Protection,2,214,284,32,"",15,muted)
	do
		local p=pages.Visuals
		local preset,quality,brush,skyNote,mode
		local function update()
			local t=Visuals.themes[Visuals.theme]
			preset.Text=t.name.."   ›"
			preset.TextColor3=t.dust
			quality.Text=Visuals.light and "Лёгкий" or "Детально"
			Visuals.reset()
			if brush then brush.Text=t.detail end
		end
		preset=button(p,0,3,169,41,"",sub,accent,function()
			Visuals.theme=Visuals.theme%#Visuals.themes+1
			update()
		end)
		preset.Name="SkyPalette"
		quality=button(p,177,3,111,41,"",sub,bright,function()
			Visuals.light=not Visuals.light
			update()
		end)
		quality.Name="EffectQuality"
		skyNote=toggle(p,"ShaderSky",48,56,"Панорамное небо")
		brush=toggle(p,"WorldFX",104,56,"Частицы")
		toggle(p,"RiverMist",160,56,"Туман у земли")
		mode=button(p,0,220,288,31,"Рендер: Панорама",sub,accent,function()
			Visuals.nativeSky=not Visuals.nativeSky
			mode.Text=Visuals.nativeSky and "Рендер: Skybox" or "Рендер: Панорама"
			Visuals.drop("ShaderSky")
		end)
		mode.Name="SkyRenderer"
		update()
		function Panel.skyInfo()
			local s=Visuals.live.ShaderSky
			local msg="Панорамное небо"
			if s and s.lowMemory then msg="Мало памяти · упрощённое небо"
			elseif s and s.progress then msg="Прорисовка  "..s.progress.."%"
			elseif s and s.ready then
				msg=Visuals.themes[Visuals.theme].name.."  ·  "..(s.native and "Skybox" or s.nativeFailure and "Резерв" or "Панорама")
			end
			if skyNote.Text~=msg then skyNote.Text=msg end
		end
	end
	toggle(pages.World,"Xray",0,49)
	toggle(pages.World,"Path",49,49)
	toggle(pages.World,"Fly",98,49)
	Flight.button=button(pages.World,0,162,288,45,Flight.actionText or "Скорость ×1",sub,accent,Flight.cycle)
	Flight.button.Name="FlightSpeed"
	local combat=pages.Combat
	toggle(combat,"KillAura",0,28)
	toggle(combat,"SilentAim",28,28)
	toggle(combat,"AuraFast",56,28)
	toggle(combat,"PlayerESP",84,28)
	toggle(combat,"PlayerNames",112,28)
	toggle(combat,"PlayerBoxes",140,28)
	local combatCharge=label(combat,2,170,284,18,"КД  —",12,accent)
	local combatStatus=label(combat,2,188,284,18,"Выключена",12,muted)
	local playerCount=label(combat,2,206,284,18,"ESP  0  ·  Отпр. 0 / отв. 0",12,muted)
	button(combat,0,226,288,28,"Crystal / Anchor  ›",sub,bright,function() selectPage("Explosives") end).Name="OpenExplosives"
	local explosivePage=pages.Explosives
	toggle(explosivePage,"CrystalAura",0,46)
	toggle(explosivePage,"AnchorAura",46,46)
	local chargeButton
	chargeButton=button(explosivePage,0,100,288,41,"Заряды якоря  ·  "..ExplosiveAura.charges,sub,bright,function()
		ExplosiveAura.charges=ExplosiveAura.charges==2 and 3 or 2
		chargeButton.Text="Заряды якоря  ·  "..ExplosiveAura.charges
	end)
	chargeButton.Name="AnchorCharges"
	local explosiveStatus=label(explosivePage,2,146,284,48,"Выключены",13,accent)
	explosiveStatus.TextWrapped=true
	local explosiveCount=label(explosivePage,2,194,284,22,"Завершено: 0",12,muted)
	button(explosivePage,0,220,288,34,"‹  PvP",sub,bright,function() selectPage("Combat") end).Name="ExplosivesBack"
	local esp=pages.ESP
	toggle(esp,"StorageESP",0,46)
	toggle(esp,"ESPTracers",46,42)
	local colorPage=pages.ESPColor
	local swatches,espCounts={},{}
	local editing="ESPChest"
	local colorTitle=label(colorPage,2,0,284,30,"",17,bright,false,bold)
	local hex=make("TextBox",colorPage,2,38,172,40,sub,9)
	hex.Name="ESPColorHex"
	text(hex,"#FFB941",17,bright,true,bold)
	hex.ClearTextOnFocus=false
	hex.PlaceholderText="#RRGGBB"
	local preview=box(colorPage,184,38,102,40,CONFIG.StorageESP.colors.ESPChest,9)
	stroke(preview,edge)
	local msg=label(colorPage,2,174,284,27,"Введите HEX или выберите цвет",12,muted)
	local function applyColor(value)
		if not StorageESP.color(editing,value) then msg.Text="Введите 6 HEX-символов, например #FFB941" return end
		hex.Text=CONFIG.StorageESP.hex[editing]
		preview.BackgroundColor3=CONFIG.StorageESP.colors[editing]
		swatches[editing].BackgroundColor3=preview.BackgroundColor3
		msg.Text="Цвет сохранён"
	end
	local palette={"#FFB941","#5ADC96","#B96EFF","#FF627A","#4BC9FF","#F2F1EE","#F28040","#7FE6E0","#DCE870","#F58BDC","#6489FF","#B6BAC5"}
	for i,value in palette do
		local c=Color3.fromRGB(tonumber(value:sub(2,3),16),tonumber(value:sub(4,5),16),tonumber(value:sub(6,7),16))
		local b=button(colorPage,2+(i-1)%6*48,92+math.floor((i-1)/6)*38,41,31,"",c,bright,function() applyColor(value) end)
		b.Name="ESPColorPreset"..i
		stroke(b,edge)
	end
	button(colorPage,2,210,137,40,"Назад",sub,bright,function() selectPage("ESP") end).Name="ESPColorBack"
	button(colorPage,149,210,137,40,"Применить",rgb(67,57,40),accent,function() applyColor(hex.Text) end).Name="ESPColorApply"
	for i,kind in {"ESPChest","ESPBarrel","ESPEnderChest"} do
		local y=88+(i-1)*46
		toggle(esp,kind,y,46,nil,true)
		-- The swatch is above the toggle row and has its own touch target.
		local sw=button(esp,170,y+8,48,30,"",CONFIG.StorageESP.colors[kind],bright,function()
			editing=kind
			colorTitle.Text=titles[kind]
			hex.Text=CONFIG.StorageESP.hex[kind]
			preview.BackgroundColor3=CONFIG.StorageESP.colors[kind]
			msg.Text="Введите HEX или выберите цвет"
			selectPage("ESPColor")
		end)
		sw.Name="Color_"..kind
		sw.ZIndex=3
		stroke(sw,edge)
		swatches[kind]=sw
		espCounts[kind]=label(esp,2,y+24,148,19,"0",11,muted)
		-- Reserve the lower half of the label for the live count.
		buttons[kind].label.Size=UDim2.fromOffset(168,27)
	end
	label(esp,2,230,282,22,("Радиус %d бл. · максимум %d"):format(CONFIG.StorageESP.radius,CONFIG.StorageESP.maxMarkers),12,muted)
	Craft.label=toggle(pages.Settings,"Craft",0,60,"Железная кирка")
	local detail=label(pages.Settings,2,70,284,43,"",13,bright)
	detail.TextWrapped=true
	local saleLabel=label(pages.Settings,2,115,284,44,"",13,accent)
	saleLabel.TextWrapped=true
	local idleLabel=label(pages.Settings,2,164,284,34,"Anti AFK · Ожидает фарм",12,muted)
	idleLabel.TextWrapped=true
	local reset=button(pages.Settings,0,205,288,42,"Сбросить положение окон",sub,bright,function()
		resetMain() resetMap() resetBadge()
	end)
	reset.Name="ResetLayout"
	local leave=pages.Unload
	label(leave,0,22,288,35,"Выгрузить LUCID?",19,bright,true,bold)
	local note=label(leave,0,60,288,50,"Фарм остановится. Карта и статистика этой сессии будут удалены.",14,muted,true)
	note.TextWrapped=true
	button(leave,0,135,138,46,"Назад",sub,bright,function() selectPage("Farm") end).Name="CancelUnload"
	button(leave,149,135,139,46,"Выгрузить",rgb(68,37,37),rose,function() destroy() end).Name="ConfirmUnload"
	local maps=button(main,211,321,135,48,"",nil,bright,function() selectPage(page=="Maps" and "Farm" or "Maps") end)
	maps.Name="Maps"
	icon(maps,3,12,"Map",bright)
	local mapCaption=label(maps,37,0,95,48,"Карта",17,bright)
	local stop=button(main,389,326,110,38,"",rgb(38,32,31),rose,stopAll)
	stop.Name="Stop"
	stroke(stop,rgb(145,119,84))
	stroke(box(stop,17,12,14,14,nil,3),rose)
	label(stop,40,0,65,38,"Стоп",17,rose,false,bold)

	-- Карта в плоскости X/Z. История и маршрут не зависят от переключателя Path.
	logo(map,10,12)
	local mapName=label(map,55,8,250,38,"",16,bright,false,bold)
	button(map,315,10,38,34,"×",card,muted,closeMap).TextSize=22
	local canvas=box(map,14,55,338,214,rgb(15,15,16),12)
	canvas.ClipsDescendants=true
	for i=-5,5 do box(canvas,169+i*30,0,1,214,sub) end
	for i=-3,3 do box(canvas,0,107+i*30,338,1,sub) end
	local layer=box(canvas,0,0,338,214)
	local cursor=box(canvas,164,102,10,10,bright,5)
	stroke(cursor,accent)
	local empty=label(canvas,10,85,318,46,"Маршрут появится после старта",13,muted,true)
	local coords=label(canvas,10,4,235,24,"",11,muted)
	local zoomBtn=button(canvas,274,8,56,31,"1×",sub,bright,function() zoom=zoom%4+1 end)
	for i,item in {{"Пройдено",accent},{"Вскопано",ice},{"План",peach}} do
		local x=(i-1)*114+18
		box(map,x,284,9,9,item[2],3)
		label(map,x+15,275,93,26,item[1],12,muted)
	end
	local values={}
	for i,str in {"Собрано","Блоков","Время"} do
		local stat=box(map,14+(i-1)*114,308,110,58,card,10)
		label(stat,0,4,110,19,str,11,muted,true)
		values[i]=label(stat,0,22,110,29,"",16,i==1 and ice or bright,true,bold)
	end
	button(map,14,373,338,30,"Закрыть карту",sub,bright,closeMap).Name="CloseMap"
	local pool,occupied={},{}
	local function paintMap()
		local r=Farm.rows[mapMode]
		mapName.Text="Карта  /  "..titles[mapMode]
		values[1].Text=tostring(r.amount)
		values[2].Text=tostring(r.dug)
		values[3].Text=clock(r.elapsed)
		empty.Visible=r.x==nil
		cursor.Visible=not empty.Visible
		coords.Text=r.x and ("X %d    Y %d    Z %d"):format(r.x,r.y,r.z) or ""
		local scale=({3,6,12,12})[zoom]
		zoomBtn.Text=({"1×","2×","4×","Весь"})[zoom]
		local centerX,centerZ=r.x,r.z
		if zoom==4 and r.x then
			local xmin,xmax,zmin,zmax=r.x,r.x,r.z,r.z
			for _,p in r.points do
				xmin,xmax=math.min(xmin,p.x),math.max(xmax,p.x)
				zmin,zmax=math.min(zmin,p.z),math.max(zmax,p.z)
			end
			centerX,centerZ=(xmin+xmax)*0.5,(zmin+zmax)*0.5
			scale=math.min(12,306/math.max(xmax-xmin,1),144/math.max(zmax-zmin,1))
		end
		if r.x then cursor.Position=UDim2.fromOffset(164+(r.x-centerX)*scale,102+(r.z-centerZ)*scale) end
		local size=math.max(2,math.ceil(scale))
		local stride=zoom==4 and math.max(1,math.ceil(math.min(r.serial,CONFIG.History)/400)) or 1
		table.clear(occupied)
		local n=0
		local function point(x,z,color)
			local px,pz=math.round((x-centerX)*scale),math.round((z-centerZ)*scale)
			if math.abs(px)>165 or math.abs(pz)>103 or n>=480 then return end
			local key=px*512+pz
			if occupied[key] then return end
			occupied[key]=true
			n+=1
			local dot=pool[n]
			if not dot then
				dot=box(layer,0,0,3,3,color)
				dot.AnchorPoint=Vector2.new(0.5,0.5)
				pool[n]=dot
			end
			dot.Size=UDim2.fromOffset(size,size)
			dot.Position=UDim2.fromOffset(169+px,107+pz)
			dot.BackgroundColor3=color
			dot.Visible=true
		end
		if r.x then
			if Farm.active==r and Nav.path and not Retry.waiting and Seller.phase=="idle" and not Eat.active then
				for i=(r==Farm.rows.Netherite and 1 or Nav.i),math.min(#Nav.path,Nav.i+80) do
					local p=Nav.path[i]
					point(p.x,p.z,peach)
				end
			end
			for i=r.serial,math.max(1,r.serial-CONFIG.History+1),-stride do
				local p=r.points[(i-1)%CONFIG.History+1]
				if p.dug then point(p.x,p.z,ice) end
			end
			for i=r.serial,math.max(1,r.serial-CONFIG.History+1),-stride do
				local p=r.points[(i-1)%CONFIG.History+1]
				if not p.dug then point(p.x,p.z,accent) end
			end
		end
		for i=n+1,oldUsed do pool[i].Visible=false end
		oldUsed=n
	end
	local stats={}
	for i,k in {"Mine","Netherite"} do
		local y=(i-1)*126
		local summary=box(pages.Maps,0,y,288,115,card,11)
		label(summary,12,4,255,25,k=="Mine" and "Алмазы" or "Древние обломки",16,bright,false,bold)
		stats[k]=label(summary,12,29,265,24,"",13,accent)
		local open=button(summary,9,61,97,43,"Карта",accent,base,function()
			if not mapRoot.Parent then return setStatus("Не удалось открыть окно карты") end
			mapMode=k
			shownBefore=g.AbsoluteSize.X<990
			if shownBefore then main.Visible=false end
			mapRoot.Enabled=true
			fitMap()
			paintMap()
		end)
		open.Name="Open_"..k
		local turn=button(summary,113,61,166,43,"Сменить направление",sub,bright,function()
			if not State[k] or not ctl then return setStatus("Сначала включи этот режим добычи") end
			local id=Explore.heading or ((floor(ctl.yaw/90+0.5)+1)%4+1)
			Explore.heading=id%4+1
			Explore.manualHeading=Explore.heading
			Explore.axis=Explore.heading
			Explore.waitUntil=0
			releaseKeys() Retry.clear() dropTarget(10) Explore.goal=nil Progress.reset(ctl,os.clock())
			setStatus("Новое направление  ·  "..({"+X","+Z","−X","−Z"})[Explore.heading])
		end)
		turn.Name="Turn_"..k
	end
	local function telemetry()
		local have=Loot.previous and Loot.available(CONFIG.Netherite.item,Loot.previous) or 0
		local goal=CONFIG.SellNetheriteMinimum
		local r=Farm.active
		local showOre=r==Farm.rows.Mine or (not r and State.Mine and not (State.Netherite and inNether()))
		local showFruit=State.Chorus and inEnd()
		local showBar=not showOre and not showFruit
		if showFruit then
			resource.Text="Хорус"
			amount.Text=tostring(countItem("chorus_fruit"))
		elseif showOre then
			resource.Text="Алмазы"
			amount.Text=tostring(Farm.rows.Mine.amount)
		else
			resource.Text="Обломки"
			amount.Text=("%d / %d"):format(have,goal)
		end
		for i,bar in bars do
			bar.Visible=showBar
			bar.BackgroundColor3=have>=i*goal/4 and accent or sub
		end
		mapCaption.Text=page=="Maps" and "Назад" or "Карта"
		session.Text=clock(r and r.elapsed or (Farm.rows.Mine.elapsed+Farm.rows.Netherite.elapsed))
		local left=math.max(0,math.ceil((Seller.nextAttempt or 0)-os.clock()))
		local sale=Seller.note or "Готов"
		if Seller.phase=="idle" and left==0 and State.Netherite and inNether() and have<goal then
			sale=("Накопление обломков %d/%d"):format(have,goal)
		end
		saleLabel.Text=not State.Sell and "Автопродажа выключена" or "Продажа · "..sale..(Seller.phase=="idle" and left>0 and (" · "..left.." с") or "")
		if page=="Maps" then
			for k,stat in stats do
				local row=Farm.rows[k]
				stat.Text=("%d шт.   ·   %d блоков   ·   %s"):format(row.amount,row.dug,clock(row.elapsed))
			end
		elseif page=="Base" then
			baseCount.Text=("%d / %d клеток"):format(Panel.base.cleared,Panel.base.total)
			baseStatus.Text=Panel.base.note
		elseif page=="Combat" then
			local charge,delay=PlayerTools.meter()
			combatCharge.Text=charge and ("КД %d%% / %d%%   ·   %.2f с"):format(math.round(charge*100),math.round(PlayerTools.minCharge()*100),delay*PlayerTools.minCharge()) or "КД  —"
			combatStatus.Text=PlayerTools.note
			playerCount.Text=("ESP %d  ·  Отпр. %d / отв. %d"):format(PlayerTools.count,PlayerTools.sent,PlayerTools.acks)
		elseif page=="Explosives" then
			explosiveStatus.Text=not (State.CrystalAura or State.AnchorAura) and "Выключены" or ExplosiveAura.note
			explosiveCount.Text="Завершено: "..ExplosiveAura.confirmed
		elseif page=="Protection" then
			local hp=LP:GetAttribute("MC_Health")
			local food=OwnData and type(OwnData.get)=="function" and OwnData.get("MC_Food")
			vitals.Text=("HP  %s      Сытость  %s"):format(type(hp)=="number" and string.format("%g",hp) or "—",type(food)=="number" and (food.."/20") or "—")
			local slot=InventoryClient.slots and InventoryClient.slots[CONFIG.Rescue.offhand]
			local has=type(slot)=="table" and normId(slot.id)==CONFIG.Rescue.totem and (slot.count or 0)>0
			hand.Text=InventoryClient.ready and ("Тотем в левой руке  ·  "..(has and "Да" or "Нет")) or "Загрузка инвентаря"
		end
	end
	selectPage("Farm")
	Panel.paint()
	local elapsed,frames=0,0
	track(RunService.Heartbeat:Connect(function(dt)
		if destroyed or not statusLabel or not Panel.paint then return end
		elapsed+=dt
		frames+=1
		if elapsed<0.25 then return end
		local frameRate=math.round(frames/elapsed)
		elapsed,frames=0,0
		Panel.guard("status",function()
			Panel.skyInfo()
			fps.Text=frameRate.." FPS"
			badge.Visible=not mapRoot.Enabled and not menuIsOpen() and not (ui and ui.screen)
			local statusText=Panel.lastStatus or "Ожидание"
			local code,flag=statusText:match("^(%a+): (.+)$")
			if code and titles[code] then statusText=titles[code].." · "..flag end
			statusLabel.Text=statusText
			detail.Text=statusText
		idleLabel.Text="Anti AFK · "..Panel.idle.status()
			if Craft.label then Craft.label.Text=Craft.note~="" and Craft.note or "Железная кирка" end
			if Flight.button then Flight.button.Text=Flight.actionText or "Скорость ×1" end
			for kind,n in espCounts do
				n.Text=StorageCount[kind]==0 and "Н/Д" or tostring(StorageESP.counts[kind] or 0)
			end
		end)
		if Panel.dirty then Panel.guard("controls",Panel.paint) end
		if main.Visible then Panel.guard("telemetry",telemetry) end
		if mapRoot.Enabled then Panel.guard("map",paintMap) end
	end))
	if not attachGui(mapRoot) then warn("[LUCID] карта не подключена") end
	Panel.fit=function() fitMain() fitBadge() end
	return g
end

destroy = function()
	if destroyed then return end
	Panel.base.stop("Выгрузка")
	ExplosiveAura.reset("Выключены")
	destroyed = true
	Visuals.reset()
	Buried.reset()
	if Seller.connection then Seller.connection:Disconnect() Seller.connection=nil end
	Eat.stop()
	if Seller.phase~="idle" then sellFinish("Продажа остановлена",true) end
	Retry.clear()
	if Panel.mapGui then pcall(function() Panel.mapGui:Destroy() end) Panel.mapGui=nil end
	Farm.pause()
	Craft.abort = true
	pcall(Craft.closeOwn)
	Flight.reset()
	if type(ControllerClass.preTick) == "table" then
		local index = table.find(ControllerClass.preTick, Flight.input)
		if index then table.remove(ControllerClass.preTick,index) end
	end
	PlayerTools.reset()
	PlayerTools.clear()
	if PlayerTools.overlay then PlayerTools.overlay:Destroy() PlayerTools.overlay=nil end
	StorageESP.clear()
	if StorageESP.overlay then pcall(function() StorageESP.overlay:Destroy() end) StorageESP.overlay=nil end
	if Render.overlay then pcall(function() Render.overlay:Destroy() end) end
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
Panel.guard("Anti AFK setup",Panel.idle.connect)

-- Main binds MCFrame at Camera + 1. Render all overlays after the
-- game camera and the remote rig/tag transforms have been updated.
-- WorldToViewportPoint uses the device-safe viewport, not fullscreen None.
Panel.guard("world overlay setup",function()
	local function overlay(name,order)
		local g=Instance.new("ScreenGui")
		g.Name=name
		g.IgnoreGuiInset=true
		g.ScreenInsets=Enum.ScreenInsets.DeviceSafeInsets
		g.SafeAreaCompatibility=Enum.SafeAreaCompatibility.None
		g.ResetOnSpawn=false
		g.DisplayOrder=order
		if attachGui(g) then return g end
		g:Destroy()
	end
	Render.overlay=overlay("LucidRoute",998)
	StorageESP.overlay=overlay("LucidStorageTracers",997)
	PlayerTools.overlay=overlay("LucidPlayerESP",996)
	local name="LUCID.WorldOverlays"
	RunService:BindToRenderStep(name,Enum.RenderPriority.Camera.Value+3,function()
		if destroyed then return end
		local now=os.clock()
		if not Panel.guard("scene",Visuals.step,now) then Visuals.reset() end
		if Render.overlay and now>=(Render.retryAt or 0) then
			if Render.retryAt then Render.overlay.Enabled=true Render.retryAt=nil end
			if not Panel.guard("route",paintPath) then
				Render.lastCamera=nil
				for _,line in Render.lines do line.Visible=false end
				Render.used=0
				Render.retryAt=now+1
				Render.overlay.Enabled=false
			end
		end
		if StorageESP.overlay and now>=(StorageESP.renderRetryAt or 0) then
			if not Panel.guard("ESP tracers",StorageESP.paint) then
				StorageESP.hideLines()
				StorageESP.renderRetryAt=now+1
			end
		end
		if PlayerTools.overlay and now>=(PlayerTools.retryAt or 0) then
			if not Panel.guard("player ESP",PlayerTools.paint) then
				PlayerTools.clear()
				PlayerTools.retryAt=now+1
			end
		end
	end)
	track({Disconnect=function() RunService:UnbindFromRenderStep(name) end})
end)

if CONFIG.Gui.Enabled then
	local built,result=pcall(buildGui)
	if built then gui=result end
	if not built or not attachGui(gui) then
		warn("[LUCID] PlayerGui недоступен: горячие клавиши остаются активны",built and "" or tostring(result))
		if Panel.buildRoot then pcall(function() Panel.buildRoot:Destroy() end) end
		if Panel.mapGui then pcall(function() Panel.mapGui:Destroy() end) Panel.mapGui=nil end
		Panel.paint,Panel.toggle,Panel.fit=nil,nil,nil
		gui=nil
		statusLabel=nil
		Craft.label,Flight.button=nil,nil
		table.clear(buttons)
	end
	Panel.buildRoot=nil
	if gui and Panel.fit then Panel.guard("layout",Panel.fit) end
end

refreshUi()
local c0, err0 = ensureController()
say(("модули: Entities=%s Dims=%s Recipes=%s | Interaction=%s UIRoot=%s (ищутся через getgc, могут появиться позже)"):format(
	tostring(Entities ~= nil), tostring(Dims ~= nil), tostring(Recipes ~= nil), tostring(inter ~= nil), tostring(ui ~= nil)
))
setStatus(c0 and "готово" or ("вход в мир не обнаружен" .. (err0 and (": " .. err0) or "") .. ", включай в мире"))
