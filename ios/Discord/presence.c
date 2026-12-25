// This test build has no Discord SDK inside (it can't go in a public repo), so "Listening to ZYRUNE" is off.
#include "presence.h"

int zy_discord_available(void) { return 0; }
void zy_discord_start(uint64_t app_id) { (void)app_id; }
void zy_discord_token(const char* token) { (void)token; }
void zy_discord_disconnect(void) {}
int zy_discord_status(void) { return 0; }
void zy_discord_tick(void) {}
void zy_discord_show(const char* title, const char* artist, const char* album, const char* cover, uint64_t start_ms, uint64_t end_ms) {
  (void)title; (void)artist; (void)album; (void)cover; (void)start_ms; (void)end_ms;
}
void zy_discord_clear(void) {}
const char* zy_discord_problem(void) { return "Discord status isn't in this test build"; }
