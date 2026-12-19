# T.Flight HOTAS X setup: DCS A-10C II and Arma 3

Written 15 Dec 2026, before the stick arrives (due 26 Dec). Anything marked **CHECK** needs confirming with the stick plugged in.

## 1. What you're working with

The T.Flight HOTAS X has a stick, a detachable throttle, an 8-way hat on the stick and 12 buttons. Rudder comes from either the **stick twist** or the **rocker on the throttle**. The **Preference** button on the base switches between them. Leave the **PC/PS3 switch on PC**.

The real A-10C stick and throttle have far more switches than this, so the plan below uses **one button as a modifier (shift)** to double what the hat and buttons can do. DCS supports this natively.

Don't trust button numbers from a picture. In DCS or Arma, click a binding box and press the button, and the game shows its number. **CHECK** which physical button you like as the shift: usually a stick-base or throttle-base button you can reach without letting go.

## 2. Windows first

1. Plug it in before starting DCS or Arma. Windows installs it as a standard controller. Thrustmaster's driver is optional and adds a test panel.
2. In Windows "Set up USB game controllers", check that all axes move and the hat shows 8 directions.
3. Choose your rudder now: **twist** is quicker to learn, **rocker** stops you yawing when you pull hard on the stick. Most people flying A-10s pick the rocker.

## 3. DCS A-10C II

### 3.1 Axes (Options > Controls > A-10C II > Axis Commands)

| Axis | Bind to | Tune (Axis Tune) |
|---|---|---|
| Pitch | Stick Y | Small deadzone, slight curvature |
| Roll | Stick X | Small deadzone, slight curvature |
| Rudder | Twist or rocker (whichever you picked) | Some curvature, so taxiing isn't twitchy |
| Thrust (both engines) | Throttle lever | Invert if full forward shows idle |

**Clear duplicate axis bindings.** DCS often auto-binds new devices to extra axes, and a red-highlighted cell means a conflict. Clear every axis you didn't set yourself.

### 3.2 Buttons: the A-10C's HOTAS functions

The real A-10C's HOTAS controls, and where they go on the T.Flight:

| A-10C control | What it does | Unshifted | With shift |
|---|---|---|---|
| Gun trigger | Fires the GAU-8 | Trigger, first stage | (none) |
| Weapon release | Releases the selected store | Thumb button | (none) |
| **TMS** (Target Management Switch, 4-way) | Sets SPI, locks and tracks in the TGP | **Hat** up/down/left/right | (none) |
| **DMS** (Display Management Switch, 4-way) | Changes MFCD pages and sensor modes | (none) | **Hat** up/down/left/right |
| **China hat** fwd/aft | Sensor of interest (SOI) and mode functions | Spare stick button ×2 | (none) |
| **Coolie hat** (4-way) | Picks which display is SOI | Hat diagonals, or keyboard | Hat diagonals |
| **Boat switch** (3-pos) | TGP modes, fwd/center/aft | (none) | Two buttons |
| **Master mode** button | Cycles NAV/GUNS/CCIP/CCRP | Base button | (none) |
| **Speedbrake** open/close | | Throttle buttons | (none) |
| **Mic switch** | (radios in DCS) | Not needed: pilot voice runs on Discord | |
| Trim hat | Pitch and roll trim | (none) | Keyboard, or the remaining shifted buttons |
| **Slew** (TGP cursor) | Moves the TGP or HUD cursor | No mini-stick on this HOTAS: bind slew to the keyboard, or to shift + stick axes | |

**Slew is the main limitation.** The real throttle has a thumb slew stick, and the HOTAS X doesn't. Two common fixes:
1. Bind slew up/down/left/right to arrow keys or a numpad you can reach with your left hand.
2. (Advanced) In DCS, bind the TGP slew *axes* to the stick axes with the shift as a modifier. **CHECK** that this works on your DCS version; some versions don't allow axis bindings with a modifier.

### 3.3 Setting up the modifier in DCS

Options > Controls > A-10C II > Modifiers > Add. Pick the T.Flight as the device and press the button you want as shift. Then bind each "With shift" action by holding that button while you press the hat or button in the binding box.

### 3.4 Save it

Controls > Save profile. Copy `Saved Games\DCS\Config\Input\A-10C_2\joystick\` to the repo's private side or Drive so you don't lose the bindings when DCS reinstalls or your PC gets re-imaged.

## 4. Arma 3

### 4.1 Turn it on

Options > Controls > Controllers: make sure the T.Flight is **enabled**. Arma sometimes lists it disabled.

### 4.2 Helicopters

Turn on the **Advanced Flight Model** (Options > Game > Difficulty or the in-flight key), for realistic torque, settling and blade stall.

| Control | Bind to | Notes |
|---|---|---|
| Cyclic forward/back | Stick Y (analogue) | Bind each direction separately: Arma binds axis halves |
| Cyclic left/right | Stick X (analogue) | Same |
| Collective raise/lower | Throttle (analogue) | **Common gotcha:** bind "Collective raise (analogue)" to throttle forward and "Collective lower (analogue)" to throttle back. If the helicopter lifts with the throttle back, swap them |
| Pedals left/right | Twist or rocker (analogue) | |

### 4.3 Jets

| Control | Bind to |
|---|---|
| Pitch and bank | Stick Y/X (analogue) |
| Thrust | Throttle forward (analogue) |
| Rudder | Twist or rocker (analogue) |

Arma's jets fly much more simply than DCS. Most of the realism is in DCS; the HOTAS in Arma is mostly for helicopters.

### 4.4 Save it

Arma saves bindings per profile automatically. Back up `Documents\Arma 3 - Other Profiles\<name>\<name>.Arma3Profile`.

## 5. First flight checklist (26 Dec)

- [ ] Windows sees all axes and 8 hat directions
- [ ] Picked twist or rocker for rudder
- [ ] DCS: cleared duplicate axes; throttle direction correct
- [ ] DCS: modifier set; TMS on hat, DMS on shift + hat
- [ ] DCS: slew on keyboard (or tested shift + axes)
- [ ] DCS: flown the A-10C II instant action "Free flight" and "Weapons" training
- [ ] Arma: controller enabled; collective direction right; Advanced Flight Model on
- [ ] Bindings backed up
