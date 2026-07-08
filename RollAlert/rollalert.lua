--[[
RollAlert v1.5 - Corsair Roll Timer Alerts for Ashita v4

RollAlert tracks Corsair roll timers, displays reminder alerts, and provides
a configurable settings window for duration, split rolling, GUI, and sound
preferences.

Install:
  Ashita\addons\rollalert\rollalert.lua
  /addon load rollalert

Commands:
  /rollalert                  Show active timers and current settings.
  /rollalert settings         Toggle the settings window.
  /rollalert clear            Clear all active timers.
  /rollalert clearlast        Clear the most recently tracked roll.
  /rollalert remove Chaos Roll
                              Remove a specific roll timer.
  /rollalert test             Start a test Chaos Roll timer.

Manual setting adjustments:
  /rollalert merits 5         Set Phantom Roll merits.
  /rollalert custom 30        Add custom duration bonus seconds.
  /rollalert res 3840 2160    Set screen resolution.
  /rollalert split            Toggle Split Rolling mode.
  /rollalert sound            Toggle sound alerts.
  /rollalert sound 1          Select Alert 1 sound.
  /rollalert sound 2          Select Alert 2 sound.
  /rollalert sound 3          Select Alert 3 sound.
  /rollalert sound 9          Select Alert 1-9 sound.
  /rollalert testsound        Play the selected sound.

Split Rolling:
  OFF = remove tracked timers when the matching roll buff is no longer active.
  ON  = keep timers running after later rolls overwrite your own buffs, useful
        when maintaining separate roll sets for different groups.

Settings are saved to:
  Ashita\addons\rollalert\settings.lua
]]

addon.name      = 'rollalert';
addon.author    = 'Rozalice / Niivek';
addon.version   = '1.5';
addon.desc      = 'Corsair roll timer alerts with persistent GUI settings and sound alerts.';

require('common');
local imgui = require('imgui');

-- ============================================================================
-- Default settings
-- ============================================================================

local baseDuration = 300;
local phantomRollMerits = 0;
local meritBonusSeconds = 20;
local customBonusSeconds = 0;

local guiEnabled = true;
local guiAlertSeconds = 8;
local guiAlertText = '';
local guiAlertExpire = 0;

local soundEnabled = true;
local selectedSound = 1;

local warningAlert1Enabled = true;
local warningAlert2Enabled = true;
local warningAlert3Enabled = true;
local expiredAlertEnabled = true;

local warningAlert1Seconds = 120;
local warningAlert2Seconds = 60;
local warningAlert3Seconds = 30;

local useSharedWarningSound = true;
local sharedWarningSound = 1;
local warningAlert1Sound = 1;
local warningAlert2Sound = 1;
local warningAlert3Sound = 1;
local expiredAlertSound = 6;

local splitRollingEnabled = false;
local lastBuffCheck = 0;

local screenWidth = 3840;
local screenHeight = 2160;
local guiWindowWidthEstimate = 360;
local guiPosX = 1740;
local guiPosY = 540;

local showSettingsGui = false;

local editBaseDuration = T{ baseDuration };
local editMeritBonusSeconds = T{ meritBonusSeconds };
local editCustomBonusSeconds = T{ customBonusSeconds };
local editGuiAlertSeconds = T{ guiAlertSeconds };
local editScreenWidth = T{ screenWidth };
local editScreenHeight = T{ screenHeight };
local editGuiEnabled = T{ guiEnabled };
local editSoundEnabled = T{ soundEnabled };

local activeRolls = {};
local lastRollName = nil;
local lastCheck = 0;

-- Buff/action IDs for Corsair rolls. These are taken from standard roll packet
-- tracking logic and include newer rolls supported by RollTracker.
local corsairRollIDs = {
    [98] = 'Fighter\'s Roll',
    [99] = 'Monk\'s Roll',
    [100] = 'Healer\'s Roll',
    [101] = 'Wizard\'s Roll',
    [102] = 'Warlock\'s Roll',
    [103] = 'Rogue\'s Roll',
    [104] = 'Gallant\'s Roll',
    [105] = 'Chaos Roll',
    [106] = 'Beast Roll',
    [107] = 'Choral Roll',
    [108] = 'Hunter\'s Roll',
    [109] = 'Samurai Roll',
    [110] = 'Ninja Roll',
    [111] = 'Drachen Roll',
    [112] = 'Evoker\'s Roll',
    [113] = 'Magus\'s Roll',
    [114] = 'Corsair\'s Roll',
    [115] = 'Puppet Roll',
    [116] = 'Dancer\'s Roll',
    [117] = 'Scholar\'s Roll',
    [118] = 'Bolter\'s Roll',
    [119] = 'Caster\'s Roll',
    [120] = 'Courser\'s Roll',
    [121] = 'Blitzer\'s Roll',
    [122] = 'Tactician\'s Roll',
    [302] = 'Allies\' Roll',
    [303] = 'Miser\'s Roll',
    [304] = 'Companion\'s Roll',
    [305] = 'Avenger\'s Roll',
    [390] = 'Naturalist\'s Roll',
    [391] = 'Runeist\'s Roll',
};

local rollNames = T{};
for _, name in pairs(corsairRollIDs) do
    table.insert(rollNames, name);
end

local RemoveRollTimer;

local corsairRollBuffIdsByName = {};
for id, name in pairs(corsairRollIDs) do
    corsairRollBuffIdsByName[name] = id;
end

local function GetActiveBuffIdSet()
    local activeBuffs = {};

    local ok = pcall(function()
        local player = AshitaCore:GetMemoryManager():GetPlayer();

        for i = 0, 31 do
            local buffId = player:GetBuff(i);

            if buffId ~= nil and buffId ~= 0 and buffId ~= 255 then
                activeBuffs[buffId] = true;
            end
        end
    end);

    if ok == false then
        return nil;
    end

    return activeBuffs;
end

local function ReconcileTimersWithActiveBuffs()
    if splitRollingEnabled == true then
        return;
    end

    local activeBuffs = GetActiveBuffIdSet();

    if activeBuffs == nil then
        return;
    end

    local toRemove = {};

    for rollName, data in pairs(activeRolls) do
        if data.expired == false then
            local buffId = corsairRollBuffIdsByName[rollName];

            if buffId ~= nil and activeBuffs[buffId] ~= true then
                table.insert(toRemove, rollName);
            end
        end
    end

    for _, rollName in ipairs(toRemove) do
        RemoveRollTimer(rollName, 'buff no longer active');
    end
end


-- ============================================================================
-- Utility
-- ============================================================================

local function Echo(message)
    AshitaCore:GetChatManager():QueueCommand(-1, '/echo [RollAlert] ' .. message);
end

local function FormatTime(seconds)
    seconds = tonumber(seconds) or 0;
    if seconds < 0 then
        seconds = 0;
    end

    local minutes = math.floor(seconds / 60);
    local secs = math.floor(seconds % 60);
    return string.format('%d:%02d', minutes, secs);
end

local function ClampNumber(value, minValue, maxValue, fallback)
    local n = tonumber(value);
    if n == nil then
        return fallback;
    end
    if n < minValue then
        return minValue;
    end
    if n > maxValue then
        return maxValue;
    end
    return math.floor(n);
end

local function UpdateGuiPosition()
    guiPosX = math.floor((screenWidth / 2) - (guiWindowWidthEstimate / 2));
    guiPosY = math.floor(screenHeight * 0.25);
end

local function SyncEditBuffers()
    editBaseDuration[1] = baseDuration;
    editMeritBonusSeconds[1] = meritBonusSeconds;
    editCustomBonusSeconds[1] = customBonusSeconds;
    editGuiAlertSeconds[1] = guiAlertSeconds;
    editScreenWidth[1] = screenWidth;
    editScreenHeight[1] = screenHeight;
    editGuiEnabled[1] = guiEnabled;
    editSoundEnabled[1] = soundEnabled;
end

local function GetSettingsPath()
    local ok, installPath = pcall(function()
        return AshitaCore:GetInstallPath();
    end);

    if ok and installPath ~= nil then
        return installPath .. 'addons\\rollalert\\settings.lua';
    end

    return 'addons\\rollalert\\settings.lua';
end

local function GetSoundPath(index)
    index = ClampNumber(index, 1, 9, 1);

    local ok, installPath = pcall(function()
        return AshitaCore:GetInstallPath();
    end);

    local fileName = 'Alert ' .. tostring(index) .. '.wav';

    if ok and installPath ~= nil then
        return installPath .. 'addons\\rollalert\\Sounds\\' .. fileName;
    end

    return 'addons\\rollalert\\Sounds\\' .. fileName;
end

local function GetRollDuration()
    return baseDuration + (phantomRollMerits * meritBonusSeconds) + customBonusSeconds;
end

local function SaveSettings(showMessage)
    local path = GetSettingsPath();
    local file = io.open(path, 'w');

    if file == nil then
        Echo('Could not save settings file: ' .. path);
        return false;
    end

    file:write('return {\n');
    file:write('    baseDuration = ' .. tostring(baseDuration) .. ',\n');
    file:write('    phantomRollMerits = ' .. tostring(phantomRollMerits) .. ',\n');
    file:write('    meritBonusSeconds = ' .. tostring(meritBonusSeconds) .. ',\n');
    file:write('    customBonusSeconds = ' .. tostring(customBonusSeconds) .. ',\n');
    file:write('    guiEnabled = ' .. tostring(guiEnabled) .. ',\n');
    file:write('    guiAlertSeconds = ' .. tostring(guiAlertSeconds) .. ',\n');
    file:write('    soundEnabled = ' .. tostring(soundEnabled) .. ',\n');
    file:write('    selectedSound = ' .. tostring(selectedSound) .. ',\n');
    file:write('    warningAlert1Enabled = ' .. tostring(warningAlert1Enabled) .. ',\n');
    file:write('    warningAlert2Enabled = ' .. tostring(warningAlert2Enabled) .. ',\n');
    file:write('    warningAlert3Enabled = ' .. tostring(warningAlert3Enabled) .. ',\n');
    file:write('    expiredAlertEnabled = ' .. tostring(expiredAlertEnabled) .. ',\n');
    file:write('    warningAlert1Seconds = ' .. tostring(warningAlert1Seconds) .. ',\n');
    file:write('    warningAlert2Seconds = ' .. tostring(warningAlert2Seconds) .. ',\n');
    file:write('    warningAlert3Seconds = ' .. tostring(warningAlert3Seconds) .. ',\n');
    file:write('    useSharedWarningSound = ' .. tostring(useSharedWarningSound) .. ',\n');
    file:write('    sharedWarningSound = ' .. tostring(sharedWarningSound) .. ',\n');
    file:write('    warningAlert1Sound = ' .. tostring(warningAlert1Sound) .. ',\n');
    file:write('    warningAlert2Sound = ' .. tostring(warningAlert2Sound) .. ',\n');
    file:write('    warningAlert3Sound = ' .. tostring(warningAlert3Sound) .. ',\n');
    file:write('    expiredAlertSound = ' .. tostring(expiredAlertSound) .. ',\n');
    file:write('    splitRollingEnabled = ' .. tostring(splitRollingEnabled) .. ',\n');
    file:write('    screenWidth = ' .. tostring(screenWidth) .. ',\n');
    file:write('    screenHeight = ' .. tostring(screenHeight) .. ',\n');
    file:write('}\n');
    file:close();

    if showMessage == true then
        Echo('Settings saved.');
    end

    return true;
end

local function LoadSettings()
    local path = GetSettingsPath();
    local loader = loadfile(path);

    if loader == nil then
        UpdateGuiPosition();
        SyncEditBuffers();
        return;
    end

    local ok, saved = pcall(loader);
    if ok == false or type(saved) ~= 'table' then
        Echo('Settings file could not be loaded. Using defaults.');
        UpdateGuiPosition();
        SyncEditBuffers();
        return;
    end

    baseDuration = ClampNumber(saved.baseDuration, 30, 3600, baseDuration);
    phantomRollMerits = ClampNumber(saved.phantomRollMerits, 0, 5, phantomRollMerits);
    meritBonusSeconds = ClampNumber(saved.meritBonusSeconds, 0, 120, meritBonusSeconds);
    customBonusSeconds = ClampNumber(saved.customBonusSeconds, 0, 3600, customBonusSeconds);
    guiAlertSeconds = ClampNumber(saved.guiAlertSeconds, 1, 60, guiAlertSeconds);
    screenWidth = ClampNumber(saved.screenWidth, 640, 10000, screenWidth);
    screenHeight = ClampNumber(saved.screenHeight, 480, 10000, screenHeight);

    if type(saved.guiEnabled) == 'boolean' then
        guiEnabled = saved.guiEnabled;
    end

    if type(saved.soundEnabled) == 'boolean' then
        soundEnabled = saved.soundEnabled;
    end

    selectedSound = ClampNumber(saved.selectedSound, 1, 9, selectedSound);

    if type(saved.warningAlert1Enabled) == 'boolean' then warningAlert1Enabled = saved.warningAlert1Enabled; end
    if type(saved.warningAlert2Enabled) == 'boolean' then warningAlert2Enabled = saved.warningAlert2Enabled; end
    if type(saved.warningAlert3Enabled) == 'boolean' then warningAlert3Enabled = saved.warningAlert3Enabled; end
    if type(saved.expiredAlertEnabled) == 'boolean' then expiredAlertEnabled = saved.expiredAlertEnabled; end
    if type(saved.useSharedWarningSound) == 'boolean' then useSharedWarningSound = saved.useSharedWarningSound; end

    warningAlert1Seconds = ClampNumber(saved.warningAlert1Seconds, 1, 360, warningAlert1Seconds);
    warningAlert2Seconds = ClampNumber(saved.warningAlert2Seconds, 1, 360, warningAlert2Seconds);
    warningAlert3Seconds = ClampNumber(saved.warningAlert3Seconds, 1, 360, warningAlert3Seconds);

    sharedWarningSound = ClampNumber(saved.sharedWarningSound, 1, 9, sharedWarningSound);
    warningAlert1Sound = ClampNumber(saved.warningAlert1Sound, 1, 9, warningAlert1Sound);
    warningAlert2Sound = ClampNumber(saved.warningAlert2Sound, 1, 9, warningAlert2Sound);
    warningAlert3Sound = ClampNumber(saved.warningAlert3Sound, 1, 9, warningAlert3Sound);
    expiredAlertSound = ClampNumber(saved.expiredAlertSound, 1, 9, expiredAlertSound);

    if type(saved.splitRollingEnabled) == 'boolean' then
        splitRollingEnabled = saved.splitRollingEnabled;
    end

    UpdateGuiPosition();
    SyncEditBuffers();
end

local function ApplyEditBuffers()
    baseDuration = ClampNumber(editBaseDuration[1], 30, 3600, baseDuration);
    meritBonusSeconds = ClampNumber(editMeritBonusSeconds[1], 0, 120, meritBonusSeconds);
    customBonusSeconds = ClampNumber(editCustomBonusSeconds[1], 0, 3600, customBonusSeconds);
    guiAlertSeconds = ClampNumber(editGuiAlertSeconds[1], 1, 60, guiAlertSeconds);
    screenWidth = ClampNumber(editScreenWidth[1], 640, 10000, screenWidth);
    screenHeight = ClampNumber(editScreenHeight[1], 480, 10000, screenHeight);
    guiEnabled = editGuiEnabled[1] == true;
    soundEnabled = editSoundEnabled[1] == true;

    UpdateGuiPosition();
    SyncEditBuffers();
end

local function ShowSettingsText()
    Echo('Settings: base=' .. FormatTime(baseDuration)
        .. ' | merits=' .. tostring(phantomRollMerits)
        .. ' | merit bonus=' .. tostring(meritBonusSeconds) .. 's'
        .. ' | custom bonus=' .. tostring(customBonusSeconds) .. 's'
        .. ' | total=' .. FormatTime(GetRollDuration())
        .. ' | gui=' .. tostring(guiEnabled)
        .. ' | gui time=' .. tostring(guiAlertSeconds) .. 's'
        .. ' | sound=' .. tostring(soundEnabled)
        .. ' | selected sound=Alert ' .. tostring(selectedSound)
        .. ' | split rolling=' .. tostring(splitRollingEnabled)
        .. ' | alerts=' .. tostring(warningAlert1Seconds) .. '/' .. tostring(warningAlert2Seconds) .. '/' .. tostring(warningAlert3Seconds) .. 's'
        .. ' | res=' .. tostring(screenWidth) .. 'x' .. tostring(screenHeight)
        .. ' | gui pos=' .. tostring(guiPosX) .. ',' .. tostring(guiPosY) .. '.');
end

local function ShowGuiAlert(message)
    if guiEnabled == false then
        return;
    end

    guiAlertText = message;
    guiAlertExpire = os.clock() + guiAlertSeconds;
end

local function PlayAlertSound(soundIndex)
    if soundEnabled == false then
        return;
    end

    local path = GetSoundPath(soundIndex or selectedSound);

    -- Ashita v4 commonly supports ashita.misc.play_sound(path).
    -- pcall prevents addon errors if the local build does not support sound playback
    -- or if the selected file is missing.
    local ok = pcall(function()
        ashita.misc.play_sound(path);
    end);

    if ok == false then
        -- Do not spam errors during combat alerts. The echo/GUI alert still works.
        return;
    end
end

local function Alert(message, playSound, soundIndex)
    Echo(message);
    ShowGuiAlert(message);

    if playSound == true then
        PlayAlertSound(soundIndex);
    end
end

-- ============================================================================
-- Roll timer logic
-- ============================================================================

local function StartRollTimer(rollName)
    local duration = GetRollDuration();

    activeRolls[rollName] = {
        expires = os.clock() + duration,
        duration = duration,
        warned120 = false,
        warned60 = false,
        warned30 = false,
        expired = false,
    };

    lastRollName = rollName;
    Alert(rollName .. ' timer started. Duration: ' .. FormatTime(duration) .. '.');
end

local function ShowTimers()
    local now = os.clock();
    local found = false;

    ShowSettingsText();

    for rollName, data in pairs(activeRolls) do
        if data.expired == false then
            found = true;
            Echo(rollName .. ' remaining: ' .. FormatTime(data.expires - now)
                .. ' / ' .. FormatTime(data.duration) .. '.');
        end
    end

    if found == false then
        Echo('No active roll timers.');
    end
end

local function ClearTimers(reason, silent)
    activeRolls = {};
    lastRollName = nil;

    if silent == true then
        return;
    end

    if reason ~= nil and reason ~= '' then
        Alert('All roll timers cleared: ' .. reason .. '.');
    else
        Alert('All roll timers cleared.');
    end
end

RemoveRollTimer = function(rollName, reason)
    if rollName == nil or rollName == '' then
        return false;
    end

    if activeRolls[rollName] ~= nil then
        activeRolls[rollName] = nil;

        if lastRollName == rollName then
            lastRollName = nil;
        end

        if reason ~= nil and reason ~= '' then
            Echo(rollName .. ' timer removed: ' .. reason .. '.');
        else
            Echo(rollName .. ' timer removed.');
        end

        return true;
    end

    return false;
end

local function ClearLastRoll(reason)
    if lastRollName ~= nil and activeRolls[lastRollName] ~= nil then
        RemoveRollTimer(lastRollName, reason or 'manual clear last');
        return true;
    end

    Echo('No recent roll timer found to clear.');
    return false;
end

local function FindRollNameInText(rawText)
    if rawText == nil then
        return nil;
    end

    local lower = string.lower(rawText);

    for _, rollName in ipairs(rollNames) do
        if string.find(lower, string.lower(rollName), 1, true) ~= nil then
            return rollName;
        end
    end

    return nil;
end

local function NormalizeCommand(raw)
    if raw == nil then
        return '';
    end
    return string.lower(raw);
end

-- ============================================================================
-- Commands
-- ============================================================================

local function SetAndSave()
    ApplyEditBuffers();
    SaveSettings(false);
end

local function HandleRollAlertCommand(args)
    local sub = string.lower(args[2] or '');

    if sub == '' then
        ShowTimers();
        return;
    end

    if sub == 'settings' or sub == 'config' then
        showSettingsGui = not showSettingsGui;
        SyncEditBuffers();
        return;
    end

    if sub == 'clear' then
        ClearTimers();
        return;
    end

    if sub == 'clearlast' or sub == 'lastclear' then
        ClearLastRoll('manual clear last');
        return;
    end

    if sub == 'remove' or sub == 'delete' then
        local requested = table.concat(args, ' ', 3);
        local rollName = FindRollNameInText(requested);

        if rollName ~= nil then
            if RemoveRollTimer(rollName, 'manual removal') == false then
                Echo(rollName .. ' was not currently tracked.');
            end
        else
            Echo('Use: /rollalert remove Chaos Roll');
        end

        return;
    end

    if sub == 'test' then
        StartRollTimer('Chaos Roll');
        return;
    end

    if sub == 'base' or sub == 'duration' then
        baseDuration = ClampNumber(args[3], 30, 3600, baseDuration);
        SyncEditBuffers();
        SaveSettings(false);
        ShowSettingsText();
        return;
    end

    if sub == 'merits' or sub == 'merit' then
        phantomRollMerits = ClampNumber(args[3], 0, 5, phantomRollMerits);
        SyncEditBuffers();
        SaveSettings(false);
        ShowSettingsText();
        return;
    end

    if sub == 'meritbonus' or sub == 'bonus' then
        meritBonusSeconds = ClampNumber(args[3], 0, 120, meritBonusSeconds);
        SyncEditBuffers();
        SaveSettings(false);
        ShowSettingsText();
        return;
    end

    if sub == 'custombonus' or sub == 'custom' then
        customBonusSeconds = ClampNumber(args[3], 0, 3600, customBonusSeconds);
        SyncEditBuffers();
        SaveSettings(false);
        ShowSettingsText();
        return;
    end

    if sub == 'gui' then
        guiEnabled = not guiEnabled;
        SyncEditBuffers();
        SaveSettings(false);
        Echo('GUI alerts: ' .. tostring(guiEnabled));
        return;
    end

    if sub == 'guitime' then
        guiAlertSeconds = ClampNumber(args[3], 1, 60, guiAlertSeconds);
        SyncEditBuffers();
        SaveSettings(false);
        ShowSettingsText();
        return;
    end

    if sub == 'sound' then
        if args[3] ~= nil then
            selectedSound = ClampNumber(args[3], 1, 9, selectedSound);
            SyncEditBuffers();
            SaveSettings(false);
            Echo('Selected sound: Alert ' .. tostring(selectedSound));
        else
            soundEnabled = not soundEnabled;
            SyncEditBuffers();
            SaveSettings(false);
            Echo('Sound alerts: ' .. tostring(soundEnabled));
        end
        return;
    end

    if sub == 'testsound' or sub == 'playsound' then
        PlayAlertSound();
        Echo('Played selected sound: Alert ' .. tostring(selectedSound));
        return;
    end

    if sub == 'split' or sub == 'splitrolling' then
        splitRollingEnabled = not splitRollingEnabled;
        SaveSettings(false);
        Echo('Split Rolling: ' .. tostring(splitRollingEnabled));
        return;
    end

    if sub == 'resolution' or sub == 'res' then
        screenWidth = ClampNumber(args[3], 640, 10000, screenWidth);
        screenHeight = ClampNumber(args[4], 480, 10000, screenHeight);
        UpdateGuiPosition();
        SyncEditBuffers();
        SaveSettings(false);
        ShowSettingsText();
        return;
    end

    Echo('Commands: /rollalert | /rollalert settings | /rollalert clear | /rollalert clearlast | /rollalert remove Chaos Roll | /rollalert test');
end

-- ============================================================================
-- GUI drawing
-- ============================================================================

local function DrawGuiAlert()
    if guiEnabled == false then
        return;
    end

    if guiAlertText == nil or guiAlertText == '' then
        return;
    end

    if os.clock() > guiAlertExpire then
        return;
    end

    local flags = bit.bor(
        ImGuiWindowFlags_NoTitleBar,
        ImGuiWindowFlags_NoResize,
        ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoSavedSettings
    );

    imgui.SetNextWindowBgAlpha(0.75);
    imgui.SetNextWindowPos({ guiPosX, guiPosY }, ImGuiCond_Always);

    if imgui.Begin('RollAlert##popup', true, flags) then
        imgui.Text('[RollAlert]');
        imgui.Separator();
        imgui.Text(guiAlertText);
    end
    imgui.End();
end

local function DrawSettingsGui()
    if showSettingsGui == false then
        return;
    end

    local flags = bit.bor(
        ImGuiWindowFlags_AlwaysAutoResize,
        ImGuiWindowFlags_NoSavedSettings
    );

    imgui.SetNextWindowPos({ guiPosX, guiPosY + 130 }, ImGuiCond_FirstUseEver);

    local open = T{ showSettingsGui };

    if imgui.Begin('RollAlert Settings', open, flags) then
        imgui.Text('RollAlert Settings');
        imgui.Separator();

        imgui.Text('Phantom Roll Merits');
        imgui.Text('Click one box. This acts like a 0-5 selector.');

        for i = 0, 5 do
            local checked = T{ phantomRollMerits == i };
            if imgui.Checkbox(tostring(i), checked) then
                phantomRollMerits = i;
                SyncEditBuffers();
                SaveSettings(false);
            end
            if i < 5 then
                imgui.SameLine();
            end
        end

        imgui.Separator();

        if imgui.InputInt('Base duration seconds', editBaseDuration) then
            ApplyEditBuffers();
        end

        if imgui.InputInt('Seconds per merit', editMeritBonusSeconds) then
            ApplyEditBuffers();
        end

        if imgui.InputInt('Custom bonus seconds', editCustomBonusSeconds) then
            ApplyEditBuffers();
        end

        imgui.Text('Total roll duration: ' .. FormatTime(GetRollDuration()));

        imgui.Separator();

        local splitChecked = T{ splitRollingEnabled };
        if imgui.Checkbox('Split Rolling mode', splitChecked) then
            splitRollingEnabled = splitChecked[1] == true;
            SaveSettings(false);
        end

        imgui.Text('Split OFF: remove timers when roll buff is no longer active on you.');
        imgui.Text('Split ON: keep timers even if later rolls overwrite yours.');

        imgui.Separator();
        imgui.Text('Alert Timing');

        local alert1Enabled = T{ warningAlert1Enabled };
        if imgui.Checkbox('Timer Alert 1', alert1Enabled) then
            warningAlert1Enabled = alert1Enabled[1] == true;
            SaveSettings(false);
        end
        imgui.SameLine();
        local alert1Seconds = T{ warningAlert1Seconds };
        if imgui.InputInt('Alert 1 seconds remaining', alert1Seconds) then
            warningAlert1Seconds = ClampNumber(alert1Seconds[1], 1, 360, warningAlert1Seconds);
            SaveSettings(false);
        end

        local alert2Enabled = T{ warningAlert2Enabled };
        if imgui.Checkbox('Timer Alert 2', alert2Enabled) then
            warningAlert2Enabled = alert2Enabled[1] == true;
            SaveSettings(false);
        end
        imgui.SameLine();
        local alert2Seconds = T{ warningAlert2Seconds };
        if imgui.InputInt('Alert 2 seconds remaining', alert2Seconds) then
            warningAlert2Seconds = ClampNumber(alert2Seconds[1], 1, 360, warningAlert2Seconds);
            SaveSettings(false);
        end

        local alert3Enabled = T{ warningAlert3Enabled };
        if imgui.Checkbox('Timer Alert 3', alert3Enabled) then
            warningAlert3Enabled = alert3Enabled[1] == true;
            SaveSettings(false);
        end
        imgui.SameLine();
        local alert3Seconds = T{ warningAlert3Seconds };
        if imgui.InputInt('Alert 3 seconds remaining', alert3Seconds) then
            warningAlert3Seconds = ClampNumber(alert3Seconds[1], 1, 360, warningAlert3Seconds);
            SaveSettings(false);
        end

        local expiredEnabled = T{ expiredAlertEnabled };
        if imgui.Checkbox('Expired Alert', expiredEnabled) then
            expiredAlertEnabled = expiredEnabled[1] == true;
            SaveSettings(false);
        end
        imgui.Text('Warning alert seconds are limited to 1-360.');

        imgui.Separator();
        imgui.Text('Alert Sounds');

        local sharedSound = T{ useSharedWarningSound };
        if imgui.Checkbox('Use same sound for warning alerts', sharedSound) then
            useSharedWarningSound = sharedSound[1] == true;
            SaveSettings(false);
        end

        if useSharedWarningSound == true then
            imgui.Text('Shared warning sound');
            for i = 1, 9 do
                local checked = T{ sharedWarningSound == i };
                if imgui.Checkbox('Warn ' .. tostring(i), checked) then
                    sharedWarningSound = i;
                    SaveSettings(false);
                end
                if i < 9 then imgui.SameLine(); end
            end
        else
            imgui.Text('Timer Alert 1 sound');
            for i = 1, 9 do
                local checked = T{ warningAlert1Sound == i };
                if imgui.Checkbox('A1-' .. tostring(i), checked) then
                    warningAlert1Sound = i;
                    SaveSettings(false);
                end
                if i < 9 then imgui.SameLine(); end
            end

            imgui.Text('Timer Alert 2 sound');
            for i = 1, 9 do
                local checked = T{ warningAlert2Sound == i };
                if imgui.Checkbox('A2-' .. tostring(i), checked) then
                    warningAlert2Sound = i;
                    SaveSettings(false);
                end
                if i < 9 then imgui.SameLine(); end
            end

            imgui.Text('Timer Alert 3 sound');
            for i = 1, 9 do
                local checked = T{ warningAlert3Sound == i };
                if imgui.Checkbox('A3-' .. tostring(i), checked) then
                    warningAlert3Sound = i;
                    SaveSettings(false);
                end
                if i < 9 then imgui.SameLine(); end
            end
        end

        imgui.Text('Expired alert sound');
        for i = 1, 9 do
            local checked = T{ expiredAlertSound == i };
            if imgui.Checkbox('Exp ' .. tostring(i), checked) then
                expiredAlertSound = i;
                SaveSettings(false);
            end
            if i < 9 then imgui.SameLine(); end
        end

        imgui.Separator();

        if imgui.Checkbox('Enable GUI alerts', editGuiEnabled) then
            ApplyEditBuffers();
        end

        if imgui.Checkbox('Enable sound alerts', editSoundEnabled) then
            ApplyEditBuffers();
            SaveSettings(false);
        end

        imgui.Text('Alert sound');
        for i = 1, 9 do
            local label = 'Alert ' .. tostring(i);
            local checked = T{ selectedSound == i };

            if imgui.Checkbox(label, checked) then
                selectedSound = i;
                SyncEditBuffers();
                SaveSettings(false);
            end

            if i < 4 then
                imgui.SameLine();
            end
        end

        if imgui.Button('Play Selected Sound') then
            PlayAlertSound();
        end

        imgui.Text('Selected: Alert ' .. tostring(selectedSound) .. '.wav');
        imgui.Text('Sound folder: Ashita\\addons\\rollalert\\Sounds\\');
        imgui.Text('Files: Alert 1.wav through Alert 9.wav');

        if imgui.InputInt('GUI alert seconds', editGuiAlertSeconds) then
            ApplyEditBuffers();
        end

        if imgui.InputInt('Screen width', editScreenWidth) then
            ApplyEditBuffers();
        end

        if imgui.InputInt('Screen height', editScreenHeight) then
            ApplyEditBuffers();
        end

        imgui.Text('Alert popup position: ' .. tostring(guiPosX) .. ', ' .. tostring(guiPosY));

        imgui.Separator();

        if imgui.Button('Save Settings') then
            SetAndSave();
        end

        imgui.SameLine();

        if imgui.Button('Close') then
            SetAndSave();
            showSettingsGui = false;
        end

        imgui.SameLine();

        if imgui.Button('Test Alert') then
            Alert('Test GUI alert. Total duration: ' .. FormatTime(GetRollDuration()) .. '.');
        end

        imgui.Separator();
        imgui.Text('Chat shortcuts:');
        imgui.Text('/rollalert merits 5');
        imgui.Text('/rollalert custom 30');
        imgui.Text('/rollalert res 3840 2160');
        imgui.Text('/rollalert split');
        imgui.Text('/rollalert sound');
        imgui.Text('/rollalert sound 1');
        imgui.Text('/rollalert testsound');
    end

    imgui.End();

    if open[1] == false then
        ApplyEditBuffers();
        SaveSettings(false);
        showSettingsGui = false;
    end
end

-- ============================================================================
-- Events
-- ============================================================================

ashita.events.register('load', 'rollalert_load', function()
    LoadSettings();
end);

ashita.events.register('unload', 'rollalert_unload', function()
    SaveSettings(false);
end);

ashita.events.register('command', 'rollalert_command', function(e)
    local raw = e.command or '';
    local args = raw:args();

    if #args == 0 then
        return;
    end

    local cmd = string.lower(args[1] or '');

    if cmd == '/rollalert' then
        e.blocked = true;
        HandleRollAlertCommand(args);
        return;
    end

    -- Roll start and Double-Up refresh are packet-driven. Command handling is
    -- only retained for player-issued cleanup abilities such as Fold.
    local lower = NormalizeCommand(raw);
    if string.find(lower, '/ja', 1, true) == nil and string.find(lower, '/jobability', 1, true) == nil then
        return;
    end

    if string.find(lower, 'fold', 1, true) ~= nil then
        ClearLastRoll('Fold used');
        return;
    end
end);


-- Supplemental text detection for removal, bust, and death messages.
-- Packet tracking handles roll results; text handling covers early removal cases
-- where the client reports a buff loss or player defeat.
ashita.events.register('text_in', 'rollalert_text_in', function(e)
    local message = e.message_modified or e.message or '';
    local lower = string.lower(message);

    -- Roll-specific removal if the roll name appears in the message.
    local rollName = FindRollNameInText(message);

    if rollName ~= nil then
        if string.find(lower, 'bust', 1, true) ~= nil then
            RemoveRollTimer(rollName, 'Bust detected');
            return;
        end

        if string.find(lower, 'wears off', 1, true) ~= nil
            or string.find(lower, 'effect wears off', 1, true) ~= nil
            or string.find(lower, 'loses the effect', 1, true) ~= nil
            or string.find(lower, 'no longer', 1, true) ~= nil then
            RemoveRollTimer(rollName, 'effect removed');
            return;
        end
    end

    -- Generic bust/removal text without a roll name: clear the most recent roll.
    if string.find(lower, 'bust', 1, true) ~= nil then
        ClearLastRoll('Bust detected');
        return;
    end

    -- Death usually removes buffs, so clear timers.
    if string.find(lower, 'defeated', 1, true) ~= nil
        or string.find(lower, 'knocked out', 1, true) ~= nil
        or string.find(lower, 'falls to the ground', 1, true) ~= nil then
        ClearTimers('death detected', false);
        return;
    end
end);

-- Packet tracking for roll results and zone changes.
ashita.events.register('packet_in', 'rollalert_packet_in', function(e)
    if e.id == 0x00B then
        ClearTimers('zone detected', true);
        return;
    end

    if e.id ~= 0x028 then
        return;
    end

    local party = AshitaCore:GetMemoryManager():GetParty();
    local actor = struct.unpack('I', e.data, 6);
    local playerId = party:GetMemberServerId(0);

    -- Only track rolls performed by the local player.
    if actor ~= playerId then
        return;
    end

    local category = ashita.bits.unpack_be(e.data_raw, 82, 4);

    -- Category 6 is the job ability action result payload used for COR rolls.
    if category ~= 6 then
        return;
    end

    local rollId = ashita.bits.unpack_be(e.data_raw, 86, 10);
    local rollNumber = ashita.bits.unpack_be(e.data_raw, 213, 17);
    local rollName = corsairRollIDs[rollId];

    if rollName == nil or rollNumber == nil then
        return;
    end

    if rollNumber > 11 then
        RemoveRollTimer(rollName, 'Bust detected');
        return;
    end

    StartRollTimer(rollName);
end);

ashita.events.register('d3d_present', 'rollalert_present', function()
    DrawGuiAlert();
    DrawSettingsGui();

    local now = os.clock();

    -- In normal mode, periodically verify tracked rolls still exist in your
    -- active buff list. In Split Rolling mode, skip this so overwritten group
    -- timers can continue running.
    if now - lastBuffCheck >= 3 then
        lastBuffCheck = now;
        ReconcileTimersWithActiveBuffs();
    end

    if now - lastCheck < 1 then
        return;
    end

    lastCheck = now;

    for rollName, data in pairs(activeRolls) do
        if data.expired == false then
            local remaining = data.expires - now;

            if remaining <= 0 then
                data.expired = true;

                if expiredAlertEnabled == true then
                    Alert(rollName .. ' expired.', true, expiredAlertSound);
                end

            elseif warningAlert3Enabled == true and remaining <= warningAlert3Seconds and data.warned30 == false then
                data.warned30 = true;
                local sound = sharedWarningSound;
                if useSharedWarningSound == false then
                    sound = warningAlert3Sound;
                end
                Alert(rollName .. ' has ' .. FormatTime(warningAlert3Seconds) .. ' remaining.', true, sound);

            elseif warningAlert2Enabled == true and remaining <= warningAlert2Seconds and data.warned60 == false then
                data.warned60 = true;
                local sound = sharedWarningSound;
                if useSharedWarningSound == false then
                    sound = warningAlert2Sound;
                end
                Alert(rollName .. ' has ' .. FormatTime(warningAlert2Seconds) .. ' remaining.', true, sound);

            elseif warningAlert1Enabled == true and remaining <= warningAlert1Seconds and data.warned120 == false then
                data.warned120 = true;
                local sound = sharedWarningSound;
                if useSharedWarningSound == false then
                    sound = warningAlert1Sound;
                end
                Alert(rollName .. ' has ' .. FormatTime(warningAlert1Seconds) .. ' remaining.', true, sound);
            end
        end
    end
end);
