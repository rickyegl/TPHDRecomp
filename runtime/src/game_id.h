// The game this port runs: The Legend of Zelda: Twilight Princess HD (USA, title version 81).
#pragma once
#include <cstdint>

namespace game_id {
constexpr const char* kRpx = "Zelda.rpx";                 // code/<kRpx> in the game folder
constexpr const char* kTitleId = "000500001019E500";
constexpr const char* kName = "The Legend of Zelda: Twilight Princess HD";
constexpr const char* kShortName = "TPHD";
constexpr const char* kShortTitle = "Twilight Princess HD";  // window and message box titles
// The runtime was written for The Wind Waker HD: its gameplay layers (mods, story pages, frame
// interpolation, editor, ...) read and call WW code and data, none of which exists in this game.
// Off, they are skipped wherever they are wired into the HLE (they would only touch poisoned
// addresses, runtime/include/guest_addr.h); kept compiled until they are ported or removed.
constexpr bool kWwLayers = false;
// The start stage's name (8 chars, e.g. F_SP103 Ordon Village): what the game prints as "stageName=%s" in
// 02AC23D4 (its play state at 10145348, + 0x52A0)
constexpr uint32_t kStartStageName = 0x1014A5E8;
// Arguments after the rpx name when WWHD_GUEST_ARGS does not choose them. TP turns its development mode on
// unless told --nodevelop (main entry 02AF1418: developmentMode -1 becomes 1 after the argument parse), and
// development mode draws the process bar (CPU/GPU/heap meters) over the picture. What keeps it off on a
// retail console is not known yet (docs/tphd-port-log.md); the game's own release switch does it here.
constexpr const char* kDefaultGuestArgs = "--nodevelop";
}  // namespace game_id
