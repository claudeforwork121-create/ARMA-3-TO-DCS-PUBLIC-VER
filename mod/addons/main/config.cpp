#include "script_version.hpp"

class CfgPatches {
    class lh_main {
        name = "Operation Long Haul";
        author = "Charles Lorimer";
        units[] = {};
        weapons[] = {"LH_TacMirror", "LH_PoleCam", "LH_ThermalCam"};
        requiredVersion = 2.18;
        requiredAddons[] = {"cba_main"};
        version = MAJOR.MINOR;
    };
};

class CfgFunctions {
    class LH {
        tag = "LH";
        class main {
            file = "\lh\main\functions";
            class preInit { preInit = 1; };
            class postInit { postInit = 1; };
        };
    };
};

// door recon gear (campaign/camp_doorgear.sqf). Inventory items; the view is scripted.
class CfgWeapons {
    class ItemCore;
    class InventoryItem_Base_F;
    class LH_TacMirror: ItemCore {
        scope = 2;
        author = "Charles Lorimer";
        displayName = "Tactical mirror (pole)";
        descriptionShort = "Telescoping inspection mirror. Look under a door or round a corner. Narrow view; the mirror can be seen.";
        picture = "\A3\ui_f\data\gui\Rsc\RscDisplayArsenal\itemacc_ca.paa";
        model = "\A3\Weapons_F\Ammo\mag_univ.p3d";
        class ItemInfo: InventoryItem_Base_F { mass = 8; };
    };
    class LH_PoleCam: LH_TacMirror {
        displayName = "Pole / under-door camera";
        descriptionShort = "Camera head on a telescoping pole with a wrist screen. Wide view, hard to notice.";
        class ItemInfo: InventoryItem_Base_F { mass = 15; };
    };
    class LH_ThermalCam: LH_TacMirror {
        displayName = "Pole camera, thermal head";
        descriptionShort = "Thermal camera head for the pole camera. Sees people in the dark (white hot).";
        class ItemInfo: InventoryItem_Base_F { mass = 18; };
    };
};

// ROVER screen (arma/bridge/bridge_rover.sqf, docs/design/rover.md): an embedded web page that shows
// the DCS pilot's pod picture. The page loads no network content; frames arrive from the game.
// VERIFY: CT_WEBBROWSER (type 106) on the stable branch, and the allowedHTMLLoadURIs entry format.
class LH_RoverBrowser {
    idc = -1;
    type = 106;
    style = 0;
    x = 0; y = 0; w = 0.4; h = 0.5;
    url = "file://lh/main/rover/rover.html";
};
class CfgCommands {
    allowedHTMLLoadURIs[] += {"file://lh/main/rover/*"};
};
