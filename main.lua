local floor = math.floor
local class = IMP_LibSurfaceTools__class
local Quadtree = IMP_LibSurfaceTools__Quadtree
local SurfaceManager = IMP_LibSurfaceTools__SurfaceManager

-- ----------------------------------------------------------------------------

local addon = {
    name = 'LibSurfaceTools',

    -- FlexRects are grouped by the control they are anchored to. A context owns one update loop,
    -- so every FlexRect on the same control is updated together in the same frame.
    contexts = {},
    contextsByControl = {},  -- TODO: change how it stored?
}

local EVENT_NAMESPACE = addon.name


local function _atlasIndexToAtlasXY(atlasIndex, atlasSizeX, atlasSizeY)
    atlasIndex = atlasIndex - 1
    return atlasIndex % atlasSizeX + 1, floor(atlasIndex / atlasSizeX) + 1
end

-- local function _atlasXYToAtlasIndex(atlasX, atlasY, atlasSizeX, atlasSizeY)
--     return atlasSizeX * (atlasY - 1) + atlasX
-- end

-- local function _getTextureInsets(atlasX, atlasY, atlasSizeX, atlasSizeY)
--     if atlasY == nil then
--         atlasX, atlasY = _atlasIndexToAtlasXY(atlasX, atlasSizeX, atlasSizeY)
--     end

--     local atlasStepX, atlasStepY = 1 / atlasSizeX, 1 / atlasSizeY
--     local tiL, tiR = (atlasX - 1) * atlasStepX, atlasX * atlasStepX
--     local tiT, tiB = (atlasY - 1) * atlasStepY, atlasY * atlasStepY

--     return tiL, tiR, tiT, tiB
-- end

function GetTextureInsets(self, atlasIndex)  -- TODO: meta
    if atlasIndex == nil then
        return 0, 1, 0, 1
    else
        -- TODO: can store as precomputed values
        local atlasStepX, atlasStepY = 1 / self.atlasSizeX, 1 / self.atlasSizeY

        local atlasX, atlasY = _atlasIndexToAtlasXY(atlasIndex, self.atlasSizeX, self.atlasSizeY)

        local tiR = atlasX * atlasStepX
        local tiL = tiR - atlasStepX
        local tiB = atlasY * atlasStepY
        local tiT = tiB - atlasStepY

        return tiL, tiR, tiT, tiB
    end
end

-- ----------------------------------------------------------------------------
----[[
local RigidGrid = class()

function RigidGrid:__init(parent, name, cellW, cellH)
    self.cellW = cellW
    self.cellH = cellH

    name = name or ('$(parent)Grid' .. parent:GetNumChildren())

    local composite = CreateControl(name, parent, CT_TEXTURECOMPOSITE)
    assert(composite, 'TextureComposite was not created!')

    -- control:SetDimensions(sizeX * cellW, sizeY * cellH)
    composite:ClearAllSurfaces()
    composite:SetAnchor(TOPLEFT, parent)

    self.composite = composite

    return self
end

function RigidGrid:SetAnchor(...)
    self.composite:ClearAnchors()  -- only 1 anchor!
    self.composite:SetAnchor(...)
    return self
end

function RigidGrid:SetOffsets(offsetX, offsetY)
    self.composite:SetAnchorOffsets(offsetX, offsetY, 1)
    return self
end

function RigidGrid:SetTexture(fileName, atlasSizeX, atlasSizeY)
    atlasSizeX = atlasSizeX or 1
    atlasSizeY = atlasSizeY or 1

    self.composite:SetTexture(fileName)

    if atlasSizeX > 1 or atlasSizeY > 1 then
        self.atlas = true
        self.atlasSizeX = atlasSizeX
        self.atlasSizeY = atlasSizeY
    end

    return self
end

function RigidGrid:Add(gridX, gridY, offsetX, offsetY, w, h, atlasIndex)
    offsetX = offsetX or 0
    offsetY = offsetY or 0

    local tiL, tiR, tiT, tiB = self:GetTextureInsets(atlasIndex)

    gridX = gridX - 1
    gridY = gridY - 1

    local centerX = self.cellW * (gridX + 0.5) + offsetX
    local centerY = self.cellH * (gridY + 0.5) + offsetY

    local half_w, half_h = w/2, h/2
    local iL, iR = centerX - half_w, centerX + half_w
    local iT, iB = centerY - half_h, centerY + half_h

    local surfaceNumber = self.composite:AddSurface(tiL, tiR, tiT, tiB)
    self.composite:SetInsets(surfaceNumber, iL, iR, iT, iB)

    -- TODO: add to list
end

RigidGrid.GetTextureInsets = GetTextureInsets

function RigidGrid:Clear()
    self.composite:ClearAllSurfaces()
end

--]]

local function IsAncestorOf(ancestor, control)
    while control ~= nil do
        if control == ancestor then return true end
        control = control:GetParent()
    end

    return false
end

local STICKY_DISTANCE_UNITS = {
    MIN = 50,
    MAX = 75,
}

-- Same value as GamepadMap.FREE_MOTION_THRESHOLD_SQ
local STICKY_FREE_MOTION_THRESHOLD_SQ = 2

local stickyInputFrame = nil
local stickyInputMotionX, stickyInputMotionY = 0, 0
local stickyInputWantsToZoom = false

local function GetStickyPinInput()
    local frame = GetFrameTimeSeconds()
    if stickyInputFrame == frame then
        return stickyInputMotionX, stickyInputMotionY, stickyInputWantsToZoom
    end
    stickyInputFrame = frame

    -- TODO(eso-api-docs): remove when GAMEPAD_INCLUDE_DEADZONE is typed as boolean
    local GAMEPAD_INCLUDE_DEADZONE = true
    stickyInputMotionX = GetGamepadLeftStickX(GAMEPAD_INCLUDE_DEADZONE) or 0
    stickyInputMotionY = GetGamepadLeftStickY(GAMEPAD_INCLUDE_DEADZONE) or 0

    local zoomDelta = GetGamepadRightTriggerMagnitude() - GetGamepadLeftTriggerMagnitude()
    stickyInputWantsToZoom = zoomDelta ~= 0

    return stickyInputMotionX, stickyInputMotionY, stickyInputWantsToZoom
end

-- Vanilla sticky pin as chosen by the most recent BuildMouseOverPinLists call
local STICKY_PIN = ZO_WorldMap_GetStickyPin()
local function GetVanillaStickyPin()
    local vanillaPin = STICKY_PIN:GetStickyPin()
    if not vanillaPin or vanillaPin:IsHidden() then return end

    return vanillaPin
end

local PIN_MANAGER = ZO_WorldMap_GetPinManager()
local PAN_ZOOM = ZO_WorldMap_GetPanAndZoom()
local MOUSEOVER_SEARCH_RADIUS_PX = 32  -- matches the old 64 px query width (Quadtree:Query uses half = size * 0.5)

local MOUSEOVER_HOOK_INSTALLED = false
local function EnsureMouseOverHook()
    if MOUSEOVER_HOOK_INSTALLED then return end
    MOUSEOVER_HOOK_INSTALLED = true

    ZO_PostHook(PIN_MANAGER, 'BuildMouseOverPinLists', function(_, cursorX, cursorY)
        for i = 1, #addon.contexts do
            local context = addon.contexts[i]
            if context:_isWorldMapContext() then
                context:UpdateMouseOver(cursorX, cursorY, true)
            end
        end
    end)
end

----------------------------------------------------------------------------

local function GetTooltipCreator(pinTooltipInfo)
    if IsInGamepadPreferredMode() then
        return pinTooltipInfo.gamepadCreator or pinTooltipInfo.creator
    end
    return pinTooltipInfo.creator
end

local function IsConsoleInputMode()
    return IsConsoleUI() or IsInGamepadPreferredMode()
end

local function GetContextCursorPosition()
    if IsConsoleInputMode() and ZO_WorldMapScroll then
        return ZO_WorldMapScroll:GetCenter()
    end
    return GetUIMousePosition()
end

local tooltipIntegration = {
    hooksInstalled = false,
    ownedInformationTooltip = false,
    renderedThisUpdate = false,
    mapHiding = false,
}

local function IsTooltipFresh(tooltipControl)
    return tooltipControl
        and not tooltipControl:IsHidden()
        and not (tooltipControl.animation and tooltipControl.animation:IsPlaying())
        and tooltipControl.GetOwner and tooltipControl:GetOwner() ~= nil
end

-- Our information tooltip content is not owned by vanilla when no vanilla pin uses it,
-- so vanilla's HideAllTooltips() skips clearing it. Mirror vanilla's ClearTooltip fade.
local function ClearOwnedInformationTooltip()
    if not tooltipIntegration.ownedInformationTooltip then return end
    tooltipIntegration.ownedInformationTooltip = false

    if IsInGamepadPreferredMode() then return end

    local informationTooltip = ZO_WorldMap_GetTooltipForMode(ZO_MAP_TOOLTIP_MODE.INFORMATION)
    if informationTooltip then
        ClearTooltip(informationTooltip)
    end
end

-- Hover changes are reported through vanilla's dirty flag so the next vanilla mouseover pass
-- rebuilds vanilla pins and custom pins together.
local function MarkTooltipDirty()
    if tooltipIntegration.mapHiding then return end
    if not WORLD_MAP_MANAGER then return end

    if WORLD_MAP_MANAGER.MarkPinTooltipDirty then
        WORLD_MAP_MANAGER:MarkPinTooltipDirty()
    else
        WORLD_MAP_MANAGER.pinTooltipIsDirty = true
    end
end

----------------------------------------------------------------------------

local function _monotoneCounter()
    local i = 0
    return function()
        i = i + 1
        return i
    end
end

local SurfaceContext = class()
local _nextContextId = _monotoneCounter()

function SurfaceContext:__init(control)
    self.id = _nextContextId()
    self.control = control
    self.isWorldMapContext = IsAncestorOf(ZO_WorldMapContainer, self.control)
    self.flexRects = setmetatable({}, { __mode = 'k' })  -- TODO: do I really need weak table?
    self.shownCount = 0
    self.updateLoopStarted = false
    self.updateNamespace = EVENT_NAMESPACE..'SurfaceContext'..self.id

    self.W, self.H = control:GetDimensions()
    self.quadtree = Quadtree()

    self.hovered = {}  -- surface -> flexRect, shared across all FlexRects in the context
    self.nextHovered = {}
    self.tooltipDirty = false
    self.maxSurfaceHalfExtent = 0

    ZO_PostHookHandler(control, 'OnRectChanged', function()
        self:OnParentRectChanged()
    end)
end

function SurfaceContext:AddFlexRect(flexRect)
    self.flexRects[flexRect] = true
    EnsureMouseOverHook()
end

function SurfaceContext:SetFlexRectShown(flexRect, shown)
    local wasShown = flexRect._isShownInContext
    if wasShown == shown then return end

    flexRect._isShownInContext = shown
    if shown then
        self.shownCount = self.shownCount + 1
    elseif wasShown then
        self.shownCount = self.shownCount - 1
        self:ClearHoverForRect(flexRect, true)
    end

    if self.shownCount > 0 then
        self:_startUpdateLoop()
    else
        self:_stopUpdateLoop()
    end
end

function SurfaceContext:_startUpdateLoop()
    if self.updateLoopStarted then return end
    self.updateLoopStarted = true

    EVENT_MANAGER:RegisterForUpdate(self.updateNamespace, 0, function()
        self:_onUpdate()
    end)
end

function SurfaceContext:_stopUpdateLoop()
    if not self.updateLoopStarted then return end
    self.updateLoopStarted = false

    EVENT_MANAGER:UnregisterForUpdate(self.updateNamespace)
    self:ClearHover(false)
    -- Mirrors GamepadMap:StopMotion(), which clears the sticky pin
    self:ClearStickyPin()
end

function SurfaceContext:_onUpdate()
    local cursorX, cursorY = GetContextCursorPosition()
    local tooltipChanged = self:UpdateMouseOver(cursorX, cursorY, false)

    if self:_isWorldMapContext() then
        self:_updateStickyPin()

        -- Mirror vanilla pin controls' OnMouseEnter/OnMouseExit, which call
        -- UpdateMouseoverTooltips() immediately. Sticky winner selection stays on vanilla cadence.
        if tooltipChanged and not tooltipIntegration.mapHiding
            and ZO_WorldMap_IsWorldMapShowing() and WORLD_MAP_MANAGER then
            WORLD_MAP_MANAGER:UpdateMouseoverTooltips()
        end
    end
end

function SurfaceContext:RefreshParentSize()
    local W, H = self.control:GetDimensions()
    if W == self.W and H == self.H then return end
    self:SetParentSize(W, H)
end

function SurfaceContext:OnParentRectChanged()
    self:RefreshParentSize()
end

function SurfaceContext:SetParentSize(W, H)
    if W == self.W and H == self.H then return end
    self.W, self.H = W, H

    for flexRect in pairs(self.flexRects) do
        flexRect:OnParentSizeChanged(W, H)
    end
end

function SurfaceContext:AddSurfaceToQuadtree(surfaceData)
    self.quadtree:Insert(surfaceData[1], surfaceData[2], surfaceData)

    local halfWidth, halfHeight = surfaceData[5] / 1.75, surfaceData[6] / 1.75
    local halfExtent = zo_max(halfWidth, halfHeight)
    if halfExtent > self.maxSurfaceHalfExtent then
        self.maxSurfaceHalfExtent = halfExtent
    end
end

function SurfaceContext:RemoveSurfaceFromQuadtree(surfaceData)
    self.quadtree:RemoveAt(surfaceData[1], surfaceData[2], surfaceData)
end

function SurfaceContext:_getStickyThresholdPx()
    -- ZO_WorldMapStickyPin:UpdateThresholdDistance, driven by the normalized zoom
    local normalizedZoom = PAN_ZOOM:GetCurrentNormalizedZoom()
    return zo_lerp(STICKY_DISTANCE_UNITS.MIN, STICKY_DISTANCE_UNITS.MAX, normalizedZoom)
end

function SurfaceContext:UpdateMouseOver(cursorX, cursorY, applyStickyWinner)
    if self:_isWorldMapContext()
        and (tooltipIntegration.mapHiding or not ZO_WorldMap_IsWorldMapShowing()) then
        return
    end
    if self.shownCount == 0 then return end

    self:RefreshParentSize()

    local W, H = self.W, self.H
    if W <= 0 or H <= 0 then return end

    local stickyEligible = self:_isWorldMapContext()
        and IsInGamepadPreferredMode()
        and self:HasStickyPinsEnabled()

    local stickyThresholdSq
    local queryRadiusPx = zo_max(MOUSEOVER_SEARCH_RADIUS_PX, self.maxSurfaceHalfExtent)
    if stickyEligible then
        local stickyThresholdPx = self:_getStickyThresholdPx()
        stickyThresholdSq = stickyThresholdPx * stickyThresholdPx
        if stickyThresholdPx > queryRadiusPx then
            queryRadiusPx = stickyThresholdPx
        end
    end

    local parent = self.control
    local mr_x = cursorX - parent:GetLeft()
    local mr_y = cursorY - parent:GetTop()
    local querySize = 2 * queryRadiusPx / zo_min(W, H)
    local results = self.quadtree:Query(mr_x / W, mr_y / H, querySize)

    local nextHovered = self.nextHovered
    ZO_ClearTable(nextHovered)

    local nearestRect, nearestSurface, nearestDistanceSq

    for i = 1, #results do
        local surfaceData = results[i].data
        local flexRect = surfaceData.flexRect
        if flexRect._isShownInContext then
            local hoverable = flexRect._onMouseEnter or flexRect.pinTooltipInfo
            local stickyCandidate = stickyEligible and flexRect.stickyPinsEnabled
            if hoverable or stickyCandidate then
                local surface = surfaceData.surface
                if not flexRect.composite:IsSurfaceHidden(surface.surfaceIndex) then
                    local centerX = surfaceData[1] * W + surfaceData[3]
                    local centerY = surfaceData[2] * H + surfaceData[4]
                    local dx, dy = mr_x - centerX, mr_y - centerY

                    if hoverable then
                        local halfSurfaceWidth = surfaceData[5] / 1.75  -- arbitrary selected 1.75
                        local halfSurfaceHeight = surfaceData[6] / 1.75
                        if dx > -halfSurfaceWidth and dx < halfSurfaceWidth
                            and dy > -halfSurfaceHeight and dy < halfSurfaceHeight then
                            nextHovered[surface] = flexRect
                        end
                    end

                    if stickyCandidate then
                        local distanceSq = dx * dx + dy * dy
                        if distanceSq < stickyThresholdSq
                            and (not nearestDistanceSq or distanceSq < nearestDistanceSq) then
                            nearestRect, nearestSurface, nearestDistanceSq = flexRect, surface, distanceSq
                        end
                    end
                end
            end
        end
    end

    local previousHovered = self.hovered
    self.hovered = nextHovered
    self.nextHovered = previousHovered

    local tooltipChanged = false

    for surface, flexRect in pairs(previousHovered) do
        if not nextHovered[surface] then
            local surfaceData = flexRect.surfaces[surface]
            if surfaceData then
                if flexRect._onMouseExit then
                    flexRect._onMouseExit(surfaceData.tag, surface, flexRect)
                end
                flexRect:_updateSurface(surface)
            end
            if flexRect.pinTooltipInfo or flexRect._seenTooltipInfo then
                tooltipChanged = true
            end
        end
    end

    for surface, flexRect in pairs(nextHovered) do
        if not previousHovered[surface] then
            local surfaceData = flexRect.surfaces[surface]
            if surfaceData then
                if flexRect._onMouseEnter then
                    flexRect._onMouseEnter(surfaceData.tag, surface, flexRect)
                end
                flexRect:_updateSurface(surface)
            end
            if flexRect.pinTooltipInfo then
                tooltipChanged = true
            end
        end
    end

    -- Also catch pinTooltipInfo being assigned/replaced directly while hovered
    for surface, flexRect in pairs(nextHovered) do
        local currentInfo = flexRect.pinTooltipInfo
        local seenInfo = flexRect._seenTooltipInfo
        if seenInfo ~= currentInfo then
            flexRect._seenTooltipInfo = currentInfo
            if seenInfo or currentInfo then
                tooltipChanged = true
            end
        end
    end

    if self.tooltipDirty then
        self.tooltipDirty = false
        tooltipChanged = true
    end

    if tooltipChanged then
        MarkTooltipDirty()
    end

    if applyStickyWinner and self:_isWorldMapContext() then
        if stickyEligible then
            -- Vanilla only considers pins while its sticky pin is enabled, which requires the map
            -- to be idle. Mirroring that keeps us from stealing an in-flight vanilla pan.
            local stickyEnabled = PAN_ZOOM:ReachedTargetOffset()
                and not (WORLD_MAP_MANAGER and WORLD_MAP_MANAGER:IsAutoNavigating())
            if not stickyEnabled then
                nearestRect, nearestSurface, nearestDistanceSq = nil, nil, nil
            else
                -- Let the game keep a vanilla pin that is at least as close to the reticle
                local vanillaPin = GetVanillaStickyPin()
                if nearestRect and vanillaPin then
                    local vanillaDistanceSq = vanillaPin:DistanceToSq(cursorX, cursorY)
                    if vanillaDistanceSq <= nearestDistanceSq then
                        nearestRect, nearestSurface, nearestDistanceSq = nil, nil, nil
                    end
                end
            end
        end

        self.stickyWinnerRect = nearestRect
        self.stickyWinnerSurface = nearestSurface
        self.stickyWinnerDistanceSq = nearestDistanceSq
    end

    return tooltipChanged
end

function SurfaceContext:ClearHover(syncTooltips)
    local hadTooltip = false
    local hovered = self.hovered
    for surface, flexRect in pairs(hovered) do
        hovered[surface] = nil
        local surfaceData = flexRect.surfaces[surface]
        if flexRect._onMouseExit then
            flexRect._onMouseExit(surfaceData and surfaceData.tag, surface, flexRect)
        end
        if flexRect.pinTooltipInfo or flexRect._seenTooltipInfo then
            hadTooltip = true
        end
    end
    ZO_ClearTable(self.nextHovered)

    if syncTooltips and hadTooltip then
        MarkTooltipDirty()
    end
end

function SurfaceContext:ClearHoverForRect(flexRect, syncTooltips)
    local hadTooltip = false
    local hovered = self.hovered
    for surface, hoveredRect in pairs(hovered) do
        if hoveredRect == flexRect then
            hovered[surface] = nil
            local surfaceData = flexRect.surfaces[surface]
            if flexRect._onMouseExit then
                flexRect._onMouseExit(surfaceData and surfaceData.tag, surface, flexRect)
            end
            if flexRect.pinTooltipInfo or flexRect._seenTooltipInfo then
                hadTooltip = true
            end
        end
    end

    if syncTooltips and hadTooltip then
        MarkTooltipDirty()
    end
end

function SurfaceContext:RemoveSurfaceHover(flexRect, surface, syncTooltips)
    if self.hovered[surface] ~= flexRect then return end

    self.hovered[surface] = nil
    local surfaceData = flexRect.surfaces[surface]
    if flexRect._onMouseExit then
        flexRect._onMouseExit(surfaceData and surfaceData.tag, surface, flexRect)
    end

    if syncTooltips and (flexRect.pinTooltipInfo or flexRect._seenTooltipInfo) then
        MarkTooltipDirty()
    end
end

function SurfaceContext:HasHoveredSurface(flexRect)
    for _, hoveredRect in pairs(self.hovered) do
        if hoveredRect == flexRect then return true end
    end
    return false
end

function SurfaceContext:OnFlexRectTooltipChanged(flexRect)
    if self:HasHoveredSurface(flexRect) then
        self.tooltipDirty = true
    end
end

function SurfaceContext:AppendHoveredTooltipEntries(surfacesByMode)
    for surface, flexRect in pairs(self.hovered) do
        local info = flexRect.pinTooltipInfo
        if info and info.tooltip and info.creator then
            local surfaceData = flexRect.surfaces[surface]
            if surfaceData then
                local tag = surfaceData.tag
                local layout = true
                if info.hasTooltip then
                    layout = info.hasTooltip(tag)
                end
                if layout then
                    local entries = surfacesByMode[info.tooltip]
                    if not entries then
                        entries = {}
                        surfacesByMode[info.tooltip] = entries
                    end
                    entries[#entries + 1] = { flexRect = flexRect, info = info, tag = tag }
                end
            end
        end
    end
end

function SurfaceContext:AppendHoveredGamepadTooltipEntries(entries)
    for surface, flexRect in pairs(self.hovered) do
        local info = flexRect.pinTooltipInfo
        if info then
            local creator = GetTooltipCreator(info)
            if creator then
                local surfaceData = flexRect.surfaces[surface]
                if surfaceData then
                    local tag = surfaceData.tag
                    local layout = true
                    if info.hasTooltip then
                        layout = info.hasTooltip(tag)
                    end
                    if layout then
                        entries[#entries + 1] = { creator = creator, tag = tag }
                    end
                end
            end
        end
    end
end

-- TODO: leave for now, but in general, sticky pins can be used in all contexts
function SurfaceContext:_isWorldMapContext()
    return self.isWorldMapContext
end

function SurfaceContext:_hasUserMapMovement()
    local left, top = self.control:GetLeft(), self.control:GetTop()
    local moved = self.lastMapLeft ~= nil
        and (left ~= self.lastMapLeft or top ~= self.lastMapTop)
    self.lastMapLeft, self.lastMapTop = left, top

    return moved and PAN_ZOOM:ReachedTargetOffset()
end

-- Mirrors ZO_WorldMapStickyPin:ClearStickyPin
function SurfaceContext:ClearStickyPin()
    if self.stickyMovingRect and self.stickyWinnerRect then
        PAN_ZOOM:ClearTargetOffset()
    end

    self.stickyWinnerRect = nil
    self.stickyWinnerSurface = nil
    self.stickyWinnerDistanceSq = nil
    self.stickyMovingRect = nil
end

function SurfaceContext:InvalidateSticky(flexRect)
    if self.stickyWinnerRect == flexRect or self.stickyMovingRect == flexRect then
        self:ClearStickyPin()
    end
end

function SurfaceContext:InvalidateStickySurface(surface)
    if self.stickyWinnerSurface == surface then
        self:ClearStickyPin()
    end
end

-- Mirrors ZO_WorldMapStickyPin:MoveToStickyPin -> mover:PanToPin(pin, useCurrentZoom)
function SurfaceContext:_moveToStickySurface()
    local flexRect = self.stickyWinnerRect
    local surface = self.stickyWinnerSurface
    local surfaceData = flexRect and surface and flexRect.surfaces[surface]
    if not surfaceData then return end

    self.stickyMovingRect = flexRect

    local USE_CURRENT_ZOOM = true
    PAN_ZOOM:PanToNormalizedPosition(surfaceData[1], surfaceData[2], USE_CURRENT_ZOOM)
end

function SurfaceContext:HasStickyPinsEnabled()
    for flexRect in pairs(self.flexRects) do
        if flexRect._isShownInContext and flexRect.stickyPinsEnabled then
            return true
        end
    end
end

function SurfaceContext:_updateStickyPin()
    if not self:_isWorldMapContext() then return end
    if not IsInGamepadPreferredMode() then return end

    if tooltipIntegration.mapHiding then
        self:ClearStickyPin()
        return
    end

    if not self:HasStickyPinsEnabled() then
        self:ClearStickyPin()
        return
    end

    if not ZO_WorldMap_IsWorldMapShowing() or WORLD_MAP_MANAGER:IsPreventingMapNavigation() then
        self:ClearStickyPin()
        return
    end

    local motionX, motionY, wantsToZoom = GetStickyPinInput()
    -- Called every frame to keep the cached position current
    local userMovedMap = self:_hasUserMapMovement()

    if motionX ~= 0 or motionY ~= 0 or wantsToZoom or userMovedMap then
        self:ClearStickyPin()
        return
    end

    -- stickyPin:SetEnabled(reachedTarget and not isAutoNavigating)
    if not PAN_ZOOM:ReachedTargetOffset() or WORLD_MAP_MANAGER:IsAutoNavigating() then return end

    local motionMagnitudeSq = (motionX * motionX) + (motionY * motionY)
    if motionMagnitudeSq >= STICKY_FREE_MOTION_THRESHOLD_SQ then return end

    self:_moveToStickySurface()
end

local function GetContext(control)
    local context = addon.contextsByControl[control]
    if context then return context end

    context = SurfaceContext(control)
    addon.contextsByControl[control] = context
    addon.contexts[#addon.contexts + 1] = context

    return context
end

local function LayoutKeyboardTooltips()
    local surfacesByMode = {}
    for i = 1, #addon.contexts do
        addon.contexts[i]:AppendHoveredTooltipEntries(surfacesByMode)
    end

    if next(surfacesByMode) == nil then
        tooltipIntegration.ownedInformationTooltip = false
        return
    end

    local informationMode = ZO_MAP_TOOLTIP_MODE.INFORMATION
    local informationEntries = surfacesByMode[informationMode]
    local informationTooltip = ZO_WorldMap_GetTooltipForMode(informationMode)
    local infoWasFresh = IsTooltipFresh(informationTooltip)

    for mode, entries in pairs(surfacesByMode) do
        local tooltipControl = ZO_WorldMap_GetTooltipForMode(mode)
        if tooltipControl then
            if mode == informationMode then
                if not infoWasFresh then
                    InitializeTooltip(tooltipControl, entries[1].flexRect.composite)
                    tooltipIntegration.ownedInformationTooltip = true
                else
                    tooltipIntegration.ownedInformationTooltip = false
                end
            elseif not IsTooltipFresh(tooltipControl) then
                if mode == ZO_MAP_TOOLTIP_MODE.KEEP then
                    tooltipControl:SetHidden(false)
                    if tooltipControl.animation then tooltipControl.animation:Stop() end
                    tooltipControl:SetAlpha(1)
                else
                    InitializeTooltip(tooltipControl, entries[1].flexRect.composite)
                end
            end
        end
    end

    if informationEntries and informationTooltip then
        if infoWasFresh then
            informationTooltip:AddVerticalPadding(5)   -- separator between vanilla and ours
        end
        for i = 1, #informationEntries do
            local entry = informationEntries[i]
            entry.info.creator(entry.tag)
            informationTooltip:AddVerticalPadding(5)
        end
        informationTooltip:AddVerticalPadding(-5)
    else
        tooltipIntegration.ownedInformationTooltip = false
    end

    for mode, entries in pairs(surfacesByMode) do
        if mode ~= informationMode then
            for i = 1, #entries do
                local entry = entries[i]
                entry.info.creator(entry.tag)
            end
        end
    end

    tooltipIntegration.renderedThisUpdate = true
end

local function LayoutGamepadTooltips(resetScroll)
    local entries = {}
    for i = 1, #addon.contexts do
        addon.contexts[i]:AppendHoveredGamepadTooltipEntries(entries)
    end

    tooltipIntegration.ownedInformationTooltip = false

    -- While the map info panel is open vanilla suppresses the world map tooltip.
    -- Don't append lines that would otherwise show stale content once it closes.
    if #entries == 0 or ZO_WorldMap_IsWorldMapInfoShowing() or ZO_WorldMap_IsKeepInfoShowing() then
        return
    end

    -- If the tooltip is already visible vanilla has fired the show callback this frame.
    local SUPPRESS_CALLBACK = not not ZO_WorldMap_IsTooltipShowing()
    local tooltip = ZO_WorldMap_ShowGamepadTooltip(resetScroll, SUPPRESS_CALLBACK)
    if not tooltip then return end

    for i = 1, #entries do
        local entry = entries[i]
        entry.creator(entry.tag, tooltip)
    end

    tooltipIntegration.renderedThisUpdate = true
end

local function LayoutTooltips(resetScroll)
    tooltipIntegration.renderedThisUpdate = false
    if IsInGamepadPreferredMode() then
        LayoutGamepadTooltips(resetScroll)
    else
        LayoutKeyboardTooltips()
    end
end

local function AnchorWorldMapTooltips()
    local prevControl = nil
    local placeAbove = GuiMouse:GetTop() > (GuiRoot:GetHeight() / 2)
    local placeLeft  = GuiMouse:GetLeft() > (GuiRoot:GetWidth() / 2)
    for _, mode in ipairs(ZO_WORLD_MAP_TOOLTIP_ORDER) do
        local tooltipControl = ZO_WorldMap_GetTooltipForMode(mode)
        if tooltipControl and not tooltipControl:IsHidden() then
            tooltipControl:ClearAnchors()
            if prevControl then
                if placeLeft then
                    if placeAbove then
                        tooltipControl:SetAnchor(BOTTOMRIGHT, prevControl, TOPRIGHT, 0, -5)
                    else
                        tooltipControl:SetAnchor(TOPRIGHT, prevControl, BOTTOMRIGHT, 0, 5)
                    end
                else
                    if placeAbove then
                        tooltipControl:SetAnchor(BOTTOMLEFT, prevControl, TOPLEFT, 0, -5)
                    else
                        tooltipControl:SetAnchor(TOPLEFT, prevControl, BOTTOMLEFT, 0, 5)
                    end
                end
            else
                if placeLeft then
                    tooltipControl:SetAnchor(RIGHT, GuiMouse, LEFT, -32, 0)
                else
                    tooltipControl:SetAnchor(LEFT, GuiMouse, RIGHT, 32, 0)
                end
            end
            prevControl = tooltipControl
        end
    end
end

local function ClearAllContextHover(syncTooltips)
    for i = 1, #addon.contexts do
        addon.contexts[i]:ClearHover(syncTooltips)
    end
end

local function RefreshTooltipsAfterMapChange()
    ClearAllContextHover(false)
    if ZO_WorldMap_IsWorldMapShowing() then
        MarkTooltipDirty()
    else
        ClearOwnedInformationTooltip()
    end
end

local function EnsureTooltipHooks()
    if tooltipIntegration.hooksInstalled then return end
    tooltipIntegration.hooksInstalled = true

    ZO_PostHook(WORLD_MAP_MANAGER, 'UpdatePinTooltips', function(_, resetScroll)
        LayoutTooltips(resetScroll)
    end)

    ZO_PostHook(WORLD_MAP_MANAGER, 'UpdateMouseoverTooltips', function()
        if tooltipIntegration.renderedThisUpdate and not IsInGamepadPreferredMode() then
            AnchorWorldMapTooltips()
        end
        tooltipIntegration.renderedThisUpdate = false
    end)

    ZO_PostHook(_G, 'ZO_WorldMap_HideAllTooltips', function()
        ClearOwnedInformationTooltip()
    end)

    ZO_PostHook(_G, 'ZO_WorldMap_HideAllTooltipsLater', function()
        if IsInGamepadPreferredMode() then
            -- Hiding is deferred on gamepad and the tooltip is cleared and rebuilt
            -- by vanilla on the next update, so only release our ownership marker.
            tooltipIntegration.ownedInformationTooltip = false
            return
        end
        ClearOwnedInformationTooltip()
    end)

    if WORLD_MAP_MANAGER.RegisterCallback then
        WORLD_MAP_MANAGER:RegisterCallback("Hiding", function()
            -- Vanilla has already called HideAllTooltips() and ResetMouseOverPins() here.
            -- Just release our state and clear content vanilla doesn't own.
            tooltipIntegration.mapHiding = true
            ClearAllContextHover(false)
            ClearOwnedInformationTooltip()
            tooltipIntegration.renderedThisUpdate = false
        end)

        WORLD_MAP_MANAGER:RegisterCallback("Showing", function()
            tooltipIntegration.mapHiding = false
            ClearAllContextHover(false)
        end)
    end

    CALLBACK_MANAGER:RegisterCallback("OnWorldMapChanged", function()
        RefreshTooltipsAfterMapChange()
    end)
end

-- ----------------------------------------------------------------------------

local _nextFlexRectId = _monotoneCounter()

local FlexRect = class()

function FlexRect:__init(parent, name, onMouseEnter, onMouseExit)
    -- parent = parent or addon.control
    name = name or ('$(parent)FlexRect'.._nextFlexRectId())
    local EN = EVENT_NAMESPACE..name
    self._eventNamespace = EN

    local control = CreateControl(name, parent, CT_TEXTURECOMPOSITE)
    assert(control, 'TextureComposite was not created!')

    control:ClearAllSurfaces()
    control:SetPixelRoundingEnabled(false)
    control:SetAnchor(TOPLEFT, parent)
    -- control:SetAnchorFill(parent)

    self.composite = control
    self.parent = parent

    self.surfaceManager = SurfaceManager(control)
    -- self.surfaces = setmetatable({}, {__mode='k'})
    self.surfaces = {}

    self._onMouseEnter = onMouseEnter
    self._onMouseExit = onMouseExit
    self._seenTooltipInfo = nil
    self.pinTooltipInfo = nil
    self._dirtyPlacement = false

    -- FlexRects sharing a parent share its context and update loop
    self.context = GetContext(parent)
    self.W, self.H = self.context.W, self.context.H
    self.context:AddFlexRect(self)

    local function setShown(shown)
        if shown then
            self.context:RefreshParentSize()
            if self.W ~= self.context.W or self.H ~= self.context.H then
                self.W, self.H = self.context.W, self.context.H
                self._dirtyPlacement = true
            end
            if self._dirtyPlacement then
                self._dirtyPlacement = false
                self:_placeAllSurfaces()
            end
        end

        self.context:SetFlexRectShown(self, shown)

        if not shown then
            self:_invalidateStickySurfaces()
        end
    end

    setShown(not self.composite:IsHidden())

    control:SetHandler('OnEffectivelyShown', function() setShown(true) end)
    control:SetHandler('OnEffectivelyHidden', function() setShown(false) end)

    local isConsole = nil
    local function switchInputMethod(toConsole)
        -- df('toConsole: %s, isConsole: %s', tostring(toConsole), tostring(isConsole))
        if toConsole == isConsole then return end
        isConsole = toConsole
        self._isConsoleInput = toConsole

        if toConsole then
            self:_switchToConsoleInput()
        else
            self:_switchToMouseInput()
        end
    end

    switchInputMethod(IsConsoleUI() or IsInGamepadPreferredMode())

    -- TODO(eso-api-docs): remove the integer cast when EVENT_GAMEPAD_PREFERRED_MODE_CHANGED is typed as integer
    EVENT_MANAGER:RegisterForEvent(EN, EVENT_GAMEPAD_PREFERRED_MODE_CHANGED --[[@as integer]], function(_, inGamepadPreferredMode)
        switchInputMethod(IsConsoleUI() or inGamepadPreferredMode)
    end)

    self.animations = {}
    self.stickyPinsEnabled = false

    return self
end

function FlexRect:SetOnMouseEnter(cb)
    self._onMouseEnter = cb
end

function FlexRect:SetOnMouseExit(cb)
    self._onMouseExit = cb
end

function FlexRect:_switchToMouseInput()
    self:_clearInputMethod()
    self.composite:SetMouseEnabled(true)

    --[[
    control:SetHandler('OnMouseEnter', self._registerMouseOverUpdateLoop)
    control:SetHandler('OnMouseExit', self._unregisterMouseOverUpdateLoop)

    -- if surface hidden, need to update all previously mouse over pins, TODO: make it effectively
    control:SetHandler('OnEffectivelyHidden', function()
        self:_clearMouseOver()
    end)
    --]]
end

function FlexRect:_switchToConsoleInput()
    self:_clearInputMethod()
    self.composite:SetMouseEnabled(false)

    --[[
    control:SetHandler('OnEffectivelyShown', self._registerMouseOverUpdateLoop)
    control:SetHandler('OnEffectivelyHidden', function()
        self._unregisterMouseOverUpdateLoop()
        self:_clearMouseOver()
    end)
    --]]
end

function FlexRect:_clearInputMethod()
    if self.context then
        self.context:ClearHoverForRect(self, true)
    end
    self:_invalidateStickySurfaces()
end

--[[
function FlexRect:_hookMapContainer()
    local control = self.composite

    ZO_PostHook(_G, 'ZO_WorldMap_MouseEnter', function(_, ...) control:GetHandler('OnMouseEnter')(control) end)
	ZO_PostHook(_G, 'ZO_WorldMap_MouseExit', function(_, ...) control:GetHandler('OnMouseExit')(control) end)
end
--]]

function FlexRect:_clearMouseOver()
    if self.context then
        self.context:ClearHoverForRect(self, true)
    end
end

function FlexRect:SetAnchor(...)
    self.composite:SetAnchor(...)
    return self
end

function FlexRect:SetTexture(fileName, atlasSizeX, atlasSizeY)
    atlasSizeX = atlasSizeX or 1
    atlasSizeY = atlasSizeY or 1

    self.composite:SetTexture(fileName)

    if atlasSizeX > 1 or atlasSizeY > 1 then
        self.atlas = true
        self.atlasSizeX = atlasSizeX
        self.atlasSizeY = atlasSizeY
    else
        self.atlas = nil
        self.atlasSizeX = nil
        self.atlasSizeY = nil
    end

    return self
end

function FlexRect:SetStickyPinsEnabled(enabled)
    self.stickyPinsEnabled = not not enabled

    if not self.stickyPinsEnabled then
        self:_invalidateStickySurfaces()
    end

    return self
end

function FlexRect:SetColor(surfaceIndex, r, g, b, a)
    self.composite:SetColor(surfaceIndex, r, g, b, a)
    return self
end

function FlexRect:SetAlpha(surfaceIndex, alpha)
    self.composite:SetSurfaceAlpha(surfaceIndex, alpha)
    return self
end

function FlexRect:Add(n_x, n_y, offsetX, offsetY, w, h, atlasIndex, tag, zoom)
    local iL, iR, iT, iB
    if self.atlas then
        iL, iR, iT, iB = self:GetTextureInsets(atlasIndex)
    else
        iL, iR, iT, iB = 0, 1, 0, 1
    end

    if zoom and zoom ~= 1 then
        local dX, dY = iR - iL, iB - iT
        dX = dX / zoom / 2
        dY = dY / zoom / 2

        iL, iR, iT, iB = iL + dX, iR - dX, iT + dY, iB - dY
    end

    local surface = self.surfaceManager:AddSurface(iL, iR, iT, iB)

    offsetX = offsetX or 0
    offsetY = offsetY or 0

    self:_place(surface, n_x, n_y, offsetX, offsetY, w, h)

    -- not very safe, but it should work OK until someone used it inproperly
    local surfaceData = {
        n_x, n_y, offsetX, offsetY, w, h, atlasIndex, 1,
        tag = tag,
        surface = surface,
        flexRect = self,
    }  -- added current scale
    self.surfaces[surface] = surfaceData

    -- TODO: quadtree stores the base normalized position (n_x, n_y) and ignores offsetX/offsetY.
    -- Non-zero pixel offsets can fall outside the broad-phase query; insert the actual center
    -- or include the offset in the query radius if offsets are kept.
    self.context:AddSurfaceToQuadtree(surfaceData)

    return surface
end

FlexRect.GetTextureInsets = GetTextureInsets

function FlexRect:_place(surface, n_x, n_y, offsetX, offsetY, w, h, scale)
    offsetX = offsetX or 0
    offsetY = offsetY or 0

    scale = scale or 1
    w, h = w * scale, h * scale

    local W, H = self.W, self.H

    local centerX = W * n_x + offsetX
    local centerY = H * n_y + offsetY

    local half_w, half_h = w/2, h/2
    local iL, iR = centerX - half_w, centerX + half_w
    local iT, iB = centerY - half_h, centerY + half_h
    -- local iL, iR = centerX - half_w, centerX + half_w - W
    -- local iT, iB = centerY - half_h, centerY + half_h - H

    surface:SetInsets(iL, iR, iT, iB)
end

function FlexRect:_placeAllSurfaces()
    for surface, s in pairs(self.surfaces) do
        self:_place(surface, s[1], s[2], s[3], s[4], s[5], s[6], s[8])
    end
end

function FlexRect:OnParentSizeChanged(W, H)
    self.W, self.H = W, H

    if self._isShownInContext then
        self._dirtyPlacement = false
        self:_placeAllSurfaces()
    else
        self._dirtyPlacement = true
    end
end

function FlexRect:_updateSurface(surface)
    local s = self.surfaces[surface]
    self:_place(surface, s[1], s[2], s[3], s[4], s[5], s[6], s[8])
end

function FlexRect:RemoveSurface(surface)
    self:_invalidateStickySurface(surface)

    local surfaceData = self.surfaces[surface]
    if surfaceData and self.context then
        self.context:RemoveSurfaceHover(self, surface, true)
        self.context:RemoveSurfaceFromQuadtree(surfaceData)
    end

    self.surfaces[surface] = nil
    self.animations[surface] = nil
    surface:RemoveSurface()
end

function FlexRect:AnimateScale(surface, startScale, endScale, duration)
    self.animations[surface] = {startScale, endScale, duration/1000, GetGameTimeSeconds()}
    self:_startAnimations()
end

function FlexRect:_startAnimations()
    if self._animationInProgress then return end
    self._animationInProgress = true

    EVENT_MANAGER:RegisterForUpdate(self._eventNamespace..'Animations', 0, function()
        self:_doAnimationStep()
    end)
end

function FlexRect:_stopAnimations()
    EVENT_MANAGER:UnregisterForUpdate(self._eventNamespace..'Animations')
    self._animationInProgress = false
end

function FlexRect:_doAnimationStep()
    for surface, animationParams in pairs(self.animations) do
        local duration = animationParams[3]

        local start = animationParams[4]
        local now = GetGameTimeSeconds()
        local progress = (now - start) / duration

        if progress >= 1 then  -- TODO: something better, reuse, etc.
            progress = 1
            self.animations[surface] = nil
        end

        -- df('progress %.6f', progress)

        -- local scale = zo_deltaNormalizedLerp(animationParams[1], animationParams[2], progress)
        local scale = zo_lerp(animationParams[1], animationParams[2], progress)

        local s = self.surfaces[surface]
        s[8] = scale

        self:_place(surface, s[1], s[2], s[3], s[4], s[5], s[6], s[8])
    end

    if not next(self.animations) then
        self:_stopAnimations()
    end
end

function FlexRect:RemoveSurfacesOfKind(atlasIndex)
    -- TODO: kinda slow, make bulk delete

    if not self.atlas then return end

    local surfaces = self.surfaces
    for surface, surfaceData in pairs(surfaces) do
        if surfaceData[7] == atlasIndex then
            self:RemoveSurface(surface)
        end
    end
end

function FlexRect:Clear()
    if self.context then
        self.context:ClearHoverForRect(self, true)
        for _, surfaceData in pairs(self.surfaces) do
            self.context:RemoveSurfaceFromQuadtree(surfaceData)
        end
    end
    self:_invalidateStickySurfaces()

    ZO_ClearTable(self.surfaces)
    ZO_ClearTable(self.animations)
    self.surfaceManager:ClearAllSurfaces()
end

function FlexRect:_invalidateStickySurface(surface)
    if self.context then
        self.context:InvalidateStickySurface(surface)
    end
end

function FlexRect:_invalidateStickySurfaces()
    if self.context then
        self.context:InvalidateSticky(self)
    end
end

function FlexRect:AddTooltip(pinTooltipInfo)
    local previousInfo = self.pinTooltipInfo
    self.pinTooltipInfo = pinTooltipInfo

    EnsureTooltipHooks()

    if self.context and previousInfo ~= pinTooltipInfo then
        self.context:OnFlexRectTooltipChanged(self)
    end

    return self
end

function FlexRect:RemoveTooltip()
    local previousInfo = self.pinTooltipInfo
    self.pinTooltipInfo = nil

    if self.context and previousInfo ~= nil then
        self.context:OnFlexRectTooltipChanged(self)
    end

    return self
end

addon.Tools = {
    FlexRect = FlexRect,
    RigidGrid = RigidGrid,
}

-- ----------------------------------------------------------------------------

function addon:Initialize()
    self.control = LibSurfaceTools_TLC
end

-- ----------------------------------------------------------------------------

local function OnAddonLoaded(_, addonName)
    if addonName ~= addon.name then return end
    -- TODO(eso-api-docs): remove the integer casts when EVENT_ADD_ON_LOADED is typed as integer
    EVENT_MANAGER:UnregisterForEvent(EVENT_NAMESPACE, EVENT_ADD_ON_LOADED --[[@as integer]])

    addon:Initialize()
end


EVENT_MANAGER:RegisterForEvent(EVENT_NAMESPACE, EVENT_ADD_ON_LOADED --[[@as integer]], OnAddonLoaded)

LibSurfaceTools = addon

IMP_LibSurfaceTools__Quadtree = nil
---@diagnostic disable-next-line: assign-type-mismatch
IMP_LibSurfaceTools__class = nil
IMP_LibSurfaceTools__SurfaceManager = nil
