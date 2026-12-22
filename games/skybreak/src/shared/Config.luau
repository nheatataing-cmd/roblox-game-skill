--!strict
-- Every tunable number in the game lives here. Change values here, not in the
-- systems that read them.

local IS_STUDIO = false
do
	local ok, result = pcall(function()
		return game:GetService("RunService"):IsStudio()
	end)
	IS_STUDIO = ok and result == true
end

export type RingRound = {
	wait: number, -- seconds the ring holds before it starts closing
	shrink: number, -- seconds it takes to close
	radius: number, -- radius (studs) at the end of this round
	dps: number, -- damage per second outside the ring (ignores shields)
}

local Config = {
	GAME_NAME = "SKYBREAK",
	IS_STUDIO = IS_STUDIO,

	-- Multiplies every match timer. Set to 0.5 in Studio for quick test loops.
	TIME_SCALE = 1,

	--------------------------------------------------------------------------
	-- Lobby / match flow
	--------------------------------------------------------------------------
	SQUAD_SIZE = 3,
	MIN_PLAYERS_TO_START = if IS_STUDIO then 1 else 2,
	LOBBY_COUNTDOWN = if IS_STUDIO then 10 else 30,
	LEGEND_SELECT_TIME = if IS_STUDIO then 12 else 18,
	END_SCREEN_TIME = 12,
	MAX_MATCH_SECONDS = 15 * 60, -- hard stop in case something gets stuck

	-- Players wear their legend's body and gear. false = their own avatars.
	LEGEND_OUTFITS = true,

	-- Bots fill empty squads so the game is playable with few players.
	BOTS_ENABLED = true,
	BOT_TARGET_SQUADS = if IS_STUDIO then 4 else 6, -- humans + bots
	MAX_BOTS = 15,
	BOT_FILL_HUMAN_SQUADS = true, -- top up human squads with bot teammates
	BOT_NAME_PREFIX = "[BOT] ",
	BOT_ACCURACY = 0.32, -- base chance a bot shot hits at point blank
	BOT_REACTION = 0.6, -- seconds before a bot starts shooting a new target
	BOT_SIGHT_RANGE = 170,

	--------------------------------------------------------------------------
	-- Health, shields, knockdowns
	--------------------------------------------------------------------------
	MAX_HEALTH = 100,
	DOWNED_HEALTH = 100,
	BLEEDOUT_SECONDS = 60,
	REVIVE_TIME = 5,
	REVIVE_HEALTH = 30,
	REVIVE_DISTANCE = 9,
	BANNER_SECONDS = 90,
	RESPAWN_DELAY = 4,
	RESPAWN_DROP_HEIGHT = 240,
	CORPSE_SECONDS = 8,
	ASSIST_WINDOW = 10,

	--------------------------------------------------------------------------
	-- Movement
	--------------------------------------------------------------------------
	WALK_SPEED = 16,
	SPRINT_SPEED = 24,
	CROUCH_SPEED = 8,
	ADS_SPEED_MULT = 0.62,
	HEALING_SPEED_MULT = 0.55,
	DOWNED_SPEED = 5,
	SLIDE_BOOST = 14, -- added on top of sprint speed when a slide starts
	SLIDE_DURATION = 1.1,
	SLIDE_MIN_SPEED = 12,
	SLIDE_COOLDOWN = 0.7,
	MANTLE_MAX_HEIGHT = 7.5,
	ZIPLINE_SPEED = 48,

	SKYDIVE = {
		FALL_SPEED = 62, -- neutral fall
		GLIDE_FALL = 48, -- holding forward, looking level
		DIVE_FALL = 150, -- looking straight down holding forward
		GLIDE_SPEED = 82, -- horizontal speed while gliding
		DIVE_SPEED = 34,
		STRAFE_SPEED = 30,
		LAND_DISTANCE = 32, -- studs above ground where the dive ends
		MAX_SECONDS = 90,
	},

	--------------------------------------------------------------------------
	-- Drop ship
	--------------------------------------------------------------------------
	DROPSHIP = {
		HEIGHT = 720,
		SPEED = 115,
		HALF_PATH = 1250, -- path runs from -HALF_PATH to +HALF_PATH through the map
		JUMP_OPEN = 0.08, -- fraction of the path before jumping is allowed
	},
	JUMP_TOWER_VELOCITY = 240,
	LAUNCH_PAD_VELOCITY = 210,

	--------------------------------------------------------------------------
	-- Map
	--------------------------------------------------------------------------
	MAP_HALF_SIZE = 900,
	LOBBY_ORIGIN = Vector3.new(4200, 400, 0),
	LOOT_SPAWN_CHANCE = 0.72,
	PICKUP_DISTANCE = 12,
	BOX_DISTANCE = 12,

	--------------------------------------------------------------------------
	-- Ring
	--------------------------------------------------------------------------
	RING_START_RADIUS = 1300,
	RING_ROUNDS = {
		{ wait = 80, shrink = 50, radius = 700, dps = 2 },
		{ wait = 55, shrink = 40, radius = 440, dps = 3 },
		{ wait = 45, shrink = 35, radius = 260, dps = 5 },
		{ wait = 35, shrink = 30, radius = 140, dps = 8 },
		{ wait = 30, shrink = 25, radius = 60, dps = 12 },
		{ wait = 25, shrink = 25, radius = 0, dps = 20 },
	} :: { RingRound },
	-- Next ring centers are kept inside this distance of the map center.
	RING_CENTER_LIMIT = 520,

	--------------------------------------------------------------------------
	-- Inventory
	--------------------------------------------------------------------------
	BASE_INVENTORY_SLOTS = 8,
	BACKPACK_BONUS_SLOTS = { [0] = 0, [1] = 2, [2] = 4, [3] = 6, [4] = 8 } :: { [number]: number },
	ARMOR_SHIELD = { [0] = 0, [1] = 50, [2] = 75, [3] = 100, [4] = 125 } :: { [number]: number },

	--------------------------------------------------------------------------
	-- Abilities
	--------------------------------------------------------------------------
	ULT_ACCELERANT = 0.35, -- fraction of ultimate charge granted

	--------------------------------------------------------------------------
	-- Progression (cosmetic only - never affects combat)
	--------------------------------------------------------------------------
	XP_PER_LEVEL = 1000,
	XP = {
		MATCH = 50,
		KILL = 100,
		KNOCK = 40,
		REVIVE = 30,
		RESPAWN = 60,
		DAMAGE_PER_100 = 15,
		WIN = 500,
		TOP_FIVE = 150,
	},
	DATASTORE_NAME = "Skybreak_PlayerData_v1",
	AUTOSAVE_SECONDS = 180,

	--------------------------------------------------------------------------
	-- Camera
	--------------------------------------------------------------------------
	DEFAULT_FOV = 75,
}

-- Scales a duration by TIME_SCALE.
function Config.t(seconds: number): number
	return seconds * Config.TIME_SCALE
end

return Config
