#include "script_version.hpp"

class CfgPatches {
    class lh_main {
        name = "Operation Long Haul";
        author = "Charles Lorimer";
        units[] = {};
        weapons[] = {};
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
