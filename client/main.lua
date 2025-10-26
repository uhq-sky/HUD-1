------------------------------------------------------------
-- eHUP HUD – Client (clean)
-- - Support ESX / QBCore / standalone
-- - Intégration pma-voice + radio + téléphone (gcphone)
-- - NUI HUD (santé/armure/faim/soif/ivresse + voix)
------------------------------------------------------------

-- ==================== ÉTAT GLOBAL ========================

local hudVisible       = true   -- visibilité du HUD
local radioActive      = false  -- pma-voice: radio active
local phoneActive      = false  -- gcphone: appel en cours

local frameworkName    = nil    -- "esx" | "qbcore" | "standalone"
local QBCore           = nil
local ESX              = nil

-- ================== DÉTECTION FRAMEWORK ==================

CreateThread(function()
  local fw = (config and config.framework and config.framework.name) or "standalone"

  if fw == "esx" then
    -- 1) Tentative via event legacy
    while ESX == nil do
      TriggerEvent("esx:getSharedObject", function(obj) ESX = obj end)

      -- 2) Fallback via exports (si configuré)
      if ESX == nil and config.framework.resourceNames and config.framework.resourceNames.esx then
        local res = config.framework.resourceNames.esx
        if exports[res] and exports[res].getSharedObject then
          ESX = exports[res]:getSharedObject()
        end
      end

      if ESX == nil then
        print("[hud] Waiting for ESX...")
        Wait(100)
      end
    end

    frameworkName = "esx"
    print("[hud] ESX framework initialized")

  elseif fw == "qbcore" then
    while QBCore == nil do
      if config.framework.resourceNames and config.framework.resourceNames.qbcore then
        local res = config.framework.resourceNames.qbcore
        if exports[res] and exports[res].GetCoreObject then
          QBCore = exports[res]:GetCoreObject()
        end
      end

      if QBCore == nil then
        print("[hud] Waiting for QBCore...")
        Wait(100)
      end
    end

    frameworkName = "qbcore"
    print("[hud] QBCore framework initialized")

  else
    frameworkName = "standalone"
    print("[hud] Running in standalone mode")
  end
end)

-- ================== VOICE / PTT / HUD ====================

local Voice = {
  mode          = 2,                          -- index de config.voice.modes
  modes         = (config.voice and config.voice.modes) or {},
  modePercents  = (config.voice and config.voice.ranges) or {},
  activeType    = "regular",                  -- "regular" | "radio" | "phone"
}

-- Helpers pour la voix
function GetCurrentVoiceMode()
  return Voice.mode
end

function GetVoiceRangeLabel()
  local label = Voice.modes[GetCurrentVoiceMode()]
  return label or "normal"
end

function GetVoiceRangePercent()
  local pct = Voice.modePercents[GetCurrentVoiceMode()]
  return pct or 66
end

-- Visibilité HUD (NUI)
local function ToggleVisible(visible)
  hudVisible = visible
  SendNUIMessage({ action = "toggleVisibility", visible = visible })
  return hudVisible
end
exports("ToggleVisible", ToggleVisible)
exports("SetHudVisible", ToggleVisible) -- alias

-- Ouvrir/fermer depuis autre ressource
RegisterNetEvent("eHUP:openMenu", function()
  ToggleVisible(false)
end)

RegisterNetEvent("eHUP:closeMenu", function()
  ToggleVisible(true)
end)

-- Init NUI (couleurs, animations, layout…)
CreateThread(function()
  Wait(500)
  SendNUIMessage({
    action = "initConfig",
    config = {
      position   = config.position,
      colors     = config.colors,
      animations = config.animations,
      circle     = config.circle,
      voiceTypes = config.voiceTypes
    }
  })
end)

-- Met à jour l’UI Voix (talking + range + type)
function UpdateVoiceHUD(isTalking, forceType)
  if forceType then
    Voice.activeType = forceType
  end

  SendNUIMessage({
    action   = "voiceUpdate",
    talking  = isTalking,
    range    = Voice.modes[Voice.mode],
    percent  = Voice.modePercents[Voice.mode],
    voiceType= Voice.activeType
  })
end

-- Changement de mode (pma-voice)
RegisterNetEvent("pma-voice:setTalkingMode", function(newMode)
  Voice.mode = newMode
  UpdateVoiceHUD(NetworkIsPlayerTalking(PlayerId()))
end)

-- Radio on/off (pma-voice)
RegisterNetEvent("pma-voice:radioActive", function(active)
  radioActive = active

  -- si on parle au moment du toggle, on reflète immédiatement
  if NetworkIsPlayerTalking(PlayerId()) then
    if active then
      UpdateVoiceHUD(true, "radio")
    else
      -- si téléphone actif on reste en "phone", sinon "regular"
      UpdateVoiceHUD(true, phoneActive and "phone" or "regular")
    end
  end
end)

-- Appels (gcphone)
RegisterNetEvent("gcphone:call_event", function(phase)
  if phase == "setupCall" or phase == "acceptCall" then
    phoneActive = true
  elseif phase == "endCall" then
    phoneActive = false
  end

  if NetworkIsPlayerTalking(PlayerId()) then
    local vType = phoneActive and "phone" or (radioActive and "radio" or "regular")
    UpdateVoiceHUD(true, vType)
  end
end)

-- Indicateur PTT (cercles dynamiques pendant la pression)
CreateThread(function()
  local pttDown = false

  local msgDown = {
    action   = "pttState",
    active   = true,
    range    = GetVoiceRangeLabel(),
    percent  = GetVoiceRangePercent(),
    voiceType= "regular",
  }
  local msgUp = { action = "pttState", active = false }

  while true do
    local ped = PlayerPedId()

    if hudVisible then
      local pressed = IsControlPressed(0, config.pttKey)

      if pressed and not pttDown then
        pttDown = true
        msgDown.voiceType = radioActive and "radio" or (phoneActive and "phone" or "regular")
        msgDown.range     = GetVoiceRangeLabel()
        msgDown.percent   = GetVoiceRangePercent()
        SendNUIMessage(msgDown)
      elseif (not pressed) and pttDown then
        pttDown = false
        SendNUIMessage(msgUp)
      end
    end

    -- (optionnel) Si un "panel" désactive les contrôles, implémente ici
    Wait(0)
  end
end)

-- Détection (parler / ne plus parler) -> UI voix
CreateThread(function()
  local wasTalking = false

  while true do
    Wait(250)
    if hudVisible then
      local talking = NetworkIsPlayerTalking(PlayerId())
      if talking ~= wasTalking then
        wasTalking = talking
        local vType = "regular"
        if radioActive then
          vType = "radio"
        elseif phoneActive then
          vType = "phone"
        end
        UpdateVoiceHUD(talking, vType)
      end
    end
  end
end)

-- ================== STATUT JOUEUR (ESX/QB) ================

-- Retourne faim, soif, ivresse (0-100)
function GetPlayerStatus()
  local hunger, thirst, drunk = 100, 100, 0

  if frameworkName == "esx" then
    -- Événements status ESX configurables (ex: esx_status:getStatus)
    local evt = ((config.framework or {}).events or {}).esx
    if evt and evt.status then
      TriggerEvent(evt.status, "hunger", function(status)
        hunger = (status.getPercent and status.getPercent()) or hunger
      end)
      TriggerEvent(evt.status, "thirst", function(status)
        thirst = (status.getPercent and status.getPercent()) or thirst
      end)
      TriggerEvent(evt.status, "drunk", function(status)
        drunk  = (status.getPercent and status.getPercent()) or drunk
      end)
    end

  elseif frameworkName == "qbcore" and QBCore then
    local pd = QBCore.Functions.GetPlayerData()
    if pd and pd.metadata then
      local ev = ((config.framework or {}).events or {}).qbcore
      local hk = ev and ev.hunger or "hunger"
      local tk = ev and ev.thirst or "thirst"
      local dk = ev and ev.drunk  or "drunk"

      hunger = pd.metadata[hk] or hunger
      thirst = pd.metadata[tk] or thirst
      drunk  = pd.metadata[dk] or drunk
    end
  end

  return hunger, thirst, drunk
end

-- Tick HUD: santé/armure/faim/soif/ivresse
CreateThread(function()
  local last = { health = 100, armor = 100, hunger = 100, thirst = 100, drunk = 0 }

  while true do
    if hudVisible then
      local ped    = PlayerPedId()
      local health = GetEntityHealth(ped) - 100
      local armor  = GetPedArmour(ped)
      local hunger, thirst, drunk = GetPlayerStatus()

      -- Envoi uniquement si variation significative de santé (1+)
      if math.abs((last.health or 100) - health) > 1
      or (last.armor  ~= armor)
      or (last.hunger ~= hunger)
      or (last.thirst ~= thirst)
      or (last.drunk  ~= drunk) then
        last = {
          health = health,
          armor  = armor,
          hunger = hunger,
          thirst = thirst,
          drunk  = drunk
        }
        SendNUIMessage({ action = "update", data = last })
      end
    end

    Wait(config.refreshInterval or 500)
  end
end)

-- Masque HUD quand le menu pause est ouvert
CreateThread(function()
  local lastPause = false
  while true do
    Wait(300)
    local paused = IsPauseMenuActive()
    if paused ~= lastPause then
      lastPause = paused
      ToggleVisible(not paused)
    end
  end
end)

-- ================== NUI CALLBACKS =========================

RegisterNUICallback("checkResourceName", function(_, cb)
  local current = GetCurrentResourceName()
  cb({ success = (current == "hud") })

  if current ~= "hud" then
    print("^1[ERROR]^7 This resource must be named ^3hud^7 to function properly. Current name: ^3" .. current .. "^7")
  end
end)
