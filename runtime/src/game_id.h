// The game this port runs: The Legend of Zelda: Twilight Princess HD (USA, title version 81).
#pragma once

namespace game_id {
constexpr const char* kRpx = "Zelda.rpx";                 // code/<kRpx> in the game folder
constexpr const char* kTitleId = "000500001019E500";
constexpr const char* kName = "The Legend of Zelda: Twilight Princess HD";
constexpr const char* kShortName = "TPHD";
// The runtime was written for The Wind Waker HD: its gameplay layers (mods, story pages, frame
// interpolation, editor, ...) read and call WW code and data, none of which exists in this game.
// Off, they are skipped wherever they are wired into the HLE (they would only touch poisoned
// addresses, runtime/include/guest_addr.h); kept compiled until they are ported or removed.
constexpr bool kWwLayers = false;
}  // namespace game_id
