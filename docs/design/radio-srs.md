# Radios on SRS and ride-along helicopters: design

Version 0.1, 23 Dec 2026. Status: decided, nothing built. Nothing has run in Arma or DCS.

Both decisions follow from watching another group's public DCS–Arma sync videos (Rabbiture / Heavy Lift Gaming, Showcase #2, Dec 2026), which show both working.

**Decisions (Charles, 23 Dec 2026):**
1. **Radios talk to DCS SRS directly.** Arma players, the DCS pilot, the AI CAS pilot and anyone at a desk all share one set of SRS frequencies. No bridge into ACRE2. This replaces the 12 Dec decision to use Discord for the pilot's voice.
2. **Ride-along helicopters.** A helicopter flown in DCS appears in Arma as a real vehicle that Arma players can board, ride in and get out of. Charles may buy or install a Little Bird–class helicopter for DCS for this.

Items marked **VERIFY** get a Phase 0 test before anything depends on them.

---

## Part A. Radios on SRS

### A1. What SRS gives us

SRS (Simple Radio Standalone, `ciribob/DCS-SimpleRadioStandalone`, GPLv3) has a written wire protocol, `PROTOCOL.md` in its repo (read 23 Dec 2026, commit `db2a8b1`, 14 Dec 2026). The parts we need:

- **One server, one port** (default 5002): **TCP for control, UDP for voice.**
- **Control:** JSON, one object per line. A client sends `SYNC` with its identity, 11 radio slots (slot 0 is intercom), position and coalition. Changes go out as `RADIO_UPDATE`.
- **Joining without DCS:** "External AWACS Mode" (EAM). A client sends a coalition password and gets blue or red. This is how LotATC, ground controllers and the official external-audio tool join. The server must have EAM turned on, with passwords set.
- **Gateway mode:** one connection can announce other clients ("gateway clients") with their own radios and positions. Gateway clients get no voice of their own. A client marked `Gateway = true` receives all forwarded voice.
- **Voice:**
  - each datagram is one raw **Opus** frame (16 kHz mono in, 40 ms frames, 48 kHz playback);
  - then 10-byte frequency segments (Hz as a double, modulation, encryption key);
  - then unit id, packet number, hop count, and two 22-character GUIDs;
  - send no faster than real time.
- **Routing:**
  - The server forwards a voice packet to every client with a radio within 500 Hz on the same modulation (AM/FM).
  - **The server does the routing, not us.**
  - Each SRS client applies distance and line-of-sight loss itself, from the positions everyone reports.
- **No security:** no encryption, and the EAM password goes in clear text. We keep to LAN or a VPN (Tailscale/ZeroTier), as for the bridge already (bridge.md §12).

The DCS pilot needs nothing new: just DCS and the normal SRS client he would use anyway.

**License:** SRS is GPLv3. The public repo is GPLv3 too, so it could reuse SRS code. **We write our client from `PROTOCOL.md` and don't copy SRS code.** That keeps the private repo free of license questions.

### A2. Shape

```
DCS host                                   Each Arma player's PC
┌───────────────────────┐                  ┌──────────────────────────────────────┐
│ SRS server :5002      │◄── TCP + UDP ───►│ Arma radio app (ours, outside Arma)  │
│  (routing, EAM on)    │                  │  - an SRS client in EAM, blue        │
│ DCS pilot's SRS client│                  │  - mic, push-to-talk, Opus, effects  │
└───────────▲───────────┘                  │  - radios, position <- Arma server   │
            │                              └──────────────▲───────────────────────┘
            │ TCP + UDP                                   │ radio state, position, PTT
┌───────────┴──────────────────────────┐   ┌──────────────┴──────────────────────┐
│ Voice service (voice/, AI pilot)     │   │ Arma server: bridge DLL + SQF       │
│  - an SRS client: hears the JTAC on  │   │  - in-game radio UI (mission dialog)│
│    the CAS net, talks back with Piper│   │  - each player's radios, position,  │
└──────────────────────────────────────┘   │    vehicle intercom                 │
                                           └─────────────────────────────────────┘
```

**Why an outside app and not a radio inside Arma:**
- Arma can't capture a microphone or play Opus. ACRE2 and TFAR do that through TeamSpeak.
- The rival setup works the same way: "just like ACRE and TFAR without being loaded into Arma", and it "works out of game".
- The app is not an Arma mod, so Arma players still install **no client mod for radios**.

**How the app learns its player's radios:**
- The in-game radio screen is a **mission dialog**, which mission files can carry without a mod. The server keeps each player's state.
- The bridge DLL already runs on the server. It gets a small TCP channel to each player's radio app, which sends one line per change:
  - the radio slots: frequency, modulation, volume, ear;
  - position (lat/lon/alt, already transformed by the DLL);
  - which vehicle the player is in, for intercom;
  - whether the player is alive and conscious (ACE unconscious = can't talk).
- **Pairing:**
  1. The app shows a 4-digit code.
  2. The player types it into the in-game radio screen.
  3. The server links that Arma player to that app.

  Players don't type Steam IDs.

### A3. Build steps (smallest first)

| Step | What | Done when |
|---|---|---|
| R0 | **No code.** Arma players run the stock SRS client in EAM mode (blue), tuned by hand to the CAS net (e.g. 40.400 FM) | The DCS pilot and the JTAC talk on 40.400 FM during a bridge test. This works on the first night and gives a fallback forever |
| R1 | **Written 23 Dec:** `core/src/srs.rs` + `core/examples/srs_probe.rs` (was `srs_proto`): control messages, the voice datagram, ping/liveness, with tests against the hex example in PROTOCOL.md §5.6 | Round-trip tests pass; it connects to a real SRS server and appears in its client list |
| R2 | **Written 23 Dec:** `voice/srs.py` + `voice/opus.py` (libopus via ctypes), `service.py --srs host --srs-freq MHz`. Tested on a fake SRS server and against the Rust client. Voice service joins SRS: Piper output → Opus → CAS-net datagrams; voice in on the CAS net → Whisper. **This removes the need for a separate AI-pilot PTT key** | The AI pilot answers a check-in heard over SRS, and the DCS pilot hears the AI on his radio |
| R3 | **Written 23 Dec:** `voice/radio_app.py` (Python, reuses `voice/srs.py` and `opus.py`; mixer with a 2-frame jitter buffer; tested on a fake server, no sound card). Arma radio app v1: one radio, push-to-talk, frequency set in the app | Two Arma players and the DCS pilot share a net |
| R4 | In-game radio UI (mission dialog) + server state + pairing; the app follows the game | Changing the PRC-152 channel in Arma retunes the app within 0.5 s |
| R5 | Positions from Arma, so SRS distance and line-of-sight loss work; vehicle intercom; dead or unconscious = can't send | A player behind a hill hears a far station fade; crew in the same vehicle talk on intercom |
| R6 | Direct (proximity) speech: Arma's own direct VON channel, or proximity in the app (**decide after R5**) | Squad talks face to face with no radio |
| R7 | Drop ACRE2 from the presets, setup docs and self-test | The whole group plays a night on SRS radios only |

**ACRE2 stays installed until R7 is done.** Until then it's the fallback for ground nets.

### A4. Radios to model first

PRC-152 (handheld, VHF/UHF), PRC-117F (manpack, SATCOM later), PRC-148. These cover the JTAC, squad and CAS nets that the training docs use. They map to SRS slots with `Model` and `Name` strings, at most 32 characters.

### A5. Things that change elsewhere

- `bridge.md` §1: "pilot voice: Discord" is replaced. The pilot uses SRS.
- `ai-cas-pilot.md` §3.1: Piper output goes to SRS, not ACRE2. The AI hears the JTAC over SRS. Phase 0 Test 14 ("Piper through ACRE2") is replaced by step R2.
- **Babel/languages:** settled in A6. Spoken languages move into the radio app.
- `docs/setup/acre2-jtac.md`, the presets and the training cards still say ACRE2 until R7.

### A6. What replaces ACRE2 (23 Dec 2026)

Where each job ACRE2 does now goes:

| What ACRE2 does | New home | Step |
|---|---|---|
| **Whisper hearing the player** (voice commands to the AI pilot and AI teammates) | Never used ACRE2. Whisper reads the player's own mic through the voice service. With the radio app also using the mic, both open it (Windows allows shared capture). Or the app passes direct speech to the voice service. **VERIFY** at R3 that both can listen at once | R3 |
| **Babel (players speaking a language others don't know)** | **The radio app.** Each player carries a language list, set by role in the mission (for example English, or English and a local language for an interpreter role). The server sends it with the radio state. A "speak <language>" key in the in-game radio screen marks outgoing voice with its language. A listener's app that doesn't know it plays the voice through a **garble filter**: band-limited, chopped and pitch-shifted so tone and urgency come through but words don't (ACRE2's Babel does the same). Applies to direct speech and radio alike | R6 |
| **Scripted AI radio traffic** (other squads, the FAC, pilots) | **The voice service as an SRS client** (the same one as the AI pilot): recorded lines or Piper go out on the right SRS frequency. SRS and the radio app then apply range, building loss, half-duplex and stepping-on **for free**, the same as for human voices. This is better than ACRE2, which had no confirmed way to push scripted audio through its radios | R2, then R5 |
| **Captured enemy radios** | An enemy-net frequency. The voice service plays enemy chatter on it, recorded or TTS. A captured handheld is a radio the app can tune to that net | R4 |
| **Building and terrain loss** | SRS's own distance and line-of-sight loss need the DCS terrain, which Arma players don't have. So **the Arma server works out loss between players** every 2 s, from `terrainIntersectASL` and `lineIntersectsSurfaces` counting walls and floors. It sends a loss figure per pair to each app, which adds it on top of SRS's distance loss | R5 |
| **Half-duplex, stepping on each other** | SRS server settings `IRL_RADIO_TX` (half-duplex) and `IRL_RADIO_RX_INTERFERENCE` (two at once garble each other). Turn both on | R3 |
| **PRR / PRC-343 short range** (about 500 m or three floors, 24 h on two AA batteries) | A radio type in the app with that range. Battery life is a mission-side timer, and a dead battery = radio off | R4 |
| **Radios as unlocks** (`prog_catalog.sqf` "radio" family: PRC-343, 152, 148, 117F) | Unchanged until R7. After that, the radios become the mission's own items: the in-game radio screen lists what you're carrying. Until then the ACRE2 item names still drive the unlocks | R7 |
| **Self-test requiring ACRE2** (`selftest.sqf`) | Stays required until R7, then optional. The self-test gains "radio app linked" instead | R7 |

### A7. Risks

| Risk | Mitigation |
|---|---|
| SRS changes its protocol | Minimum protocol version is fixed at 1.9.0.0 and unknown members are ignored. Pin the SRS version we tested in `docs/status.md` |
| EAM turned off on someone else's DCS server | We host our own SRS server. For a big DCS group's server, ask them for an EAM password |
| Audio latency or echo | Opus at 40 ms frames like SRS. Measure end to end at R3 |
| Players forget to start the app | The in-game radio screen shows "radio app not linked" in red. R0 stock SRS as fallback |

---

## Part B. Ride-along helicopters

### B1. What we want

The DCS pilot flies a light helicopter. In Arma it is a **real, boardable vehicle**:
- Arma players sit on the benches while he flies them to a compound, land, get out, and are picked up again;
- the same aircraft can then fly CAS for them.

The rival setup does exactly this: DCS OH-58D Kiowa shown as an Arma Little Bird, with Heavy Lift Gaming as a passenger.

### B2. Which DCS helicopter

- **There's no official or paid Little Bird for DCS.** The nearest is a **free community mod by Tobsen and Eightball: AH-6J, MH-6J and OH-6A.** A separate weapons add-on gives it Hellfires, Stingers, APKWS and rocket pods.
  - Being a mod, the **pilot and whoever hosts the DCS server** must install it. Nobody else needs it, because Arma players never run DCS.
  - The author has said mods take a lot of time to keep up, and some of their projects are on hold. **Check that it works on the current DCS version before buying anything around it. VERIFY**
- **The paid option is the OH-58D Kiowa Warrior (Polychop),** the one the rival setup uses. It's a scout and attack helicopter with **no passenger seats in real life**. The rival shows it in Arma as a Little Bird anyway, so passengers sit in a stand-in that the real aircraft couldn't carry.
- **Recommendation:** start with the free MH-6J mod (it really carries people). Look at the Kiowa only if Charles wants an official module for attack work.

### B3. How the Arma side works

Today (bridge.md §7.3–7.4):
- every player sees a **local** stand-in aircraft that can't be boarded (`createVehicleLocal`);
- the server keeps a hidden **shadow** for AA hits.

For ride-along airframes this flips: **the shadow becomes the aircraft everyone sees and boards**, and no local stand-in is made.

- **Airframe table** (`bridge_cfg` `airframes`) gets a fourth field: `ride` = true for a helicopter that carries people. For these, `shadow_visible` is forced on and the local stand-in is skipped.
- **Class:**
  - The MH-6J maps to vanilla Arma's **MH-9 Hummingbird** (`B_Heli_Light_01_F`), which has bench seats. No mod needed.
  - The AH-6J maps to the **AH-9 Pawnee** (`B_Heli_Light_01_dynamicLoadout_F`).
  - If RHS is loaded, its MELB MH-6M / AH-6M are used first. **VERIFY the class names.**
  - DCS type names for the mod's helicopters: **VERIFY** in the Mission Editor and the `jet` log.
- **Pilot seat stays empty or locked** in Arma. Nobody in Arma flies it. `lockDriver true`, and the turrets are locked unless a door gun is wanted later.
- **Moving it smoothly for the people inside:** this is the hard part, and Phase 0 decides it.
  1. **Server moves it** every frame (`setVelocityTransformation` + `setVelocity`, so Arma's own network prediction has the right speed). Simple. Passengers see the network-updated position, which may jitter. **VERIFY at 60 kt.**
  2. **Locality goes to a passenger:** `setOwner` the helicopter to the first passenger's machine, and run the per-frame mover there (the same code as today's local stand-in). It's smooth for that player and network-smooth for the rest. On his exit, hand it to the next passenger or back to the server.

  Start with 1. Switch to 2 if passengers see jitter.
- **Landing:** when DCS says the helicopter is on the ground (`agl` under 0.5 m and speed under 1 kt), the bridge places the skids on **Arma's** ground (the height is already re-sampled, bridge.md §7.2). Then a few metres of terrain mismatch can't leave it floating or sunk.
- **Getting out:**
  - allowed on the ground;
  - **blocked in the air**: a `GetOut` handler puts the player back in, with a hint, while `agl` > 1.5 m;
  - a fast-rope option can come later (ACE fast-roping needs FRIES on the class).
- **Passengers don't change DCS.** DCS doesn't know about them. Their weight doesn't change the DCS flight model. (Possible later: the bridge adds internal cargo weight in DCS. **Not planned.**)
- **Damage:**
  - hits on the boardable shadow already go to DCS (`hit` messages);
  - if DCS says the helicopter is destroyed, the Arma one is destroyed with it, and passengers take Arma damage from the crash;
  - if the DCS pilot **disconnects**, the Arma helicopter **holds a hover or stays on the ground for 10 s**, then lands where it is. It never drops out of the sky with people inside.
- **Door guns / other crew:** not in v1.

### B4. DCS side

Nothing new for the pilot to do. The `jet` telemetry already carries position, attitude, velocity and gear. It needs:
- **`agl` and a weight-on-wheels flag** for the landing rule. Export.lua has `agl` today; the wheels flag comes from `LoGetMechInfo` or the mission script. **VERIFY**
- **the helicopter's type name**, so the airframe table picks a `ride` class.

### B5. Build steps

| Step | What | Done when |
|---|---|---|
| H0 | **Phase 0 Test 15:** one Arma player in a server-moved MH-9 following a recorded DCS flight (`replay.py`) at 0–80 kt | He stays seated, nothing jitters badly, and he can get out after landing |
| H1 | **Written 23 Dec** (`bridge_init.sqf`): `ride` flag, class mapping, locked pilot seat, get-out rule, landing clamp, plus H4's disconnect hold and loss | Riding in a replayed flight works the same as H0 |
| H2 | Live with the DCS pilot in the MH-6J mod | Insert two players at a compound, extract them, fly CAS for them in between |
| H3 | Passenger-locality mover (option 2), only if H0 shows jitter | Smooth for the passenger at 80 kt |
| H4 | Disconnect safety, destroyed-in-DCS = destroyed-in-Arma | Kill the DCS client mid-flight: the Arma helicopter lands, nobody dies from it |

### B6. Why it's worth it

DCS helicopter pilots can fly real insertions, casualty evacuations and resupply for Arma infantry, not only CAS.
