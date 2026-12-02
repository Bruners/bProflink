local ADDON_NAME, ns = ...

local ADDON_PREFIX = "Profession Link: "
local MAX_CHAT_LENGTH = 255
local SPAM_TABLE_MAX_ENTRIES = 200
local WHISPER_MISSING_PREFIX = "I don't have "
local WHISPER_MISSING_ALL = "I don't have any linkable main professions"

local DEFAULTS = {
	customText = "no fee, tips are welcome",
	whisperDelay = 3,
	guildDelay = 3,
	respondWhisper = true,
	respondBNetWhisper = true,
	respondGuild = true,
	respondParty = true,
	respondRaid = false,
	replyInGuild = false,
	replyInParty = false,
	replyInRaid = false,
	replyWhenMissing = true,
	allowEveryone = true,
	allowFriends = true,
	allowGuildMembers = true,
	allowGroupMembers = true,
	respondAllProfessions = true,
	respondAllInGroupChat = false,
}

-- Detect client flavor via TOC interface build number (Retail >= 10.0, Forever 1.60.x).
local interfaceVersion = GetBuildInfo and select(4, GetBuildInfo()) or nil
local IS_FOREVER = interfaceVersion ~= nil and interfaceVersion >= 16000 and interfaceVersion < 20000
local IS_RETAIL = interfaceVersion ~= nil and interfaceVersion >= 100000

-- Resolve WoW 12.0+ (Retail Midnight & Forever) namespaced APIs with fallbacks for older builds.
local SendChatMessage = (C_ChatInfo and C_ChatInfo.SendChatMessage) or _G.SendChatMessage
local InChatMessagingLockdown = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
local GetSpellTradeSkillLink = C_Spell and C_Spell.GetSpellTradeSkillLink
local GetSpellName = C_Spell and C_Spell.GetSpellName
local GetSpellInfo = C_Spell and C_Spell.GetSpellInfo
local GetSpellBookItemTradeSkillLink = C_SpellBook and C_SpellBook.GetSpellBookItemTradeSkillLink
local GetTradeSkillListLink = C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillListLink
local GetBaseProfessionInfo = C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo
local LegacyGetTradeSkillListLink = _G.GetTradeSkillListLink
local LegacyGetTradeSkillLine = _G.GetTradeSkillLine
local LegacyGetSpellLink = _G.GetSpellLink
local IsSecretValue = _G.issecretvalue

-- Craftable professions with clickable trade skill links across Retail and WoW Forever (Apprentice spell IDs).
local ALL_PROFESSIONS = {
	{ name = "Alchemy", spellID = 2259, alias = "alch" },
	{ name = "Blacksmithing", spellID = 2018, alias = "bs" },
	{ name = "Enchanting", spellID = 7411, alias = "ench" },
	{ name = "Engineering", spellID = 4036, alias = "eng" },
	{ name = "Inscription", spellID = 45357, alias = "insc", retailOnly = true },
	{ name = "Jewelcrafting", spellID = 25229, alias = "jc", retailOnly = true },
	{ name = "Leatherworking", spellID = 2108, alias = "lw" },
	{ name = "Tailoring", spellID = 3908, alias = "tail" },
	{ name = "Cooking", spellID = 2550, alias = "cook", secondary = true },
	{ name = "First Aid", spellID = 3273, alias = "fa", excludeRetail = true, secondary = true },
}

local PROFESSIONS = {}
local PROFESSION_BY_NAME = {}
for _, entry in ipairs(ALL_PROFESSIONS) do
	local excluded = (entry.retailOnly and IS_FOREVER) or (entry.excludeRetail and IS_RETAIL)
	if not excluded then
		table.insert(PROFESSIONS, entry)
		PROFESSION_BY_NAME[entry.name] = entry
	end
end

local TRIGGER_TO_PROFESSION = {
	alch = "Alchemy",
	alchemy = "Alchemy",
	bs = "Blacksmithing",
	blacksmith = "Blacksmithing",
	blacksmithing = "Blacksmithing",
	ench = "Enchanting",
	enchant = "Enchanting",
	enchanting = "Enchanting",
	eng = "Engineering",
	engi = "Engineering",
	engineer = "Engineering",
	engineering = "Engineering",
	insc = "Inscription",
	inscr = "Inscription",
	scribe = "Inscription",
	inscription = "Inscription",
	jc = "Jewelcrafting",
	jewel = "Jewelcrafting",
	jewelcraft = "Jewelcrafting",
	jewelcrafting = "Jewelcrafting",
	lw = "Leatherworking",
	leather = "Leatherworking",
	leatherworking = "Leatherworking",
	tail = "Tailoring",
	tailor = "Tailoring",
	tailoring = "Tailoring",
	cook = "Cooking",
	cooking = "Cooking",
	fa = "First Aid",
	firstaid = "First Aid",
	["first aid"] = "First Aid",
}

local ALL_PROFESSIONS_TRIGGERS = {
	prof = true,
	profs = true,
	proff = true,
	proffs = true,
	profession = true,
	professions = true,
	proffession = true,
	proffessions = true,
	all = true,
}

local spamTable = {}
local spamCount = 0

--- Trims leading and trailing whitespace from a string.
-- @param str string|nil Input text
-- @return string Trimmed text (empty string if nil)
local function Trim(str)
	if type(str) ~= "string" then
		return ""
	end
	if _G.strtrim then
		return _G.strtrim(str)
	end
	return str:match("^%s*(.-)%s*$") or ""
end

--- Prints a message prefixed with the addon title.
-- @param msg string Message to display in the local chat frame
local function Print(msg)
	print(ADDON_PREFIX .. tostring(msg))
end

--- Returns the initialized SavedVariables table, populating missing defaults.
-- Checks `== nil` explicitly so intentionally cleared strings (e.g. `""`) persist.
-- @return table ProfessionLinkDB table
local function GetDB()
	if type(ProfessionLinkDB) ~= "table" then
		ProfessionLinkDB = {}
	end
	for key, defaultValue in pairs(DEFAULTS) do
		if ProfessionLinkDB[key] == nil then
			ProfessionLinkDB[key] = defaultValue
		end
	end
	if type(ProfessionLinkDB.disabledProfessions) ~= "table" then
		ProfessionLinkDB.disabledProfessions = {}
	end
	return ProfessionLinkDB
end

--- Resets all SavedVariables settings back to their default values.
-- @return table Reset ProfessionLinkDB table
local function ResetDB()
	local db = GetDB()
	for key, defaultValue in pairs(DEFAULTS) do
		db[key] = defaultValue
	end
	db.disabledProfessions = {}
	return db
end

--- Resolves a localized spell name by its spell ID.
-- @param spellID number Spell ID
-- @return string|nil Localized spell name, or nil if unavailable
local function GetSpellNameByID(spellID)
	if GetSpellName then
		local name = GetSpellName(spellID)
		if type(name) == "string" and name ~= "" then
			return name
		end
	end
	if GetSpellInfo then
		local info = GetSpellInfo(spellID)
		if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
			return info.name
		end
	end
	return nil
end

--- Resolves the client-localized name of a profession via its Apprentice spell ID.
-- @param profEntry table Entry from PROFESSIONS
-- @return string Localized profession name (falls back to English name)
local function GetLocalizedProfessionName(profEntry)
	return GetSpellNameByID(profEntry.spellID) or profEntry.name
end

--- Normalizes a user trigger or slash argument into cleaned text and its first word.
-- @param rawInput string Trigger text without leading "!" or slash command argument
-- @return string|nil cleaned Normalized text, or nil if empty/invalid
-- @return string|nil firstWord First whitespace-delimited token, or nil
local function NormalizeTriggerInput(rawInput)
	if type(rawInput) ~= "string" then
		return nil, nil
	end

	local cleaned = Trim(rawInput):lower():gsub("[?!.,:;]+$", "")
	cleaned = Trim(cleaned)
	if cleaned == "" then
		return nil, nil
	end

	return cleaned, cleaned:match("^(%S+)")
end

--- Checks whether a trigger or slash argument requests the player's main professions.
-- @param rawInput string Trigger text without leading "!" or slash command argument
-- @return boolean True if the input matches an all-professions trigger
local function IsAllProfessionsRequest(rawInput)
	local cleaned, firstWord = NormalizeTriggerInput(rawInput)
	if not cleaned then
		return false
	end
	return ALL_PROFESSIONS_TRIGGERS[cleaned] == true or (firstWord ~= nil and ALL_PROFESSIONS_TRIGGERS[firstWord] == true)
end

--- Resolves a user trigger or slash argument to a supported profession entry.
-- @param rawInput string Trigger text without leading "!" or slash command argument
-- @return table|nil Entry from PROFESSIONS, or nil if unrecognized
local function ResolveProfession(rawInput)
	local cleaned, firstWord = NormalizeTriggerInput(rawInput)
	if not cleaned then
		return nil
	end

	local matchedName = TRIGGER_TO_PROFESSION[cleaned]
	if matchedName then
		return PROFESSION_BY_NAME[matchedName]
	end

	if firstWord then
		matchedName = TRIGGER_TO_PROFESSION[firstWord]
		if matchedName then
			return PROFESSION_BY_NAME[matchedName]
		end

		-- Match prefixes of 4+ characters to preserve legacy "!blac" / "!tail" behavior.
		if #firstWord >= 4 then
			for _, entry in ipairs(PROFESSIONS) do
				local englishLower = entry.name:lower()
				if englishLower:sub(1, #firstWord) == firstWord then
					return entry
				end
				local localizedLower = GetLocalizedProfessionName(entry):lower()
				if localizedLower:sub(1, #firstWord) == firstWord then
					return entry
				end
			end
		end
	end

	return nil
end

--- Builds deduplicated localized and English candidate names for a profession entry.
-- @param profEntry table Entry from PROFESSIONS
-- @return table candidateNames Ordered list of candidate names
-- @return table candidateSet Lowercased name lookup set
local function BuildCandidateNames(profEntry)
	local candidateNames = {}
	local candidateSet = {}

	local function AddCandidateName(name)
		if type(name) == "string" and name ~= "" then
			local lower = name:lower()
			if not candidateSet[lower] then
				candidateSet[lower] = true
				table.insert(candidateNames, name)
			end
		end
	end

	AddCandidateName(GetLocalizedProfessionName(profEntry))
	AddCandidateName(profEntry.name)
	return candidateNames, candidateSet
end

--- Finds a supported PROFESSIONS entry matching a GetProfessionInfo name.
-- @param profName string|nil Profession name returned by GetProfessionInfo
-- @return table|nil Matching entry from PROFESSIONS, or nil
local function FindProfessionEntryByName(profName)
	if type(profName) ~= "string" or profName == "" then
		return nil
	end
	local targetLower = profName:lower()
	for _, entry in ipairs(PROFESSIONS) do
		if entry.name:lower() == targetLower or GetLocalizedProfessionName(entry):lower() == targetLower then
			return entry
		end
	end
	return nil
end

--- Resolves a clickable trade skill hyperlink for a verified learned profession slot.
-- Never passes a numeric spellID to GetSpellTradeSkillLink because clients may return unlearned links for IDs.
-- @param profName string|nil Profession name from GetProfessionInfo
-- @param numAbilities number|nil Number of spellbook abilities in the profession slot
-- @param spellOffset number|nil Spellbook offset for the profession slot
-- @param candidateNames table Ordered list of candidate profession names
-- @param candidateSet table Lowercased name lookup set
-- @return string|nil Clickable trade skill hyperlink, or nil if the client provides none
local function GetSlotTradeSkillLink(profName, numAbilities, spellOffset, candidateNames, candidateSet)
	-- Tier 1: Spellbook scan for the learned profession slot.
	if GetSpellBookItemTradeSkillLink and spellOffset then
		local spellBank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or "spell"
		for offset = 1, (numAbilities or 1) do
			local link = GetSpellBookItemTradeSkillLink(spellOffset + offset, spellBank)
			if type(link) == "string" and link ~= "" then
				return link
			end
		end
	end

	-- Tier 2: Name-only C_Spell trade skill link lookup (never numeric spellID).
	if GetSpellTradeSkillLink then
		if type(profName) == "string" and profName ~= "" then
			local link = GetSpellTradeSkillLink(profName)
			if type(link) == "string" and link ~= "" then
				return link
			end
		end
		for _, name in ipairs(candidateNames) do
			if name ~= profName then
				local link = GetSpellTradeSkillLink(name)
				if type(link) == "string" and link ~= "" then
					return link
				end
			end
		end
	end

	-- Tier 3: Open profession window fallback via C_TradeSkillUI (Retail) or legacy globals.
	-- Verify the open window actually matches the requested profession before returning its link.
	if GetTradeSkillListLink and GetBaseProfessionInfo then
		local baseInfo = GetBaseProfessionInfo()
		if baseInfo then
			local profLower = type(baseInfo.professionName) == "string" and baseInfo.professionName:lower() or nil
			local parentLower = type(baseInfo.parentProfessionName) == "string" and baseInfo.parentProfessionName:lower() or nil
			if (profLower and candidateSet[profLower]) or (parentLower and candidateSet[parentLower]) then
				local link = GetTradeSkillListLink()
				if type(link) == "string" and link ~= "" then
					return link
				end
			end
		end
	end
	if LegacyGetTradeSkillListLink and LegacyGetTradeSkillLine then
		local openName = LegacyGetTradeSkillLine()
		if type(openName) == "string" and candidateSet[openName:lower()] then
			local link = LegacyGetTradeSkillListLink()
			if type(link) == "string" and link ~= "" then
				return link
			end
		end
	end

	-- Tier 4: Legacy global GetSpellLink fallback.
	if LegacyGetSpellLink then
		for _, name in ipairs(candidateNames) do
			local _, link = LegacyGetSpellLink(name)
			if type(link) == "string" and link ~= "" then
				return link
			end
		end
	end

	return nil
end

--- Retrieves the player's clickable trade skill hyperlink for a profession.
-- @param profEntry table Entry from PROFESSIONS
-- @return string|nil Trade skill hyperlink if learned, otherwise nil
local function GetProfessionTradeLink(profEntry)
	local candidateNames, candidateSet = BuildCandidateNames(profEntry)

	-- Verify the player actually knows the profession via GetProfessions() before resolving links.
	-- Iterate indices 1..6 explicitly instead of ipairs because unlearned slots are nil holes.
	if GetProfessions and GetProfessionInfo then
		local slots = { GetProfessions() }
		for i = 1, 6 do
			local profIndex = slots[i]
			if profIndex then
				local profName, _, _, _, numAbilities, spellOffset = GetProfessionInfo(profIndex)
				if type(profName) == "string" and candidateSet[profName:lower()] then
					return GetSlotTradeSkillLink(profName, numAbilities, spellOffset, candidateNames, candidateSet)
				end
			end
		end
		return nil
	end

	return GetSlotTradeSkillLink(nil, nil, nil, candidateNames, candidateSet)
end

--- Collects clickable trade skill hyperlinks for up to two learned main professions (excludes secondary).
-- @param respectDisabled boolean|nil When true, skips professions disabled in settings
-- @return table Ordered array of up to two primary profession trade skill hyperlinks
local function GetPrimaryProfessionTradeLinks(respectDisabled)
	local disabled = respectDisabled and GetDB().disabledProfessions or nil
	local links = {}

	if GetProfessions and GetProfessionInfo then
		local slots = { GetProfessions() }
		for i = 1, 2 do
			local profIndex = slots[i]
			if profIndex then
				local profName, _, _, _, numAbilities, spellOffset = GetProfessionInfo(profIndex)
				local entry = FindProfessionEntryByName(profName)
				if entry and not entry.secondary and not (disabled and disabled[entry.name]) then
					local candidateNames, candidateSet = BuildCandidateNames(entry)
					local link = GetSlotTradeSkillLink(profName, numAbilities, spellOffset, candidateNames, candidateSet)
					if link then
						table.insert(links, link)
					end
				end
			end
		end
		return links
	end

	for _, entry in ipairs(PROFESSIONS) do
		if not entry.secondary and not (disabled and disabled[entry.name]) then
			local link = GetProfessionTradeLink(entry)
			if link then
				table.insert(links, link)
				if #links >= 2 then
					break
				end
			end
		end
	end
	return links
end

--- Packs profession hyperlinks into chat-safe messages within maxLength bytes.
-- @param links table Array of profession hyperlinks
-- @param maxLength number|nil Optional byte limit (defaults to MAX_CHAT_LENGTH)
-- @return table Array of formatted message strings
local function BuildLinkMessages(links, maxLength)
	local limit = maxLength or MAX_CHAT_LENGTH
	local messages = {}
	local current = nil

	for _, link in ipairs(links) do
		if type(link) == "string" and link ~= "" then
			if not current then
				current = link
			elseif (#current + 1 + #link) <= limit then
				current = current .. " " .. link
			else
				table.insert(messages, current)
				current = link
			end
		end
	end

	if current then
		table.insert(messages, current)
	end

	return messages
end

--- Checks whether chat messaging is currently restricted by an encounter lockdown.
-- @return boolean True when outbound chat APIs are locked down
local function IsChatLockedDown()
	return InChatMessagingLockdown ~= nil and InChatMessagingLockdown() == true
end

--- Checks whether any passed value is a 12.0+ tainted secret value.
-- Inspecting or comparing secret values throws Lua errors during chat lockdown.
-- @param ... any Values to inspect
-- @return boolean True if any argument is a secret value
local function IsAnySecret(...)
	if not IsSecretValue then
		return false
	end
	for i = 1, select("#", ...) do
		if IsSecretValue(select(i, ...)) then
			return true
		end
	end
	return false
end

--- Determines whether an incoming chat author/GUID belongs to the local player.
-- @param author string Sender name from chat event
-- @param senderGUID string|nil Sender GUID from chat event
-- @return boolean True if the sender is the player
local function IsPlayerSelf(author, senderGUID)
	if senderGUID and UnitGUID then
		local playerGUID = UnitGUID("player")
		if playerGUID and senderGUID == playerGUID then
			return true
		end
	end

	if type(author) ~= "string" then
		return false
	end

	local playerName, playerRealm
	if UnitFullName then
		playerName, playerRealm = UnitFullName("player")
	elseif UnitName then
		playerName = UnitName("player")
	end

	if not playerName then
		return false
	end

	if author == playerName then
		return true
	end

	local normalizedRealm = (GetNormalizedRealmName and GetNormalizedRealmName()) or playerRealm
	if normalizedRealm and normalizedRealm ~= "" and author == (playerName .. "-" .. normalizedRealm) then
		return true
	end

	return false
end

--- Checks if an author is still within the cooldown window.
-- @param author string Sender name
-- @param delay number Cooldown duration in seconds
-- @param now number Current GetTime() timestamp
-- @return boolean True if throttled
local function IsThrottled(author, delay, now)
	local lastSent = spamTable[author]
	return lastSent ~= nil and now <= (lastSent + delay)
end

--- Records a sent reply timestamp and bounds memory usage on long sessions.
-- @param author string Sender name
-- @param now number Current GetTime() timestamp
local function MarkSent(author, now)
	if spamTable[author] == nil then
		spamCount = spamCount + 1
	end
	spamTable[author] = now

	if spamCount > SPAM_TABLE_MAX_ENTRIES then
		local db = GetDB()
		local maxDelay = math.max(db.whisperDelay or 3, db.guildDelay or 3)
		for key, timestamp in pairs(spamTable) do
			if now > (timestamp + maxDelay) then
				spamTable[key] = nil
				spamCount = spamCount - 1
			end
		end
	end
end

--- Sends a chat message safely, guarding against lockdown and missing APIs.
-- @param message string Message text
-- @param chatType string Chat channel type (e.g. "WHISPER", "GUILD", "CHANNEL")
-- @param target string|number|nil Target player name or channel ID
-- @return boolean True if dispatched
local function SafeSendChatMessage(message, chatType, target)
	if IsChatLockedDown() or not SendChatMessage or type(message) ~= "string" or message == "" then
		return false
	end
	SendChatMessage(message, chatType, nil, target)
	return true
end

--- Sends a Battle.net whisper by account ID, guarding against lockdown and invalid payloads.
-- @param bnetIDAccount number|nil Battle.net account ID
-- @param message string Message text
-- @return boolean True if dispatched
local function SendBNetWhisperByID(bnetIDAccount, message)
	if IsChatLockedDown() or type(bnetIDAccount) ~= "number" or type(message) ~= "string" or message == "" then
		return false
	end
	if C_BattleNet and C_BattleNet.SendWhisper then
		C_BattleNet.SendWhisper(bnetIDAccount, message)
		return true
	end
	if BNSendWhisper then
		BNSendWhisper(bnetIDAccount, message)
		return true
	end
	return false
end

--- Strips the "-Realm" suffix from a player name when present.
-- @param name string Character name with optional realm
-- @return string Short character name
local function StripRealm(name)
	return name:match("^([^%-]+)") or name
end

--- Resolves a character GUID from a Battle.net account ID when online in WoW.
-- @param bnetIDAccount number|nil Battle.net account ID
-- @return string|nil Character GUID, or nil if unavailable
local function ResolveBNetCharacterGUID(bnetIDAccount)
	if type(bnetIDAccount) ~= "number" or not (C_BattleNet and C_BattleNet.GetAccountInfoByID) then
		return nil
	end
	local info = C_BattleNet.GetAccountInfoByID(bnetIDAccount)
	if info and info.gameAccountInfo and type(info.gameAccountInfo.playerGuid) == "string" and info.gameAccountInfo.playerGuid ~= "" then
		return info.gameAccountInfo.playerGuid
	end
	return nil
end

--- Checks whether the sender is on the player's character or Battle.net friends list.
-- @param chatType string Chat event channel type
-- @param author string|nil Sender name
-- @param senderGUID string|nil Sender character GUID
-- @return boolean True if the sender is a friend
local function IsSenderFriend(chatType, author, senderGUID)
	if chatType == "BN_WHISPER" then
		return true
	end
	if type(senderGUID) == "string" and senderGUID ~= "" then
		if C_FriendList and C_FriendList.IsFriend and C_FriendList.IsFriend(senderGUID) then
			return true
		end
		if C_BattleNet and C_BattleNet.GetAccountInfoByGUID then
			local bnetInfo = C_BattleNet.GetAccountInfoByGUID(senderGUID)
			if bnetInfo and bnetInfo.isFriend ~= false then
				return true
			end
		end
	end
	if type(author) == "string" and author ~= "" and C_FriendList and C_FriendList.GetFriendInfo then
		if C_FriendList.GetFriendInfo(author) or C_FriendList.GetFriendInfo(StripRealm(author)) then
			return true
		end
	end
	return false
end

--- Checks whether the sender belongs to the player's guild.
-- @param chatType string Chat event channel type
-- @param author string|nil Sender name
-- @param senderGUID string|nil Sender character GUID
-- @return boolean True if the sender is a guild member
local function IsSenderGuildMember(chatType, author, senderGUID)
	if chatType == "GUILD" then
		return true
	end
	if not (IsInGuild and IsInGuild()) then
		return false
	end
	if type(senderGUID) == "string" and senderGUID ~= "" and _G.IsGuildMember and _G.IsGuildMember(senderGUID) then
		return true
	end
	if GetNumGuildMembers and GetGuildRosterInfo then
		local totalMembers = GetNumGuildMembers()
		local shortAuthor = type(author) == "string" and StripRealm(author) or nil
		for i = 1, (totalMembers or 0) do
			local memberName, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, memberGUID = GetGuildRosterInfo(i)
			if type(senderGUID) == "string" and senderGUID ~= "" and memberGUID == senderGUID then
				return true
			end
			if type(memberName) == "string" and type(author) == "string" then
				if memberName == author or (shortAuthor and StripRealm(memberName) == shortAuthor) then
					return true
				end
			end
		end
	end
	return false
end

--- Checks whether the sender is in the player's current party or raid.
-- @param chatType string Chat event channel type
-- @param author string|nil Sender name
-- @param senderGUID string|nil Sender character GUID
-- @return boolean True if the sender is in the player's group
local function IsSenderGroupMember(chatType, author, senderGUID)
	if chatType == "PARTY" or chatType == "RAID" or chatType == "INSTANCE_CHAT" then
		return true
	end
	if type(author) == "string" and author ~= "" then
		local shortAuthor = StripRealm(author)
		if UnitInParty and (UnitInParty(author) or UnitInParty(shortAuthor)) then
			return true
		end
		if UnitInRaid and (UnitInRaid(author) or UnitInRaid(shortAuthor)) then
			return true
		end
	end
	if type(senderGUID) == "string" and senderGUID ~= "" and UnitGUID then
		if IsInRaid and IsInRaid() then
			local count = GetNumGroupMembers and GetNumGroupMembers() or 0
			for i = 1, count do
				local unitGUID = UnitGUID("raid" .. i)
				if not IsAnySecret(unitGUID) and unitGUID == senderGUID then
					return true
				end
			end
		elseif IsInGroup and IsInGroup() then
			for i = 1, 4 do
				local unitGUID = UnitGUID("party" .. i)
				if not IsAnySecret(unitGUID) and unitGUID == senderGUID then
					return true
				end
			end
		end
	end
	return false
end

--- Checks whether the sender matches the configured audience filter.
-- @param chatType string Chat event channel type
-- @param author string|nil Sender name
-- @param senderGUID string|nil Sender character GUID
-- @param bnetIDAccount number|nil Sender Battle.net account ID
-- @param db table Initialized ProfessionLinkDB table
-- @return boolean True if the addon should respond to this sender
local function IsSenderAllowed(chatType, author, senderGUID, bnetIDAccount, db)
	if db.allowEveryone then
		return true
	end
	local effectiveGUID = (type(senderGUID) == "string" and senderGUID ~= "") and senderGUID or ResolveBNetCharacterGUID(bnetIDAccount)
	if db.allowFriends and IsSenderFriend(chatType, author, effectiveGUID) then
		return true
	end
	if db.allowGuildMembers and IsSenderGuildMember(chatType, author, effectiveGUID) then
		return true
	end
	if db.allowGroupMembers and IsSenderGroupMember(chatType, author, effectiveGUID) then
		return true
	end
	return false
end

--- Checks whether auto-replies are enabled for the given incoming chat type.
-- @param chatType string Chat event channel type
-- @param db table Initialized ProfessionLinkDB table
-- @return boolean True if the channel is enabled
local function IsChannelEnabled(chatType, db)
	if chatType == "WHISPER" then
		return db.respondWhisper == true
	elseif chatType == "BN_WHISPER" then
		return db.respondBNetWhisper == true
	elseif chatType == "GUILD" then
		return db.respondGuild == true
	elseif chatType == "PARTY" or chatType == "INSTANCE_CHAT" then
		return db.respondParty == true
	elseif chatType == "RAID" then
		return db.respondRaid == true
	end
	return false
end

--- Checks whether replies to guild/group requests should be posted in that channel instead of whispered.
-- @param chatType string Chat event channel type
-- @param db table Initialized ProfessionLinkDB table
-- @return boolean True if the addon should reply publicly in the source channel
local function ShouldReplyInChannel(chatType, db)
	if chatType == "GUILD" then
		return db.replyInGuild == true
	elseif chatType == "PARTY" or chatType == "INSTANCE_CHAT" then
		return db.replyInParty == true
	elseif chatType == "RAID" then
		return db.replyInRaid == true
	end
	return false
end

--- Truncates a UTF-8 string to at most maxBytes without splitting a multibyte character.
-- @param str string Input UTF-8 string
-- @param maxBytes number Maximum byte length
-- @return string Truncated string
local function TruncateUTF8(str, maxBytes)
	if #str <= maxBytes then
		return str
	end
	if maxBytes <= 0 then
		return ""
	end
	local endPos = maxBytes
	while endPos > 0 do
		local b = str:byte(endPos + 1)
		if not b or b < 0x80 or b >= 0xC0 then
			break
		end
		endPos = endPos - 1
	end
	return str:sub(1, endPos)
end

--- Appends the configured custom channel text without ever truncating the hyperlink.
-- @param link string Profession trade skill hyperlink
-- @return string Formatted chat payload within MAX_CHAT_LENGTH bytes
local function BuildChannelPayload(link)
	local customText = Trim(GetDB().customText or "")
	if customText == "" then
		return link
	end

	local maxSuffix = MAX_CHAT_LENGTH - #link - 1
	if maxSuffix <= 0 then
		return link
	end

	local suffix = TruncateUTF8(customText, maxSuffix)
	if suffix == "" then
		return link
	end

	return link .. " " .. suffix
end

--- Processes incoming whisper, Battle.net whisper, guild, or group chat profession link requests.
-- @param chatType string "WHISPER", "BN_WHISPER", "GUILD", "PARTY", "INSTANCE_CHAT", or "RAID"
-- @param delay number Per-sender throttle duration in seconds
-- @param replyWhenMissing boolean Whether to reply when the player lacks the profession
-- @param msg string Chat message payload
-- @param author string|nil Sender name
-- @param senderGUID string|nil Sender GUID
-- @param bnetIDAccount number|nil Sender Battle.net account ID (for BN_WHISPER)
local function HandleChatRequest(chatType, delay, replyWhenMissing, msg, author, senderGUID, bnetIDAccount)
	if IsChatLockedDown() or IsAnySecret(msg, author, senderGUID, bnetIDAccount) then
		return
	end
	if type(msg) ~= "string" then
		return
	end

	local db = GetDB()
	if not IsChannelEnabled(chatType, db) then
		return
	end

	local throttleKey
	if chatType == "BN_WHISPER" then
		if type(bnetIDAccount) ~= "number" then
			return
		end
		throttleKey = "bn:" .. tostring(bnetIDAccount)
	else
		if type(author) ~= "string" or IsPlayerSelf(author, senderGUID) then
			return
		end
		throttleKey = author
	end

	if not IsSenderAllowed(chatType, author, senderGUID, bnetIDAccount, db) then
		return
	end

	local trimmed = Trim(msg)
	if trimmed:sub(1, 1) ~= "!" then
		return
	end

	local triggerText = trimmed:sub(2)
	local isAllRequest = IsAllProfessionsRequest(triggerText)
	local profEntry = (not isAllRequest) and ResolveProfession(triggerText) or nil
	if not isAllRequest and not profEntry then
		return
	end

	if isAllRequest then
		if not db.respondAllProfessions then
			return
		end
		if chatType ~= "WHISPER" and chatType ~= "BN_WHISPER" and not db.respondAllInGroupChat then
			return
		end
	elseif db.disabledProfessions[profEntry.name] then
		return
	end

	local now = GetTime()
	if IsThrottled(throttleKey, delay, now) then
		return
	end

	local function DispatchReply(payload)
		if chatType == "BN_WHISPER" then
			return SendBNetWhisperByID(bnetIDAccount, payload)
		end
		if chatType == "WHISPER" then
			return SafeSendChatMessage(payload, "WHISPER", author)
		end
		if ShouldReplyInChannel(chatType, db) then
			return SafeSendChatMessage(payload, chatType)
		end
		return SafeSendChatMessage(payload, "WHISPER", author)
	end

	if isAllRequest then
		local links = GetPrimaryProfessionTradeLinks(true)
		if #links > 0 then
			local messages = BuildLinkMessages(links)
			local sentAny = false
			for _, message in ipairs(messages) do
				if DispatchReply(message) then
					sentAny = true
				end
			end
			if sentAny then
				MarkSent(throttleKey, now)
			end
		elseif replyWhenMissing then
			if DispatchReply(WHISPER_MISSING_ALL) then
				MarkSent(throttleKey, now)
			end
		end
		return
	end

	local link = GetProfessionTradeLink(profEntry)
	if link then
		if DispatchReply(link) then
			MarkSent(throttleKey, now)
		end
	elseif replyWhenMissing then
		local missingReply = WHISPER_MISSING_PREFIX .. GetLocalizedProfessionName(profEntry)
		if DispatchReply(missingReply) then
			MarkSent(throttleKey, now)
		end
	end
end

local frame = CreateFrame("Frame")
local eventHandlers = {}

function eventHandlers:ADDON_LOADED(loadedName)
	if loadedName ~= ADDON_NAME then
		return
	end
	GetDB()
	if ns.RegisterSettingsPanel then
		ns.RegisterSettingsPanel()
	end
	self:UnregisterEvent("ADDON_LOADED")
end

function eventHandlers:CHAT_MSG_WHISPER(msg, author, _, _, _, _, _, _, _, _, _, senderGUID)
	local db = GetDB()
	HandleChatRequest("WHISPER", db.whisperDelay, db.replyWhenMissing, msg, author, senderGUID)
end

function eventHandlers:CHAT_MSG_BN_WHISPER(msg, author, _, _, _, _, _, _, _, _, _, senderGUID, bnetIDAccount)
	local db = GetDB()
	HandleChatRequest("BN_WHISPER", db.whisperDelay, db.replyWhenMissing, msg, author, senderGUID, bnetIDAccount)
end

function eventHandlers:CHAT_MSG_GUILD(msg, author, _, _, _, _, _, _, _, _, _, senderGUID)
	HandleChatRequest("GUILD", GetDB().guildDelay, false, msg, author, senderGUID)
end

function eventHandlers:CHAT_MSG_PARTY(msg, author, _, _, _, _, _, _, _, _, _, senderGUID)
	HandleChatRequest("PARTY", GetDB().guildDelay, false, msg, author, senderGUID)
end
eventHandlers.CHAT_MSG_PARTY_LEADER = eventHandlers.CHAT_MSG_PARTY

function eventHandlers:CHAT_MSG_INSTANCE_CHAT(msg, author, _, _, _, _, _, _, _, _, _, senderGUID)
	HandleChatRequest("INSTANCE_CHAT", GetDB().guildDelay, false, msg, author, senderGUID)
end
eventHandlers.CHAT_MSG_INSTANCE_CHAT_LEADER = eventHandlers.CHAT_MSG_INSTANCE_CHAT

function eventHandlers:CHAT_MSG_RAID(msg, author, _, _, _, _, _, _, _, _, _, senderGUID)
	HandleChatRequest("RAID", GetDB().guildDelay, false, msg, author, senderGUID)
end
eventHandlers.CHAT_MSG_RAID_LEADER = eventHandlers.CHAT_MSG_RAID

frame:SetScript("OnEvent", function(self, event, ...)
	local handler = eventHandlers[event]
	if handler then
		handler(self, ...)
	end
end)

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("CHAT_MSG_WHISPER")
frame:RegisterEvent("CHAT_MSG_BN_WHISPER")
frame:RegisterEvent("CHAT_MSG_GUILD")
frame:RegisterEvent("CHAT_MSG_PARTY")
frame:RegisterEvent("CHAT_MSG_PARTY_LEADER")
frame:RegisterEvent("CHAT_MSG_INSTANCE_CHAT")
frame:RegisterEvent("CHAT_MSG_INSTANCE_CHAT_LEADER")
frame:RegisterEvent("CHAT_MSG_RAID")
frame:RegisterEvent("CHAT_MSG_RAID_LEADER")

--- Prints command usage, active flavor professions, and current channel message.
local function PrintHelp()
	local db = GetDB()
	local currentMsg = Trim(db.customText or "")
	if currentMsg == "" then
		currentMsg = "(none)"
	end

	local profNames = {}
	for _, entry in ipairs(PROFESSIONS) do
		table.insert(profNames, entry.name:lower() .. " (" .. entry.alias .. ")")
	end

	Print("Usage:")
	print("  /pf <profession>  (or /pl, /proflink) - Link a profession in your active chat")
	print("  /pf prof          - Link your main professions in your active chat")
	print("  /pf msg <text>    - Set custom text appended when linking in channels")
	print("  /pf msg clear     - Clear custom channel text")
	print("  /pf config        - Open the settings panel")
	print("  /pf help          - Show this help")
	print("  Professions: " .. table.concat(profNames, ", "))
	print("  Current channel text: " .. currentMsg)
end

--- Resolves the active or most recent chat edit box cleanly without legacy chatStyle assumptions.
-- @param explicitEditBox Frame|nil Edit box passed to the slash command handler
-- @return Frame|nil Resolved chat edit box
local function ResolveEditBox(explicitEditBox)
	if explicitEditBox then
		return explicitEditBox
	end
	if ChatEdit_GetActiveWindow then
		local active = ChatEdit_GetActiveWindow()
		if active then
			return active
		end
	end
	if ChatEdit_GetLastActiveWindow then
		local lastActive = ChatEdit_GetLastActiveWindow()
		if lastActive then
			return lastActive
		end
	end
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox then
		return DEFAULT_CHAT_FRAME.editBox
	end
	return nil
end

--- Sends a Battle.net whisper when the active chat target is BN_WHISPER.
-- @param target string BattleTag/presence target from editBox tellTarget
-- @param link string Profession trade skill hyperlink
-- @return boolean True if sent via Battle.net API
local function TrySendBNetWhisper(target, link)
	if type(target) ~= "string" or target == "" or not BNet_GetBNetIDAccount then
		return false
	end
	local bnetIDAccount = BNet_GetBNetIDAccount(target)
	return SendBNetWhisperByID(bnetIDAccount, link)
end

--- Sends one or more chat messages to the active chat target from the slash command.
-- @param messages table Array of chat payloads
-- @param editBox Frame|nil Edit box passed to the slash command handler
local function SendSlashMessages(messages, editBox)
	local eb = ResolveEditBox(editBox)
	local chatType = (eb and eb:GetAttribute("chatType")) or "SAY"

	if chatType == "WHISPER" then
		local target = eb and eb:GetAttribute("tellTarget")
		if type(target) == "string" and target ~= "" then
			for _, message in ipairs(messages) do
				SafeSendChatMessage(message, "WHISPER", target)
			end
		else
			Print("No whisper target found. Open a whisper first or use another chat channel.")
		end
	elseif chatType == "BN_WHISPER" then
		local target = eb and eb:GetAttribute("tellTarget")
		for i, message in ipairs(messages) do
			if not TrySendBNetWhisper(target, message) then
				if i == 1 then
					if ChatEdit_InsertLink then
						ChatEdit_InsertLink(table.concat(messages, " "))
					else
						Print("Unable to send Battle.net whisper directly.")
					end
				end
				break
			end
		end
	elseif chatType == "CHANNEL" then
		local target = eb and eb:GetAttribute("channelTarget")
		if (type(target) == "number" and target > 0) or (type(target) == "string" and Trim(target) ~= "") then
			for i, message in ipairs(messages) do
				local payload = (i == #messages) and BuildChannelPayload(message) or message
				SafeSendChatMessage(payload, "CHANNEL", target)
			end
		else
			Print("No channel target found. Select a chat channel first.")
		end
	else
		for _, message in ipairs(messages) do
			SafeSendChatMessage(message, chatType)
		end
	end
end

SLASH_PROFESSIONLINK1 = "/pf"
SLASH_PROFESSIONLINK2 = "/pl"
SLASH_PROFESSIONLINK3 = "/proflink"

SlashCmdList["PROFESSIONLINK"] = function(rawArgs, editBox)
	local trimmed = Trim(rawArgs)
	local lower = trimmed:lower()

	if trimmed == "" or lower == "help" then
		PrintHelp()
		return
	end

	if lower == "config" or lower == "options" or lower == "settings" then
		if ns.OpenSettings then
			ns.OpenSettings()
		else
			Print("Settings panel is not available.")
		end
		return
	end

	if lower == "msg" then
		local currentMsg = Trim(GetDB().customText or "")
		Print("Current channel text: " .. (currentMsg ~= "" and currentMsg or "(none)"))
		return
	end

	local msgArg = trimmed:match("^[Mm][Ss][Gg]%s+(.+)$")
	if msgArg then
		local cleanedArg = Trim(msgArg)
		local cleanedLower = cleanedArg:lower()
		if cleanedLower == "clear" or cleanedLower == "none" then
			GetDB().customText = ""
			Print("Custom channel text cleared.")
		else
			GetDB().customText = cleanedArg
			Print("Custom channel text set to: " .. cleanedArg)
		end
		if ns.RefreshSettingsPanel then
			ns.RefreshSettingsPanel()
		end
		return
	end

	if IsAllProfessionsRequest(trimmed) then
		if IsChatLockedDown() then
			Print("Cannot send profession links during chat messaging lockdown.")
			return
		end

		local links = GetPrimaryProfessionTradeLinks(false)
		if #links == 0 then
			Print("You don't seem to have any linkable main professions.")
			return
		end

		SendSlashMessages(BuildLinkMessages(links), editBox)
		return
	end

	local profEntry = ResolveProfession(trimmed)
	if not profEntry then
		Print("Unknown profession \"" .. trimmed .. "\". Type /pf help for options.")
		return
	end

	if IsChatLockedDown() then
		Print("Cannot send profession links during chat messaging lockdown.")
		return
	end

	local link = GetProfessionTradeLink(profEntry)
	if not link then
		Print("You don't seem to have " .. GetLocalizedProfessionName(profEntry) .. ".")
		return
	end

	SendSlashMessages({ link }, editBox)
end

ns.DEFAULTS = DEFAULTS
ns.PROFESSIONS = PROFESSIONS
ns.Trim = Trim
ns.Print = Print
ns.GetDB = GetDB
ns.ResetDB = ResetDB
ns.GetLocalizedProfessionName = GetLocalizedProfessionName
