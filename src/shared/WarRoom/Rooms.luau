--!strict
-- Who is in which meeting room, who moderates it, whether its door is open, and who is kept out.
-- Pure state with no Roblox calls, so the rules are tested in the luau CLI. The server feeds it
-- the room each player is standing in (from their position, never from the client) and carries
-- out what it answers: putting a refused player back outside, updating flags, chat and voice.
--
-- Rules (from the blitz doc's war room section):
--   * The first person into an empty room is its moderator. If the moderator leaves, the role
--     passes to whoever has been inside longest. When the room empties the role resets and the
--     door swings open, so nobody is locked out of an empty room.
--   * Anyone inside can open or close the door with the lever. A closed door keeps everyone out;
--     someone found inside a closed room they weren't admitted to is put back outside.
--   * The moderator can kick anyone inside (from the room card, or by clicking that power's map
--     on the wall). By default a kicked player may walk straight back in if the door is open
--     (Noah's rule); config.blockSeconds > 0 keeps them out that long, open door or not.
--   * Anyone inside can invite a seated player from anywhere (by clicking their map). If the
--     door is shut when they arrive, their knock lets them straight in; or they click the
--     invite and are moved straight into the room.
--   * Anyone outside can knock. The moderator can admit a player who knocked (or was kicked):
--     the server walks them in, past a closed door.
--   * Spectators (no seat) can't enter rooms.

local Rooms = {}

export type Config = {
	blockSeconds: number, -- re-entry block after a kick
	kickCooldown: number, -- one kick per second per moderator
	leverCooldown: number,
	knockCooldown: number,
	knockSeconds: number, -- how long a knock stays answerable
	passSeconds: number, -- how long an admit pass is good for
	inviteSeconds: number, -- how long an invite stays good
	inviteCooldown: number, -- per inviter and target
}

export type Room = {
	id: string,
	occupants: { number }, -- userIds, in order of entry
	enteredAt: { [number]: number },
	moderator: number?,
	doorOpen: boolean,
	blocked: { [number]: number }, -- userId -> time the block ends
	passes: { [number]: number }, -- userId -> time the pass runs out
	knocks: { [number]: number }, -- userId -> time they knocked
	invites: { [number]: number }, -- userId -> time they were invited
	lastKick: number,
	lastLever: number,
}

export type State = {
	config: Config,
	rooms: { [string]: Room },
	order: { string },
	where: { [number]: string }, -- userId -> room id
	lastKnock: { [number]: number },
	lastInvite: { [string]: number }, -- "inviter:target" -> time
}

export type Observation = {
	changed: { string }, -- rooms whose occupants or moderator changed
	refused: string?, -- room the player is standing in but may not be in
	reason: string?, -- "closed" | "blocked" | "spectator"
}

Rooms.HALL = "HALL"

Rooms.defaults = {
	blockSeconds = 0,
	kickCooldown = 1,
	leverCooldown = 0.5,
	knockCooldown = 3,
	knockSeconds = 30,
	passSeconds = 15,
	inviteSeconds = 90,
	inviteCooldown = 5,
} :: Config

function Rooms.new(ids: { string }, config: { [string]: number }?): State
	local cfg = table.clone(Rooms.defaults) :: any
	for k, v in config or {} do
		cfg[k] = v
	end
	local rooms = {}
	for _, id in ids do
		rooms[id] = {
			id = id,
			occupants = {},
			enteredAt = {},
			moderator = nil,
			doorOpen = true,
			blocked = {},
			passes = {},
			knocks = {},
			invites = {},
			lastKick = -math.huge,
			lastLever = -math.huge,
		}
	end
	return { config = cfg :: Config, rooms = rooms, order = table.clone(ids), where = {}, lastKnock = {}, lastInvite = {} }
end

local function leave(state: State, uid: number)
	local id = state.where[uid]
	if id == nil then
		return
	end
	state.where[uid] = nil
	local r = state.rooms[id]
	local i = table.find(r.occupants, uid)
	if i then
		table.remove(r.occupants, i)
	end
	r.enteredAt[uid] = nil
	if r.moderator == uid then
		r.moderator = r.occupants[1] -- longest inside
	end
	if #r.occupants == 0 then
		r.moderator = nil
		r.doorOpen = true
		table.clear(r.knocks)
	end
end

local function canEnter(state: State, r: Room, uid: number, now: number, eligible: boolean): (boolean, string?)
	if not eligible then
		return false, "spectator"
	end
	local pass = r.passes[uid]
	if pass and pass >= now then
		return true, nil
	end
	local block = r.blocked[uid]
	if block and block > now then
		return false, "blocked"
	end
	if not r.doorOpen then
		return false, "closed"
	end
	return true, nil
end

-- Tell the state which room a player is standing in (nil for the hall). eligible is false for
-- players without a seat.
function Rooms.observe(state: State, uid: number, roomId: string?, now: number, eligible: boolean): Observation
	local result: Observation = { changed = {} }
	local cur = state.where[uid]
	if roomId == cur then
		return result
	end
	if cur then
		leave(state, uid)
		table.insert(result.changed, cur)
	end
	if roomId then
		local r = state.rooms[roomId]
		if r == nil then
			return result
		end
		local ok, reason = canEnter(state, r, uid, now, eligible)
		if ok then
			table.insert(r.occupants, uid)
			r.enteredAt[uid] = now
			r.passes[uid] = nil
			r.knocks[uid] = nil
			if r.moderator == nil then
				r.moderator = uid
			end
			state.where[uid] = roomId
			table.insert(result.changed, roomId)
		else
			result.refused = roomId
			result.reason = reason
		end
	end
	return result
end

-- A player left the game: they leave their room too. Kick blocks stay, so rejoining doesn't
-- dodge one.
function Rooms.remove(state: State, uid: number): { string }
	local id = state.where[uid]
	leave(state, uid)
	for _, r in state.rooms do
		r.passes[uid] = nil
		r.knocks[uid] = nil
	end
	state.lastKnock[uid] = nil
	return if id then { id } else {}
end

-- Pull the lever. Only someone inside the room can.
function Rooms.setDoor(state: State, uid: number, roomId: string, open: boolean, now: number): (boolean, string?)
	local r = state.rooms[roomId]
	if r == nil or state.where[uid] ~= roomId then
		return false, "not inside"
	end
	if now - r.lastLever < state.config.leverCooldown then
		return false, "too fast"
	end
	r.lastLever = now
	r.doorOpen = open
	return true, nil
end

function Rooms.kick(state: State, modId: number, roomId: string, target: number, now: number): (boolean, string?)
	local r = state.rooms[roomId]
	if r == nil or r.moderator ~= modId or state.where[modId] ~= roomId then
		return false, "not moderator"
	end
	if target == modId or state.where[target] ~= roomId then
		return false, "not in room"
	end
	if now - r.lastKick < state.config.kickCooldown then
		return false, "too fast"
	end
	r.lastKick = now
	leave(state, target)
	if state.config.blockSeconds > 0 then
		r.blocked[target] = now + state.config.blockSeconds
	end
	r.invites[target] = nil
	r.passes[target] = nil
	return true, nil
end

-- Knock from outside. Returns the people inside to notify.
function Rooms.knock(state: State, uid: number, roomId: string, now: number): (boolean, { number })
	local r = state.rooms[roomId]
	if r == nil or state.where[uid] == roomId or #r.occupants == 0 then
		return false, {}
	end
	local last = state.lastKnock[uid]
	if last and now - last < state.config.knockCooldown then
		return false, {}
	end
	state.lastKnock[uid] = now
	r.knocks[uid] = now
	return true, table.clone(r.occupants)
end

-- People who knocked recently and are still outside, oldest first.
function Rooms.knockers(state: State, roomId: string, now: number): { number }
	local r = state.rooms[roomId]
	local out = {}
	if r == nil then
		return out
	end
	for uid, t in r.knocks do
		if now - t <= state.config.knockSeconds and state.where[uid] ~= roomId then
			table.insert(out, uid)
		end
	end
	table.sort(out, function(a, b)
		return r.knocks[a] < r.knocks[b]
	end)
	return out
end

-- Someone inside invites a player who is elsewhere. The server tells the target where to go.
function Rooms.invite(state: State, uid: number, roomId: string, target: number, now: number): (boolean, string?)
	local r = state.rooms[roomId]
	if r == nil or state.where[uid] ~= roomId then
		return false, "not inside"
	end
	if target == uid or state.where[target] == roomId then
		return false, "already inside"
	end
	local key = uid .. ":" .. target
	local last = state.lastInvite[key]
	if last and now - last < state.config.inviteCooldown then
		return false, "too fast"
	end
	state.lastInvite[key] = now
	r.invites[target] = now
	r.blocked[target] = nil
	return true, nil
end

-- Was this player invited to the room recently (and not kicked since)?
function Rooms.invited(state: State, uid: number, roomId: string, now: number): boolean
	local r = state.rooms[roomId]
	local t = r and r.invites[uid]
	return t ~= nil and now - t <= state.config.inviteSeconds
end

-- An invited player accepts (clicks the invite): they get a pass and the server moves them in,
-- past a shut door. Only while someone is still inside to talk to.
function Rooms.acceptInvite(state: State, uid: number, roomId: string, now: number): (boolean, string?)
	local r = state.rooms[roomId]
	if r == nil or not Rooms.invited(state, uid, roomId, now) then
		return false, "not invited"
	end
	if state.where[uid] == roomId then
		return false, "already inside"
	end
	if #r.occupants == 0 then
		r.invites[uid] = nil
		return false, "empty"
	end
	r.passes[uid] = now + state.config.passSeconds
	r.blocked[uid] = nil
	r.invites[uid] = nil
	return true, nil
end

-- The moderator lets in someone who knocked, was invited or was kicked. The server then moves them inside;
-- their pass gets them past a closed door or a kick block once.
function Rooms.admit(state: State, modId: number, roomId: string, target: number, now: number): (boolean, string?)
	local r = state.rooms[roomId]
	if r == nil or r.moderator ~= modId or state.where[modId] ~= roomId then
		return false, "not moderator"
	end
	if state.where[target] == roomId then
		return false, "already inside"
	end
	local knocked = r.knocks[target]
	local recent = knocked ~= nil and now - knocked <= state.config.knockSeconds
	local wasKicked = r.blocked[target] ~= nil and r.blocked[target] > now
	if not recent and not wasKicked and not Rooms.invited(state, target, roomId, now) then
		return false, "didn't knock"
	end
	r.passes[target] = now + state.config.passSeconds
	r.blocked[target] = nil
	r.knocks[target] = nil
	r.invites[target] = nil
	return true, nil
end

-- The room a player is in, or Rooms.HALL.
function Rooms.spaceOf(state: State, uid: number): string
	return state.where[uid] or Rooms.HALL
end

-- Seconds left on a player's kick block for a room (0 if none).
function Rooms.blockedFor(state: State, uid: number, roomId: string, now: number): number
	local r = state.rooms[roomId]
	local b = r and r.blocked[uid]
	return if b and b > now then b - now else 0
end

return Rooms
