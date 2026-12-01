local ADDON_NAME, ns = ...

local PANEL_TITLE = "Profession Link"
local COLUMN_LEFT_X = 16
local COLUMN_RIGHT_X = 330
local ROW_HEIGHT = 22

local optionsPanel
local categoryID
local customEditBox
local customStatusText
local controls = {}

--- Creates a section header font string anchored at the given position.
-- @param parent Frame Parent container frame
-- @param text string Header title
-- @param x number X offset from TOPLEFT
-- @param y number Y offset from TOPLEFT
-- @return FontString Created font string
local function CreateSectionHeader(parent, text, x, y)
	local header = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	header:SetPoint("TOPLEFT", x, y)
	header:SetText(text)
	return header
end

--- Creates a checkbutton with safe cross-client label resolution and enabled-state styling.
-- @param parent Frame Parent container frame
-- @param labelText string Display label
-- @param x number X offset from TOPLEFT
-- @param y number Y offset from TOPLEFT
-- @param onClick function Click handler receiving (self, checked)
-- @return CheckButton Created checkbutton
local function CreateCheckbox(parent, labelText, x, y, onClick)
	local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", x, y)
	cb:SetSize(24, 24)

	local label = cb.Text or cb.text
	if not label then
		label = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		label:SetPoint("LEFT", cb, "RIGHT", 4, 0)
		cb.Text = label
	else
		label:SetFontObject("GameFontHighlight")
	end
	label:SetText(labelText)
	cb:SetHitRectInsets(0, -math.min(240, math.max(80, label:GetStringWidth() + 12)), 0, 0)

	--- Updates interactive and visual enabled state for the checkbox and its label.
	-- @param enabled boolean Whether the checkbox is interactive
	function cb:SetEnabledState(enabled)
		self:SetEnabled(enabled)
		if enabled then
			label:SetTextColor(1, 1, 1)
		else
			label:SetTextColor(0.5, 0.5, 0.5)
		end
	end

	cb:SetScript("OnClick", function(self)
		local checked = self:GetChecked() == true
		if onClick then
			onClick(self, checked)
		end
	end)

	return cb
end

--- Updates dependent control enabled/disabled states to match current SavedVariables.
local function UpdateControlStates()
	if not optionsPanel then
		return
	end
	local db = ns.GetDB()
	controls.replyInGuild:SetEnabledState(db.respondGuild == true)
	controls.replyInParty:SetEnabledState(db.respondParty == true)
	controls.replyInRaid:SetEnabledState(db.respondRaid == true)
	controls.replyWhenMissing:SetEnabledState(db.respondWhisper == true or db.respondBNetWhisper == true)

	local restrictAudience = not db.allowEveryone
	controls.allowFriends:SetEnabledState(restrictAudience)
	controls.allowGuildMembers:SetEnabledState(restrictAudience)
	controls.allowGroupMembers:SetEnabledState(restrictAudience)

	local hasGroupChannel = db.respondGuild or db.respondParty or db.respondRaid
	controls.respondAllInGroupChat:SetEnabledState(db.respondAllProfessions and hasGroupChannel)
end

--- Synchronizes all settings panel controls from ProfessionLinkDB.
local function RefreshPanel()
	if not optionsPanel then
		return
	end
	local db = ns.GetDB()

	if customEditBox and not customEditBox:HasFocus() then
		customEditBox:SetText(db.customText or "")
		customEditBox:SetCursorPosition(0)
	end

	controls.respondWhisper:SetChecked(db.respondWhisper == true)
	controls.respondBNetWhisper:SetChecked(db.respondBNetWhisper == true)
	controls.respondGuild:SetChecked(db.respondGuild == true)
	controls.respondParty:SetChecked(db.respondParty == true)
	controls.respondRaid:SetChecked(db.respondRaid == true)
	controls.replyInGuild:SetChecked(db.replyInGuild == true)
	controls.replyInParty:SetChecked(db.replyInParty == true)
	controls.replyInRaid:SetChecked(db.replyInRaid == true)
	controls.replyWhenMissing:SetChecked(db.replyWhenMissing == true)

	controls.allowEveryone:SetChecked(db.allowEveryone == true)
	controls.allowFriends:SetChecked(db.allowFriends == true)
	controls.allowGuildMembers:SetChecked(db.allowGuildMembers == true)
	controls.allowGroupMembers:SetChecked(db.allowGroupMembers == true)

	controls.respondAllProfessions:SetChecked(db.respondAllProfessions == true)
	controls.respondAllInGroupChat:SetChecked(db.respondAllInGroupChat == true)

	if controls.professions then
		for _, item in ipairs(controls.professions) do
			item.checkButton:SetChecked(not db.disabledProfessions[item.name])
		end
	end

	UpdateControlStates()
end

--- Saves the custom channel message from the edit box into ProfessionLinkDB.
-- @param statusLabel string|nil Optional feedback text shown beside the buttons
local function SaveCustomText(statusLabel)
	if not customEditBox then
		return
	end
	local cleaned = ns.Trim(customEditBox:GetText() or "")
	ns.GetDB().customText = cleaned
	customEditBox:SetText(cleaned)
	if customStatusText and statusLabel then
		customStatusText:SetText(statusLabel)
	end
end

--- Builds the canvas settings panel frame and all interactive controls.
-- @return Frame Constructed settings panel
local function BuildOptionsPanel()
	local panel = CreateFrame("Frame")
	panel.name = PANEL_TITLE

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", COLUMN_LEFT_X, -16)
	title:SetText(PANEL_TITLE)

	local subtitle = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
	subtitle:SetText("Configure channel link text, where to look for profession requests, who can trigger replies, and which professions are enabled.")

	-- Section 1: Custom Channel Text
	CreateSectionHeader(panel, "Custom text appended in numbered channels (e.g. Trade):", COLUMN_LEFT_X, -62)

	customEditBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
	customEditBox:SetSize(340, 24)
	customEditBox:SetPoint("TOPLEFT", COLUMN_LEFT_X + 4, -80)
	customEditBox:SetAutoFocus(false)
	customEditBox:SetMaxLetters(200)

	local saveBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	saveBtn:SetSize(60, 22)
	saveBtn:SetPoint("LEFT", customEditBox, "RIGHT", 8, 0)
	saveBtn:SetText("Save")

	local clearBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	clearBtn:SetSize(60, 22)
	clearBtn:SetPoint("LEFT", saveBtn, "RIGHT", 6, 0)
	clearBtn:SetText("Clear")

	customStatusText = panel:CreateFontString(nil, "ARTWORK", "GameFontGreenSmall")
	customStatusText:SetPoint("LEFT", clearBtn, "RIGHT", 10, 0)
	customStatusText:SetText("")

	customEditBox:SetScript("OnEnterPressed", function(self)
		SaveCustomText("Saved")
		self:ClearFocus()
	end)
	customEditBox:SetScript("OnEscapePressed", function(self)
		self:SetText(ns.GetDB().customText or "")
		self:ClearFocus()
	end)
	customEditBox:SetScript("OnEditFocusLost", function()
		SaveCustomText()
	end)
	customEditBox:SetScript("OnTextChanged", function(_, userInput)
		if userInput and customStatusText then
			customStatusText:SetText("")
		end
	end)

	saveBtn:SetScript("OnClick", function()
		SaveCustomText("Saved")
		customEditBox:ClearFocus()
	end)
	clearBtn:SetScript("OnClick", function()
		customEditBox:SetText("")
		SaveCustomText("Cleared")
		customEditBox:ClearFocus()
	end)

	--- Binds a checkbox directly to a boolean key in ProfessionLinkDB.
	-- @param key string Key in ProfessionLinkDB
	-- @param labelText string Checkbox display label
	-- @param x number X offset from TOPLEFT
	-- @param y number Y offset from TOPLEFT
	local function BindBooleanOption(key, labelText, x, y)
		controls[key] = CreateCheckbox(panel, labelText, x, y, function(_, checked)
			ns.GetDB()[key] = checked
			UpdateControlStates()
		end)
	end

	-- Section 2: Where to look for profession requests
	CreateSectionHeader(panel, "Where to look for profession requests (replies whisper requester by default)", COLUMN_LEFT_X, -116)
	BindBooleanOption("respondWhisper", "Whispers", COLUMN_LEFT_X, -136)
	BindBooleanOption("respondBNetWhisper", "Battle.net Whispers", COLUMN_RIGHT_X, -136)
	BindBooleanOption("respondGuild", "Guild Chat", COLUMN_LEFT_X, -136 - ROW_HEIGHT)
	BindBooleanOption("replyInGuild", "Reply in Guild Chat", COLUMN_RIGHT_X, -136 - ROW_HEIGHT)
	BindBooleanOption("respondParty", "Party / Instance Chat", COLUMN_LEFT_X, -136 - ROW_HEIGHT * 2)
	BindBooleanOption("replyInParty", "Reply in Party / Instance Chat", COLUMN_RIGHT_X, -136 - ROW_HEIGHT * 2)
	BindBooleanOption("respondRaid", "Raid Chat", COLUMN_LEFT_X, -136 - ROW_HEIGHT * 3)
	BindBooleanOption("replyInRaid", "Reply in Raid Chat", COLUMN_RIGHT_X, -136 - ROW_HEIGHT * 3)
	BindBooleanOption("replyWhenMissing", "Reply \"I don't have ...\" on whispers", COLUMN_LEFT_X, -136 - ROW_HEIGHT * 4)

	-- Section 3: Who to Respond To
	CreateSectionHeader(panel, "Who to Respond To", COLUMN_LEFT_X, -256)
	BindBooleanOption("allowEveryone", "Everyone", COLUMN_LEFT_X, -276)
	BindBooleanOption("allowFriends", "Friends (Character & Battle.net)", COLUMN_RIGHT_X, -276)
	BindBooleanOption("allowGuildMembers", "Guild Members", COLUMN_LEFT_X, -276 - ROW_HEIGHT)
	BindBooleanOption("allowGroupMembers", "Party / Raid Members", COLUMN_RIGHT_X, -276 - ROW_HEIGHT)

	-- Section 4: What to Respond To
	CreateSectionHeader(panel, "What to Respond To", COLUMN_LEFT_X, -328)
	BindBooleanOption("respondAllProfessions", "Respond to !prof / !professions (up to 2 main)", COLUMN_LEFT_X, -348)
	BindBooleanOption("respondAllInGroupChat", "Allow !prof in Guild / Party / Raid", COLUMN_RIGHT_X, -348)

	local profLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	profLabel:SetPoint("TOPLEFT", COLUMN_LEFT_X, -374)
	profLabel:SetText("Professions to auto-reply for:")

	controls.professions = {}
	local profStartY = -392
	local profRowHeight = 21
	for index, entry in ipairs(ns.PROFESSIONS) do
		local col = (index - 1) % 2
		local row = math.floor((index - 1) / 2)
		local x = (col == 0) and COLUMN_LEFT_X or COLUMN_RIGHT_X
		local y = profStartY - (row * profRowHeight)

		local cb = CreateCheckbox(panel, ns.GetLocalizedProfessionName(entry), x, y, function(_, checked)
			ns.GetDB().disabledProfessions[entry.name] = checked and nil or true
		end)
		table.insert(controls.professions, { name = entry.name, checkButton = cb })
	end

	local totalRows = math.ceil(#ns.PROFESSIONS / 2)
	local resetY = profStartY - (totalRows * profRowHeight) - 10
	local resetBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	resetBtn:SetSize(140, 24)
	resetBtn:SetPoint("TOPLEFT", COLUMN_LEFT_X, resetY)
	resetBtn:SetText("Reset to Defaults")
	resetBtn:SetScript("OnClick", function()
		ns.ResetDB()
		if customStatusText then
			customStatusText:SetText("Defaults restored")
		end
		RefreshPanel()
	end)

	panel:SetScript("OnShow", function()
		if customStatusText then
			customStatusText:SetText("")
		end
		RefreshPanel()
	end)

	return panel
end

--- Registers the Profession Link canvas panel in Blizzard's Settings UI.
function ns.RegisterSettingsPanel()
	if optionsPanel then
		return
	end
	optionsPanel = BuildOptionsPanel()

	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local category = Settings.RegisterCanvasLayoutCategory(optionsPanel, PANEL_TITLE)
		Settings.RegisterAddOnCategory(category)
		categoryID = (category.GetID and category:GetID()) or category.ID
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(optionsPanel)
	end
end

--- Refreshes all visible settings panel controls if the panel has been built.
function ns.RefreshSettingsPanel()
	RefreshPanel()
end

--- Opens the Profession Link settings panel when out of combat.
function ns.OpenSettings()
	if InCombatLockdown and InCombatLockdown() then
		ns.Print("Cannot open settings panel during combat.")
		return
	end
	if not optionsPanel then
		ns.RegisterSettingsPanel()
	end
	if Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(categoryID or PANEL_TITLE)
	elseif InterfaceOptionsFrame_OpenToCategory and optionsPanel then
		InterfaceOptionsFrame_OpenToCategory(optionsPanel)
		InterfaceOptionsFrame_OpenToCategory(optionsPanel)
	end
end
