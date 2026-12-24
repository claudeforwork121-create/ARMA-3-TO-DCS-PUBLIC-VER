-- ArmaBridge_ROVER.lua: DCS monitor setup for the ROVER feed (docs/design/rover.md).
-- Copy to  Saved Games\DCS\Config\MonitorSetup\  and pick "ArmaBridge_ROVER" in Options > System > Monitors.
--
-- The whole window stays the normal view. The MFDs that can show the pod (A-10C MFCDs) or the TADS
-- (AH-64D pilot MPDs) are also drawn as 512 x 512 squares along the bottom-left of the DCS window,
-- where rover/rover_feed.py grabs them (presets left-mfcd / right-mfcd, plt-lmpd / plt-rmpd).
-- In VR nobody looks at the desktop window, so the squares cost a little frame rate and nothing else.
-- Flat screen: they sit over the bottom-left of your view; move them off-screen with a wider
-- resolution if they're in the way, and give rover_feed.py --region to match.
--
-- VERIFY on the PC:
--   - exported viewports still draw on the desktop window while flying in VR
--   - the AH-64D viewport names (PLT_LMPD / PLT_RMPD) in Mods\aircraft\AH-64D\Cockpit\Scripts
--   - the frame-rate cost

_  = function(p) return p end
name = _('ArmaBridge_ROVER')
Description = 'Normal view, plus the pod / TADS MFDs at the bottom-left for the ROVER feed'

local S = 512
local function corner(i)
  return { x = i * S, y = screen.height - S, width = S, height = S }
end

Viewports = {
  Center = {
    x = 0, y = 0,
    width = screen.width, height = screen.height,
    viewDx = 0, viewDy = 0,
    aspect = screen.width / screen.height,
  },
}

-- A-10C / A-10C II
LEFT_MFCD  = corner(0)
RIGHT_MFCD = corner(1)
-- AH-64D pilot seat (names VERIFY)
PLT_LMPD = corner(0)
PLT_RMPD = corner(1)

UIMainView = Viewports.Center
GU_MAIN_VIEWPORT = Viewports.Center
